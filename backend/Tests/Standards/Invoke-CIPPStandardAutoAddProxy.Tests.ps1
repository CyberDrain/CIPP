# A failed Set-Mailbox comes back as a record whose error is plain text. Handling it must not end the run.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPStandards/Public/Standards/Invoke-CIPPStandardAutoAddProxy.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GraphHelper/Get-CippException.ps1')

    function Test-CIPPStandardLicense { param($StandardName, $TenantFilter, $Preset, $RequiredCapabilities) $true }
    function Test-CIPPRerun { param($Tenant, $API, $Interval) $false }
    function New-CIPPDbRequest { param($TenantFilter, $Type) }
    function New-ExoBulkRequest { param($tenantid, $cmdletArray) }
    function Write-LogMessage { param($API, $Tenant, $Message, $Sev, $LogData) }
    function Write-StandardsAlert { param($message, $object, $tenant, $standardName, $standardId) }
    function Get-NormalizedError { param($Message) $Message }
    function Set-CIPPStandardsCompareField { param($FieldName, $CurrentValue, $ExpectedValue, $TenantFilter) }
}

Describe 'Invoke-CIPPStandardAutoAddProxy' {
    It 'logs the Exchange error and goes on with the next domain' {
        Mock New-CIPPDbRequest {
            if ($Type -eq 'Mailboxes') { return [pscustomobject]@{ UPN = 'a@contoso.com'; primarySmtpAddress = 'a@contoso.com'; AdditionalEmailAddresses = '' } }
            foreach ($Name in 'one.com', 'two.com') { [pscustomobject]@{ DomainName = $Name } }
        }
        Mock New-ExoBulkRequest { [pscustomobject]@{ error = 'Exchange batch request failed (HTTP 401)'; target = $null } }
        Mock Write-LogMessage {}
        Invoke-CIPPStandardAutoAddProxy -Tenant 'contoso.com' -Settings @{ remediate = $true }
        Should -Invoke New-ExoBulkRequest -Times 2 -Exactly
        Should -Invoke Write-LogMessage -Times 2 -Exactly -ParameterFilter { $Sev -eq 'Error' -and $Message -like '*HTTP 401*' }
    }
}
