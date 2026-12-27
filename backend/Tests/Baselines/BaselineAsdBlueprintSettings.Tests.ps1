# ASD Blueprint tenant settings baselines: Forms, SharePoint idle sign-out, default link permission,
# OneDrive default storage, label co-authoring, container labels and audit log retention.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Baselines = Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public'
    $script:Definitions = @{}
    foreach ($Path in 'Global Standards/FormsSettings', 'SharePoint Standards/SPIdleSessionSignOut', 'SharePoint Standards/DefaultSharingLink',
        'SharePoint Standards/OneDriveDefaultStorage', 'Global Standards/SensitivityLabelCoauthoring',
        'Global Standards/AuditLogRetentionPolicy') {
        $Definition = Get-Content (Join-Path $script:RepoRoot "Config/BaselineStandards/$Path.json") -Raw | ConvertFrom-Json
        $script:Definitions[$Definition.name] = $Definition
    }

    $Ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $Baselines 'Helpers/Invoke-CIPPBaselineStandard.ps1'), [ref]$null, [ref]$null)
    $Assign = $Ast.Find({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$Render' }, $true)
    $script:Render = [scriptblock]::Create($Assign.Right.Expression.Extent.Text.Trim('{', '}'))
    function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    function Invoke-Render { param($Name, $Template, $Variables) $Definition = $script:Definitions[$Name]; & $script:Render $Template $Variables }

    function New-CIPPDbRequest { param($TenantFilter, $Type) }
    function Get-CIPPDbItem { param($TenantFilter, $Type, [switch]$CountsOnly) }
    function New-GraphGetRequest { param($uri, $tenantid, $AsApp) }
    function New-GraphPostRequest { param($uri, $tenantid, $type, $body, $AsApp) }
    function New-ExoRequest { [CmdletBinding()] param($tenantid, $cmdlet, $cmdParams, [switch]$Compliance, [switch]$AsApp) }
    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }

    . (Join-Path $Baselines 'Helpers/Expand-CIPPBaselineToken.ps1')
    . (Join-Path $Baselines 'Helpers/Get-CIPPBaselineCommand.ps1')
    . (Join-Path $Baselines 'Helpers/Get-CIPPBaselineCacheRows.ps1')
    . (Join-Path $Baselines 'Helpers/Test-CIPPBaselineCacheCollected.ps1')
    . (Join-Path $Baselines 'PrepareHooks/Get-CIPPBaselineAuditLogRetentionPolicyState.ps1')
    . (Join-Path $Baselines 'Executors/Invoke-CIPPBaselineAuditLogRetentionPolicy.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    function ConvertTo-Cached { param([Parameter(ValueFromPipeline = $true)]$InputObject) process { $InputObject | ConvertTo-Json -Depth 20 | ConvertFrom-Json } }
}

Describe 'ASD Blueprint baseline definitions' {
    It '<_> carries its ASD Blueprint tag' -ForEach @('FormsSettings', 'SPIdleSessionSignOut', 'DefaultSharingLink', 'OneDriveDefaultStorage', 'SensitivityLabelCoauthoring', 'AuditLogRetentionPolicy') {
        @($script:Definitions[$_].tag.Where({ $_ -match '^ASD Blueprint \([a-z0-9/-]+\)$' })).Count | Should -BeGreaterOrEqual 1
    }

    It 'registers the new compliance caches so the cache page can sync and clear them' -ForEach @('CompliancePolicyConfig', 'ComplianceAuditLogRetentionPolicies') {
        foreach ($Registry in 'Config/CIPPDBCacheTypes.json', '../frontend/src/data/CIPPDBCacheTypes.json') {
            @((Get-Content (Join-Path $script:RepoRoot $Registry) -Raw | ConvertFrom-Json).type) | Should -Contain $_ -Because $Registry
        }
    }
}

Describe 'FormsSettings' {
    It 'writes only the fields the baseline sets and keeps an explicit Off as a boolean' {
        $Definition = $script:Definitions.FormsSettings
        $Variables = [PSCustomObject]@{ isExternalShareResultEnabled = $false; isBingImageSearchEnabled = $false; isExternalSendFormEnabled = '' }
        foreach ($Template in $Definition.expected, $Definition.remediate.requests[0].body) {
            $Rendered = Invoke-Render 'FormsSettings' $Template $Variables
            @($Rendered.PSObject.Properties.Name | Sort-Object) | Should -Be @('isBingImageSearchEnabled', 'isExternalShareResultEnabled')
            $Rendered.isBingImageSearchEnabled | Should -BeOfType [bool]
            $Rendered.isBingImageSearchEnabled | Should -BeFalse
        }
        $Definition.remediate.requests[0].uri | Should -Be 'admin/forms/settings'
        $Definition.remediate.requests[0].asApp | Should -BeFalse
    }

    It 'preselects the two settings ASD turns off and leaves the rest on Do not change' {
        $Preselected = foreach ($Variable in $script:Definitions.FormsSettings.variables.PSObject.Properties) {
            if ("$($Variable.Value.recommended ?? $Variable.Value.default)" -ne '') { $Variable.Name }
        }
        @($Preselected | Sort-Object) | Should -Be @('isBingImageSearchEnabled', 'isExternalShareResultEnabled')
    }
}

Describe 'SPIdleSessionSignOut' {
    It 'renders numeric seconds into both the grade and the write' {
        $Definition = $script:Definitions.SPIdleSessionSignOut
        $Variables = [PSCustomObject]@{ signOutAfterInSeconds = 3600; warnAfterInSeconds = 3300 }
        foreach ($Template in $Definition.expected, $Definition.remediate.requests[0].body) {
            $Rendered = (Invoke-Render 'SPIdleSessionSignOut' $Template $Variables).idleSessionSignOut
            $Rendered.isEnabled | Should -BeTrue
            $Rendered.signOutAfterInSeconds | Should -Be 3600
            $Rendered.warnAfterInSeconds | Should -Be 3300
            $Rendered.warnAfterInSeconds | Should -Not -BeOfType [string]
        }
    }

    It 'never offers a warning time at or after a sign-out time, which SharePoint silently ignores' {
        $Variables = $script:Definitions.SPIdleSessionSignOut.variables
        $LongestWarning = (@($Variables.warnAfterInSeconds.options.value) | Measure-Object -Maximum).Maximum
        $ShortestSignOut = (@($Variables.signOutAfterInSeconds.options.value) | Measure-Object -Minimum).Minimum
        $LongestWarning | Should -BeLessThan $ShortestSignOut
    }
}

Describe 'DefaultSharingLink link permission' {
    It 'keeps View for saved baselines that never chose a permission' {
        $script:Definitions.DefaultSharingLink.variables.linkPermission.default | Should -Be 1
        $script:Definitions.DefaultSharingLink.variables.linkPermission.omitWhenBlank | Should -BeNullOrEmpty
    }

    It 'grades and writes the chosen permission' {
        $Definition = $script:Definitions.DefaultSharingLink
        foreach ($Template in $Definition.expected, $Definition.remediate.properties) {
            (Invoke-Render 'DefaultSharingLink' $Template ([PSCustomObject]@{ sharingLinkType = 2; linkPermission = 2 })).DefaultLinkPermission | Should -Be 2
        }
    }
}

Describe 'SensitivityLabelCoauthoring' {
    It 'grades the cached policy config and writes through the Security & Compliance endpoint' {
        $Definition = $script:Definitions.SensitivityLabelCoauthoring
        $Definition.read.cacheType | Should -Be 'CompliancePolicyConfig'
        $Definition.expected.EnableLabelCoauth | Should -BeTrue
        $Definition.remediate.executor | Should -Be 'ExoRequest'
        $Definition.remediate.cmdlets[0].cmdlet | Should -Be 'Set-PolicyConfig'
        $Definition.remediate.cmdlets[0].compliance | Should -BeTrue
        $Definition.remediate.cmdlets[0].params.EnableLabelCoauth | Should -BeTrue
    }
}

Describe 'Get-CIPPBaselineAuditLogRetentionPolicyState' {
    BeforeAll { $script:AuditItem = [PSCustomObject]@{ Variables = [PSCustomObject]@{ PolicyName = 'All activities audit log retention'; RetentionDuration = 'SevenYears'; Priority = '1' } } }
    BeforeEach { Mock Get-CIPPDbItem { [PSCustomObject]@{ RowKey = 'ComplianceAuditLogRetentionPolicies-Count'; DataCount = 1 } } }

    It 'grades the named policy''s duration and numeric priority' {
        Mock New-CIPPDbRequest { @(
                (@{ Identity = 'a'; Name = 'Other'; RetentionDuration = 'TenYears'; Priority = 1 } | ConvertTo-Cached),
                (@{ Identity = 'b'; Name = 'All activities audit log retention'; RetentionDuration = 'SevenYears'; Priority = 1 } | ConvertTo-Cached)
            ) }
        $Prepared = Get-CIPPBaselineAuditLogRetentionPolicyState -Item $script:AuditItem -TenantFilter $script:Tenant
        $Prepared.Expected.Priority | Should -BeOfType [int]
        $Prepared.Current.RetentionDuration | Should -Be 'SevenYears'
        $Prepared.Current.Priority | Should -Be $Prepared.Expected.Priority
    }

    It 'grades a missing policy as drift so remediation creates it' {
        Mock New-CIPPDbRequest { @(@{ Identity = 'a'; Name = 'Other'; RetentionDuration = 'TenYears'; Priority = 2 } | ConvertTo-Cached) }
        $Prepared = Get-CIPPBaselineAuditLogRetentionPolicyState -Item $script:AuditItem -TenantFilter $script:Tenant
        $Prepared.Current.RetentionDuration | Should -Be ''
        $Prepared.Current.Priority | Should -BeNullOrEmpty
    }

    It 'grades an empty but collected cache as drift, not No Data' {
        Mock New-CIPPDbRequest { @() }
        (Get-CIPPBaselineAuditLogRetentionPolicyState -Item $script:AuditItem -TenantFilter $script:Tenant).Current | Should -Not -BeNullOrEmpty
    }

    It 'refuses a priority outside 1 to 10000 as a settings error' {
        $Item = [PSCustomObject]@{ Variables = [PSCustomObject]@{ PolicyName = 'x'; RetentionDuration = 'SevenYears'; Priority = '0' } }
        $Prepared = Get-CIPPBaselineAuditLogRetentionPolicyState -Item $Item -TenantFilter $script:Tenant
        $Prepared.ConfigError | Should -BeTrue
        $Prepared.Current | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-CIPPBaselineAuditLogRetentionPolicy' {
    BeforeAll { $script:AuditSpec = [PSCustomObject]@{ policyName = 'All activities audit log retention'; retentionDuration = 'SevenYears'; priority = 1 } }

    It 'updates an existing policy app-only, sending duration and priority together' {
        Mock New-ExoRequest { }
        Invoke-CIPPBaselineAuditLogRetentionPolicy -Remediate $script:AuditSpec -TenantFilter $script:Tenant -Current $null
        Should -Invoke New-ExoRequest -Times 1 -Exactly
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter {
            $cmdlet -eq 'Set-UnifiedAuditLogRetentionPolicy' -and $Compliance -and $AsApp -and $cmdParams.Identity -eq 'All activities audit log retention' -and
            $cmdParams.RetentionDuration -eq 'SevenYears' -and $cmdParams.Priority -eq 1
        }
    }

    It 'creates the policy with no record types when it does not exist' {
        Mock New-ExoRequest { if ($cmdlet -like 'Set-*') { throw '|Microsoft.Exchange.Management.UnifiedPolicy.ErrorPolicyNotFoundException|Policy wasn''t found.' } }
        Invoke-CIPPBaselineAuditLogRetentionPolicy -Remediate $script:AuditSpec -TenantFilter $script:Tenant -Current $null
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter {
            $cmdlet -eq 'New-UnifiedAuditLogRetentionPolicy' -and $AsApp -and $cmdParams.Name -eq 'All activities audit log retention' -and
            -not $cmdParams.ContainsKey('RecordTypes') -and $cmdParams.Priority -eq 1
        }
    }

    It 'fails on any other error without trying to create the policy' {
        Mock New-ExoRequest { throw '|Microsoft.Exchange.Management.UnifiedPolicy.UnifiedAuditLogUniquePriorityIsRequiredException|Priority needs to be unique' }
        { Invoke-CIPPBaselineAuditLogRetentionPolicy -Remediate $script:AuditSpec -TenantFilter $script:Tenant -Current $null } | Should -Throw '*Priority needs to be unique*'
        Should -Invoke New-ExoRequest -Times 1 -Exactly
    }
}
