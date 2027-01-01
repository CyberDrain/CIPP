# Policies sharing a template's display name: CIPP refuses to pick one, leaving out Microsoft-managed policies first.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Format-CIPPCAPolicy.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Test-IsGuid.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Resolve-CIPPCAPolicyNames.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Convert-CIPPCAUserNameToId.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Convert-CIPPCAGroupNameToId.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Tools/Remove-ODataProperties.ps1')

    function Get-CIPPTextReplacement { [CmdletBinding()] param($TenantFilter, $Text, [switch]$EscapeForJson) $Text }
    function New-GraphPOSTRequest {
        [CmdletBinding()] param($uri, $tenantid, $type, $body, $asApp, $ScheduleRetry)
        $script:GraphWrites.Add(@{ Uri = $uri; Type = $type; Body = $body })
        [pscustomobject]@{ id = 'created-policy-id' }
    }
    function New-GraphGETRequest { [CmdletBinding()] param($uri, $tenantid, $asApp, [switch]$ComplexFilter) @() }
    function New-GraphBulkRequest { [CmdletBinding()] param($Requests, $tenantid, $asapp) @() }
    function Write-LogMessage {
        [CmdletBinding()] param($API, $tenant, $TenantFilter, $Headers, $message, $sev, $LogData)
        $script:Logs.Add([pscustomobject]@{ Message = $message; Sev = $sev })
    }
    function Get-CippException { [CmdletBinding()] param($Exception) [pscustomobject]@{ NormalizedError = "$Exception" } }
    function Get-CIPPTable { [CmdletBinding()] param($tablename) @{} }
    function Get-CIPPAzDataTableEntity { [CmdletBinding()] param($filter) @() }
    function Start-Sleep { [CmdletBinding()] param($Seconds) }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Get-CIPPCAUnresolvedVariable.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Get-CIPPCAPolicyByName.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/New-CIPPCAPolicy.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CippErrorStatusCode.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Resolve-CIPPCADependencies.ps1')

    $script:Managed = 'Microsoft-managed: Block legacy authentication'
    function New-Policy($Id, $Name, $TemplateId) { [pscustomobject]@{ id = $Id; displayName = $Name; templateId = $TemplateId; state = 'enabled' } }
    function Invoke-Deploy($Name, $Existing) {
        $script:GraphWrites = [System.Collections.Generic.List[object]]::new()
        $script:Logs = [System.Collections.Generic.List[object]]::new()
        $RawJSON = [ordered]@{
            displayName   = $Name
            state         = 'disabled'
            conditions    = @{ users = @{ includeUsers = @('All') }; applications = @{ includeApplications = @('All') }; clientAppTypes = @('all') }
            grantControls = @{ operator = 'OR'; builtInControls = @('block') }
        } | ConvertTo-Json -Depth 10
        New-CIPPCAPolicy -RawJSON $RawJSON -TenantFilter 'contoso.com' -State 'disabled' -Overwrite $true -DisableSD $true -PreloadedCAPolicies $Existing
    }
}

Describe 'Get-CIPPCAPolicyByName' {
    It 'returns nothing when no policy has the name' {
        Get-CIPPCAPolicyByName -Policies @((New-Policy 'a' 'Other')) -DisplayName 'Require MFA' | Should -BeNullOrEmpty
    }

    It 'returns the single match' {
        (Get-CIPPCAPolicyByName -Policies @((New-Policy 'a' 'Require MFA'), (New-Policy 'b' 'Other')) -DisplayName 'Require MFA').id | Should -Be 'a'
    }

    It 'throws an ArgumentException naming the count and the name' {
        { Get-CIPPCAPolicyByName -Policies @((New-Policy 'a' 'Require MFA'), (New-Policy 'b' 'Require MFA')) -DisplayName 'Require MFA' } |
            Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage "2 Conditional Access policies are named 'Require MFA'. Rename or delete the duplicates."
    }

    It 'leaves out the Microsoft-managed policy and keeps a same-named one CIPP created' {
        $Policies = @((New-Policy 'managed' $script:Managed '4200930c-0da2-4e33-ca01-000000000007'), (New-Policy 'ours' $script:Managed))
        (Get-CIPPCAPolicyByName -Policies $Policies -DisplayName $script:Managed).id | Should -Be 'ours'
    }

    It 'keeps a policy created from a Microsoft template without the Microsoft-managed name' {
        (Get-CIPPCAPolicyByName -Policies @((New-Policy 'a' 'Require MFA' 'c7503427-338e-4c5e-902d-abe252abfb43')) -DisplayName 'Require MFA').id | Should -Be 'a'
    }
}

