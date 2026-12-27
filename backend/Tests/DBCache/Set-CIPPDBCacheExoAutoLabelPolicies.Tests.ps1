# The auto-labeling collector reads policies and rules and writes both or neither: a cache holding the policies without
# their rules would read to the baseline as "every rule is missing". Shapes are scrubbed copies of real Microsoft answers.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTenantCapabilities { [CmdletBinding()] param($TenantFilter, $APIName, $Headers) }
    function Get-Tenants { param($TenantFilter) }
    function New-ExoRequest { param($TenantId, $cmdlet, [switch]$Compliance, $Select) }
    function Add-CIPPDbItem { param($TenantFilter, $Type, $Data, [switch]$AddCount, [switch]$ClearOnEmpty) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$Exception" } }

    . (Join-Path $RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheExoAutoLabelPolicies.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPDBCacheSchedule.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:PortalPolicyId = '11111111-1111-4111-8111-111111111111'
    $script:ClassifierRule = '{"Version":"1.0","Condition":{"Operator":"And","SubConditions":[{"ConditionName":"ContentContainsSensitiveInformation","Value":[{"Groups":[{"Name":"Default","Operator":"Or","Sensitivetypes":[{"Name":"Healthcare","Id":"dcbada08-65bf-4561-b140-25d8fee4d143","Classifiertype":"MLModel"}]}],"Operator":"And"}]}]}}'

    function New-Policy {
        param($Name, $Guid, $SharePoint = @('All'), $OneDrive = @('All'), $Exchange = @(), $Overwrite = $false, $Workloads = 'Exchange, SharePoint, OneDriveForBusiness', $Priority = 0)
        [pscustomobject]@{
            Name = $Name; Guid = $Guid; Mode = 'TestWithoutNotifications'; ApplySensitivityLabel = 'Confidential - Finance'
            LabelDisplayName = 'Confidential - Finance'; OverwriteLabel = $Overwrite; ApplySensitivityLabelOverwriteWorkloads = $Workloads
            SharePointLocation = $SharePoint; OneDriveLocation = $OneDrive; ExchangeLocation = $Exchange
            Priority = $Priority; WhenChangedUTC = '2026-12-21T15:24:02Z'
        }
    }
    function New-Rule {
        param($Name, $Policy, $PolicyId, $Workload, $Rule)
        [pscustomobject]@{ Name = $Name; Guid = [guid]::NewGuid().ToString(); ParentPolicyName = $Policy; Policy = $PolicyId; LogicalWorkload = $Workload; Disabled = $false; IsAdvancedRule = $true; AdvancedRule = $Rule }
    }
}

Describe 'Set-CIPPDBCacheExoAutoLabelPolicies' {
    BeforeEach {
        $script:Reads = @{
            Policies = @(
                (New-Policy -Name 'Contoso portal policy' -Guid $script:PortalPolicyId -Priority 0)
                (New-Policy -Name 'Contoso mail policy' -Guid '22222222-2222-4222-8222-222222222222' -SharePoint @() -OneDrive @() -Exchange @('All') -Overwrite $true -Workloads 'Exchange' -Priority 1)
            )
            Rules    = @(
                (New-Rule -Name 'Contoso portal policy Rule 1 identifiers-SPO' -Policy 'Contoso portal policy' -PolicyId $script:PortalPolicyId -Workload 'SharePoint' -Rule '{"Version":"1.0"}')
                (New-Rule -Name 'Contoso portal policy Rule 3 classifier-SPO' -Policy 'Contoso portal policy' -PolicyId $script:PortalPolicyId -Workload 'SharePoint' -Rule $script:ClassifierRule)
                (New-Rule -Name 'Contoso portal policy Rule 3 classifier-ODB' -Policy 'Contoso portal policy' -PolicyId $script:PortalPolicyId -Workload 'OneDriveForBusiness' -Rule $script:ClassifierRule)
            )
        }
        Mock Get-CIPPTenantCapabilities { [pscustomobject]@{ MIP_S_CLP2 = $true } }
        Mock Get-Tenants { [pscustomobject]@{ customerId = 'cid-1'; defaultDomainName = 'contoso.onmicrosoft.com' } }
        Mock Write-LogMessage {}
        Mock Add-CIPPDbItem {}
        $script:Selects = @{}
        Mock New-ExoRequest {
            $script:Selects[$cmdlet] = @($Select -split ',')
            switch ($cmdlet) {
                'Get-AutoSensitivityLabelPolicy' { $script:Reads.Policies }
                'Get-AutoSensitivityLabelRule' { $script:Reads.Rules }
            }
        }
    }

    It 'caches the policies and the rules as two types, each with its count' {
        Set-CIPPDBCacheExoAutoLabelPolicies -TenantFilter $script:Tenant

        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter {
            $Type -eq 'ExoAutoLabelPolicies' -and $AddCount -and $ClearOnEmpty -and $TenantFilter -eq $script:Tenant -and
            (@($Data).Name -join '|') -eq 'Contoso portal policy|Contoso mail policy'
        }
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter {
            $Type -eq 'ExoAutoLabelRules' -and $AddCount -and $ClearOnEmpty -and @($Data).Count -eq 3 -and
            @($Data)[1].AdvancedRule -like '*"Classifiertype":"MLModel"*' -and @($Data)[2].LogicalWorkload -eq 'OneDriveForBusiness'
        }
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'Get-AutoSensitivityLabelPolicy' -and $Compliance -and $TenantId -eq 'cid-1' }
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'Get-AutoSensitivityLabelRule' -and $Compliance -and $TenantId -eq 'cid-1' }
        Should -Invoke Get-CIPPTenantCapabilities -Times 1 -Exactly -ParameterFilter { $TenantFilter -eq $script:Tenant }
    }

    It 'asks Microsoft for every field the baseline will grade on, or the field reads back null with no error' {
        Set-CIPPDBCacheExoAutoLabelPolicies -TenantFilter $script:Tenant

        $Policy = @($script:Selects['Get-AutoSensitivityLabelPolicy'])
        $Rule = @($script:Selects['Get-AutoSensitivityLabelRule'])
        foreach ($Field in 'Name', 'Guid', 'Mode', 'ApplySensitivityLabel', 'OverwriteLabel', 'ApplySensitivityLabelOverwriteWorkloads', 'ExchangeLocation', 'ExchangeLocationException', 'SharePointLocation', 'SharePointLocationException', 'OneDriveLocation', 'OneDriveLocationException', 'ExchangeAdaptiveScopes', 'ExchangeAdaptiveScopesException', 'SharePointAdaptiveScopes', 'SharePointAdaptiveScopesException', 'OneDriveAdaptiveScopes', 'OneDriveAdaptiveScopesException', 'ExchangeSender', 'ExchangeSenderException', 'ExchangeSenderMemberOf', 'ExchangeSenderMemberOfException', 'PolicyRBACScopes', 'PolicyConstraints', 'OneDriveSharedBy', 'OneDriveSharedByMemberOf', 'ExceptIfOneDriveSharedBy', 'ExceptIfOneDriveSharedByMemberOf') {
            $Policy | Should -Contain $Field -Because "ExoAutoLabelPolicies carries $Field"
        }
        foreach ($Field in 'Name', 'Guid', 'ParentPolicyName', 'Policy', 'LogicalWorkload', 'Disabled', 'AdvancedRule') {
            $Rule | Should -Contain $Field -Because "ExoAutoLabelRules carries $Field"
        }
        $Rule | Should -Not -Contain 'Workload' -Because 'Workload is the same all-workloads list on every rule'
    }

    It 'caches a single policy and a single rule, which Microsoft returns as objects' {
        $script:Reads.Policies = $script:Reads.Policies[0]
        $script:Reads.Rules = $script:Reads.Rules[1]

        Set-CIPPDBCacheExoAutoLabelPolicies -TenantFilter $script:Tenant

        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { $Type -eq 'ExoAutoLabelPolicies' -and @($Data).Count -eq 1 -and @($Data)[0].Name -eq 'Contoso portal policy' }
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { $Type -eq 'ExoAutoLabelRules' -and @($Data).Count -eq 1 -and @($Data)[0].Name -like '*classifier-SPO' }
    }

    It 'records the authoritative empty set for both types when the tenant has no policies' {
        $script:Reads.Policies = $null
        $script:Reads.Rules = $null

        Set-CIPPDBCacheExoAutoLabelPolicies -TenantFilter $script:Tenant

        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { $Type -eq 'ExoAutoLabelPolicies' -and $AddCount -and $ClearOnEmpty -and @($Data).Count -eq 0 }
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { $Type -eq 'ExoAutoLabelRules' -and $AddCount -and $ClearOnEmpty -and @($Data).Count -eq 0 }
    }

    It 'caches policies and records no rules for a policy that has none' {
        $script:Reads.Rules = $null

        Set-CIPPDBCacheExoAutoLabelPolicies -TenantFilter $script:Tenant

        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { $Type -eq 'ExoAutoLabelPolicies' -and @($Data).Count -eq 2 }
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { $Type -eq 'ExoAutoLabelRules' -and $AddCount -and $ClearOnEmpty -and @($Data).Count -eq 0 }
    }

    It 'records the empty set for both types without reading Exchange when the tenant has <Case>' -ForEach @(
        @{ Case = 'no Purview plan'; Plans = [pscustomobject]@{ EXCHANGE_S_STANDARD = $true } }
        @{ Case = 'the Business Premium plans but not MIP_S_CLP2'; Plans = [pscustomobject]@{ RMS_S_PREMIUM = $true; MIP_S_CLP1 = $true } }
        @{ Case = 'no plans at all'; Plans = [pscustomobject]@{} }
    ) {
        Mock Get-CIPPTenantCapabilities { $Plans }

        Set-CIPPDBCacheExoAutoLabelPolicies -TenantFilter $script:Tenant

        Should -Invoke New-ExoRequest -Times 0
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { $Type -eq 'ExoAutoLabelPolicies' -and $AddCount -and $ClearOnEmpty -and @($Data).Count -eq 0 }
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { $Type -eq 'ExoAutoLabelRules' -and $AddCount -and $ClearOnEmpty -and @($Data).Count -eq 0 }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Debug' -and $message -like '*MIP_S_CLP2*' }
        Should -Invoke Write-LogMessage -Times 0 -ParameterFilter { $sev -eq 'Warning' }
    }

    It 'writes nothing, reads nothing and logs a warning when the plan lookup fails' {
        Mock Get-CIPPTenantCapabilities { throw 'Could not get a token for the tenant' }

        Set-CIPPDBCacheExoAutoLabelPolicies -TenantFilter $script:Tenant

        Should -Invoke New-ExoRequest -Times 0
        Should -Invoke Add-CIPPDbItem -Times 0
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' -and $message -like '*Could not get a token for the tenant*' }
    }

    It 'writes nothing and logs a warning when the policy read fails' {
        Mock New-ExoRequest { throw 'We do not have permissions to access this resource' } -ParameterFilter { $cmdlet -eq 'Get-AutoSensitivityLabelPolicy' }

        Set-CIPPDBCacheExoAutoLabelPolicies -TenantFilter $script:Tenant

        Should -Invoke Add-CIPPDbItem -Times 0
        Should -Invoke New-ExoRequest -Times 0 -ParameterFilter { $cmdlet -eq 'Get-AutoSensitivityLabelRule' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' -and $message -like '*We do not have permissions*' }
    }

    It 'writes neither type when the policies were read and the rule read fails' {
        Mock New-ExoRequest { throw 'Request timed out' } -ParameterFilter { $cmdlet -eq 'Get-AutoSensitivityLabelRule' }

        Set-CIPPDBCacheExoAutoLabelPolicies -TenantFilter $script:Tenant

        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'Get-AutoSensitivityLabelPolicy' }
        Should -Invoke Add-CIPPDbItem -Times 0
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' -and $message -like '*Request timed out*' }
    }
}

