BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function New-GraphGetRequest { [CmdletBinding()] param($uri, $tenantid, $AsApp) }
    function New-GraphPostRequest { [CmdletBinding()] param($uri, $tenantid, $type, $body, $AsApp, $ContentType, $AddedHeaders) }
    function Set-CIPPStandardsCompareField { [CmdletBinding()] param($FieldName, $CurrentValue, $ExpectedValue, $TenantFilter) }
    function Write-StandardsAlert { [CmdletBinding()] param($object, $tenant, $standardName, $standardId, $message) }
    function Write-LogMessage { [CmdletBinding()] param($API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }
    . (Join-Path $RepoRoot 'Modules/CIPPStandards/Public/Standards/Invoke-CIPPStandardCollaborationDomainRestriction.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'Invoke-CIPPStandardCollaborationDomainRestriction report and alert' {
    BeforeEach {
        Mock Set-CIPPStandardsCompareField { $script:Current = $CurrentValue | ConvertTo-Json -Compress -Depth 5; $script:Expected = $ExpectedValue | ConvertTo-Json -Compress -Depth 5 }
        Mock Write-StandardsAlert { }
        Mock Write-LogMessage { }
        Mock New-GraphGetRequest {
            if ($script:Policy) { [pscustomobject]@{ id = '1'; isOrganizationDefault = $true; definition = @("{`"B2BManagementPolicy`":{`"InvitationsAllowedAndBlockedDomainsPolicy`":$script:Policy}}") } }
        }
    }

    It '<Name>' -ForEach @(
        @{ Name = 'is compliant when the allow list matches in another order'; Policy = '{"AllowedDomains":["contoso.com","fabrikam.com"],"BlockedDomains":[]}'; Wanted = 'fabrikam.com, contoso.com'; Compliant = $true }
        @{ Name = 'is non-compliant when the allow list differs'; Policy = '{"AllowedDomains":["contoso.com","fabrikam.com"]}'; Wanted = 'contoso.com'; Compliant = $false }
        @{ Name = 'is non-compliant when an allow list is wanted and the tenant has no policy'; Policy = $null; Wanted = 'contoso.com'; Compliant = $false }
        @{ Name = 'is compliant without a wanted list when the tenant has a block list only'; Policy = '{"BlockedDomains":["bad.example"]}'; Wanted = ''; Compliant = $true }
        @{ Name = 'is non-compliant without a wanted list when the tenant has no policy'; Policy = $null; Wanted = ''; Compliant = $false }
        @{ Name = 'is non-compliant without a wanted list when both lists are empty'; Policy = '{"AllowedDomains":[],"BlockedDomains":[]}'; Wanted = ''; Compliant = $false }
    ) {
        $script:Policy = $Policy
        Invoke-CIPPStandardCollaborationDomainRestriction -Tenant $script:Tenant -Settings ([pscustomobject]@{ allowedDomains = $Wanted; remediate = $false; alert = $true; report = $true })
        ($script:Current -eq $script:Expected) | Should -Be $Compliant -Because "$script:Current vs $script:Expected"
        Should -Invoke Write-StandardsAlert -Times ([int](-not $Compliant)) -Exactly
    }
}
