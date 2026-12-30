# Mail-enabled license groups are left through an Exchange bulk request. A failure without a target, which is
# what a refused batch gives, used to be reported as "Removed".

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Public = Join-Path $RepoRoot 'Modules/CIPPCore/Public'
    . (Join-Path $Public 'GraphHelper/Resolve-CippExoBulkResult.ps1')
    . (Join-Path $Public 'GraphHelper/Get-CippExoErrorText.ps1')
    . (Join-Path $Public 'Remove-CIPPLicense.ps1')

    function New-GraphGetRequest { param($uri, $tenantid) }
    function New-ExoBulkRequest { param($tenantid, $cmdletArray) }
    function Get-CIPPLicenseSkuName { param($SkuIds, $TenantFilter) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
}

Describe 'Remove-CIPPLicense mail-enabled license groups' {
    BeforeEach {
        Mock New-GraphGetRequest {
            if ($uri -like '*memberOf*') {
                foreach ($Name in 'one', 'two') { [pscustomobject]@{ id = "g-$Name"; displayName = $Name; assignedLicenses = @('sku'); mailEnabled = $true; groupTypes = @() } }
            } else {
                [pscustomobject]@{ id = 'u1'; displayName = 'User'; userPrincipalName = 'u@contoso.com'; licenseAssignmentStates = @() }
            }
        }
    }

    It 'reports only the groups Exchange refused as failed' {
        Mock New-ExoBulkRequest {
            $cmdletArray[0].OperationGuid | Should -Be 'g-one'
            [pscustomobject]@{ error = 'Exchange batch request failed (HTTP 503)'; target = $null; OperationGuid = 'g-one' }
            [pscustomobject]@{ Success = $true; OperationGuid = 'g-two' }
        }
        $Result = @(Remove-CIPPLicense -userid 'u1' -username 'u@contoso.com' -TenantFilter 'contoso.com')
        $Result | Should -Contain 'Failed to remove User from mail-enabled license group one.'
        $Result | Should -Contain 'Removed User from mail-enabled license group two'
        $Result | Should -Not -Contain 'Removed User from mail-enabled license group one'
    }
}