Describe 'Set-CIPPDBCacheExoAutoLabelPolicies when a read writes a non-terminating error' {
    BeforeAll {
        function New-ExoRequest {
            [CmdletBinding()]
            param($TenantId, $cmdlet, [switch]$Compliance, $Select)
            if ($cmdlet -eq $script:FailCmdlet) { Write-Error 'Forbidden'; return }
            [pscustomobject]@{ Name = $cmdlet; Guid = [guid]::NewGuid().ToString() }
        }
    }
    BeforeEach {
        Mock Get-CIPPTenantCapabilities { [pscustomobject]@{ MIP_S_CLP2 = $true } }
        Mock Get-Tenants { [pscustomobject]@{ customerId = 'cid-1'; defaultDomainName = 'contoso.onmicrosoft.com' } }
        Mock Write-LogMessage {}
        Mock Add-CIPPDbItem {}
    }

    It 'writes nothing and reads nothing when the plan lookup writes a non-terminating error' {
        $ErrorActionPreference = 'Continue'
        Mock Get-CIPPTenantCapabilities { Write-Error 'lookup failed' }

        Set-CIPPDBCacheExoAutoLabelPolicies -TenantFilter $script:Tenant 2>$null

        Should -Invoke Add-CIPPDbItem -Times 0
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' -and $message -like '*lookup failed*' }
    }

    It 'writes nothing when the <Cmdlet> read fails' -ForEach @(
        @{ Cmdlet = 'Get-AutoSensitivityLabelPolicy' }
        @{ Cmdlet = 'Get-AutoSensitivityLabelRule' }
    ) {
        $ErrorActionPreference = 'Continue'
        $script:FailCmdlet = $Cmdlet

        Set-CIPPDBCacheExoAutoLabelPolicies -TenantFilter $script:Tenant 2>$null

        Should -Invoke Add-CIPPDbItem -Times 0
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' -and $message -like '*Forbidden*' }
    }
}