Describe 'New-CIPPCAPolicy with policies sharing the name' {
    It 'refuses with a 400 before writing anything, and logs why' {
        $Existing = @((New-Policy 'a' 'Block legacy'), (New-Policy 'b' 'Block legacy'), (New-Policy 'c' 'Block legacy'))
        $Thrown = $null
        try { Invoke-Deploy 'Block legacy' $Existing } catch { $Thrown = $_ }
        $Thrown.Exception | Should -BeOfType ([System.ArgumentException])
        $Thrown.Exception.Message | Should -Be "3 Conditional Access policies are named 'Block legacy'. Rename or delete the duplicates."
        Get-CippErrorStatusCode -ErrorRecord $Thrown | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
        $script:GraphWrites.Count | Should -Be 0
        @($script:Logs.Where({ $_.Sev -eq 'Warning' -and $_.Message -eq $Thrown.Exception.Message })).Count | Should -Be 1
    }

    It 'updates the policy CIPP created when the other one is Microsoft-managed' {
        $Existing = @((New-Policy 'managed' $script:Managed '4200930c-0da2-4e33-ca01-000000000007'), (New-Policy 'ours' $script:Managed))
        $null = Invoke-Deploy $script:Managed $Existing
        @($script:GraphWrites.Where({ $_.Uri -like '*/conditionalAccess/policies*' }).Uri) | Should -Be @('https://graph.microsoft.com/beta/identity/conditionalAccess/policies/ours')
    }

    It 'updates the single match as before' {
        $null = Invoke-Deploy 'Block legacy' @((New-Policy 'a' 'Block legacy'), (New-Policy 'b' 'Other'))
        @($script:GraphWrites.Where({ $_.Uri -like '*/conditionalAccess/policies*' }).Uri) | Should -Be @('https://graph.microsoft.com/beta/identity/conditionalAccess/policies/a')
    }

    It 'creates the policy when none has the name' {
        $null = Invoke-Deploy 'Block legacy' @((New-Policy 'b' 'Other'))
        @($script:GraphWrites.Where({ $_.Uri -like '*/conditionalAccess/policies*' }).Type) | Should -Be @('POST')
    }
}

Describe 'Deploying a template whose custom authentication strength already exists by name' {
    BeforeAll {
        function New-StrengthTemplate($Combinations) {
            [ordered]@{
                displayName   = 'Require strong MFA'
                state         = 'disabled'
                conditions    = @{ users = @{ includeUsers = @('All') }; applications = @{ includeApplications = @('All') }; clientAppTypes = @('all') }
                grantControls = @{ operator = 'OR'; builtInControls = @(); authenticationStrength = @{ displayName = 'Strong MFA'; policyType = 'custom'; requirementsSatisfied = 'mfa'; allowedCombinations = $Combinations } }
            }
        }
        $script:TenantStrengths = @([pscustomobject]@{ id = 'strength-1'; displayName = 'Strong MFA'; policyType = 'custom'; allowedCombinations = @('fido2') })
    }
    BeforeEach {
        $script:GraphWrites = [System.Collections.Generic.List[object]]::new()
        $script:Logs = [System.Collections.Generic.List[object]]::new()
        Mock New-GraphGETRequest { if ($uri -like '*authenticationStrength/policies*') { $script:TenantStrengths } else { @() } }
    }

    It 'updates the strength''s methods when they differ, through <Path>' -ForEach @(@{ Path = 'New-CIPPCAPolicy' }, @{ Path = 'Resolve-CIPPCADependencies' }) {
        $Template = New-StrengthTemplate @('windowsHelloForBusiness', 'fido2')
        if ($Path -eq 'New-CIPPCAPolicy') {
            $null = New-CIPPCAPolicy -RawJSON ($Template | ConvertTo-Json -Depth 10) -TenantFilter 'contoso.com' -State 'disabled' -Overwrite $true -DisableSD $true -PreloadedCAPolicies @()
        } else {
            $Map = Resolve-CIPPCADependencies -TenantFilter 'contoso.com' -PolicyObjects @(($Template | ConvertTo-Json -Depth 10 | ConvertFrom-Json)) -AllAuthStrengthPolicies $script:TenantStrengths
            $Map.AuthStrength['Strong MFA'] | Should -Be 'strength-1'
        }

        $Update = @($script:GraphWrites.Where({ $_.Uri -like '*/policies/strength-1/updateAllowedCombinations' }))
        $Update.Count | Should -Be 1
        @(($Update[0].Body | ConvertFrom-Json).allowedCombinations) | Should -Be @('windowsHelloForBusiness', 'fido2')
        $script:GraphWrites.Where({ $_.Uri -like '*authenticationStrength/policies' }).Count | Should -Be 0
        $script:Logs.Message | Should -Contain 'Updated the allowed methods of Authentication Strength Policy: Strong MFA'
    }

    It 'leaves the strength alone when it already allows the same methods' {
        $script:TenantStrengths[0].allowedCombinations = @('fido2', 'windowsHelloForBusiness')
        try {
            $null = New-CIPPCAPolicy -RawJSON (New-StrengthTemplate @('windowsHelloForBusiness', 'fido2') | ConvertTo-Json -Depth 10) -TenantFilter 'contoso.com' -State 'disabled' -Overwrite $true -DisableSD $true -PreloadedCAPolicies @()
        } finally { $script:TenantStrengths[0].allowedCombinations = @('fido2') }

        $script:GraphWrites.Where({ $_.Uri -like '*updateAllowedCombinations' }).Count | Should -Be 0
    }
}