Describe 'Set-CIPPDBCacheExoAutoLabelPolicies through the real New-ExoRequest' {
    BeforeAll {
        function Get-AuthorisedRequest { param($TenantID) $true }
        function Get-GraphToken { param($Tenantid, $scope, [switch]$AsApp, [switch]$UseCertificate) @{ Authorization = 'Bearer t' } }
        function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
        function Invoke-CIPPRestMethod {
            param($Uri, $Method, $Body, $Headers, $ContentType, $ResponseHeadersVariable)
            $Cmdlet = ($Body | ConvertFrom-Json).CmdletInput.CmdletName
            $script:Sent.Add($Cmdlet)
            $script:Selected[$Cmdlet] = $Uri
            if ($script:Fail -eq $Cmdlet) { throw 'Request timed out' }
            [pscustomobject]@{ value = $script:Answers[$Cmdlet] }
        }
        . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GraphHelper/New-ExoRequest.ps1')
    }
    BeforeEach {
        $script:Sent = [System.Collections.Generic.List[string]]::new()
        $script:Selected = @{}
        $script:Fail = $null
        $script:Answers = @{
            'Get-AutoSensitivityLabelPolicy' = @((New-Policy -Name 'Contoso portal policy' -Guid $script:PortalPolicyId), (New-Policy -Name 'Contoso mail policy' -Guid '22222222-2222-4222-8222-222222222222'))
            'Get-AutoSensitivityLabelRule'   = @(New-Rule -Name 'Contoso portal policy Rule 3 classifier-SPO' -Policy 'Contoso portal policy' -PolicyId $script:PortalPolicyId -Workload 'SharePoint' -Rule $script:ClassifierRule)
        }
        Mock Get-CIPPTenantCapabilities { [pscustomobject]@{ MIP_S_CLP2 = $true } }
        Mock Get-Tenants { [pscustomobject]@{ customerId = 'cid-1'; defaultDomainName = 'contoso.onmicrosoft.com'; initialDomainName = 'contoso.onmicrosoft.com'; ComplianceUrl = 'https://compliance.example' } }
        Mock Write-LogMessage {}
        Mock Add-CIPPDbItem {}
    }

    It 'caches several policies and one rule, which the helper hands back as an object' {
        Set-CIPPDBCacheExoAutoLabelPolicies -TenantFilter $script:Tenant

        @($script:Sent) | Should -Be @('Get-AutoSensitivityLabelPolicy', 'Get-AutoSensitivityLabelRule')
        $script:Selected['Get-AutoSensitivityLabelRule'] | Should -BeLike '*InvokeCommand?$select=Name,Guid,ParentPolicyName,Policy,LogicalWorkload,Disabled,AdvancedRule'
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { $Type -eq 'ExoAutoLabelPolicies' -and @($Data).Count -eq 2 }
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { $Type -eq 'ExoAutoLabelRules' -and @($Data).Count -eq 1 -and @($Data)[0].AdvancedRule -like '*MLModel*' }
    }

    It 'records the empty set for both types when Microsoft answers null for both' {
        $script:Answers = @{ 'Get-AutoSensitivityLabelPolicy' = $null; 'Get-AutoSensitivityLabelRule' = $null }

        Set-CIPPDBCacheExoAutoLabelPolicies -TenantFilter $script:Tenant

        Should -Invoke Add-CIPPDbItem -Times 2 -Exactly -ParameterFilter { $AddCount -and $ClearOnEmpty -and @($Data).Count -eq 0 }
    }

    It 'writes nothing when Microsoft fails the <Cmdlet> read' -ForEach @(
        @{ Cmdlet = 'Get-AutoSensitivityLabelPolicy' }
        @{ Cmdlet = 'Get-AutoSensitivityLabelRule' }
    ) {
        $script:Fail = $Cmdlet

        Set-CIPPDBCacheExoAutoLabelPolicies -TenantFilter $script:Tenant

        Should -Invoke Add-CIPPDbItem -Times 0
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' -and $message -like '*Request timed out*' }
    }
}

Describe 'Auto-labeling cache registration' {
    It 'lists the collector in the Compliance group so Invoke-CIPPDBCacheCollection runs Set-CIPPDBCacheExoAutoLabelPolicies' {
        (Get-CIPPDBCacheSchedule).Compliance.Types | Should -Contain 'ExoAutoLabelPolicies'
        (Get-CIPPDBCacheSchedule).Compliance.Types | Should -Not -Contain 'ExoAutoLabelRules'
        Get-Command Set-CIPPDBCacheExoAutoLabelPolicies | Should -Not -BeNullOrEmpty
    }

    It 'registers both types, the rules as collected by the policies collector' {
        $Types = Get-Content (Join-Path $RepoRoot 'Config/CIPPDBCacheTypes.json') -Raw | ConvertFrom-Json
        $Policies = @($Types.Where({ $_.type -eq 'ExoAutoLabelPolicies' }))
        $Rules = @($Types.Where({ $_.type -eq 'ExoAutoLabelRules' }))
        $Policies.Count | Should -Be 1
        $Rules.Count | Should -Be 1
        $Policies[0].friendlyName | Should -Be 'Compliance Auto-labeling Policies'
        $Rules[0].friendlyName | Should -Be 'Compliance Auto-labeling Rules'
        $Rules[0].collectedBy | Should -Be 'ExoAutoLabelPolicies'
        $Policies[0].collectedBy | Should -BeNullOrEmpty
    }

    It 'lists both types under Compliance on the cache page' {
        $Categories = Get-Content (Join-Path $RepoRoot '../frontend/src/utils/cippdb-cache-categories.js') -Raw
        $Categories | Should -Match '"ExoAutoLabelPolicies"'
        $Categories | Should -Match '"ExoAutoLabelRules"'
    }
}
