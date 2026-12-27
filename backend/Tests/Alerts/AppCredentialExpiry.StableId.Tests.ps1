BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function New-GraphGetRequest { param($uri, $tenantid) }
    function New-CIPPDbRequest { param($TenantFilter, $Type) }
    function Write-AlertTrace { param($cmdletName, $tenantFilter, $data) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }

    . (Join-Path $RepoRoot 'Modules/CIPPAlerts/Public/Alerts/Get-CIPPAlertAppSecretExpiry.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPAlerts/Public/Alerts/Get-CIPPAlertAppCertificateExpiry.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GraphHelper/Get-AlertContentHash.ps1')

    $Soon = (Get-Date).AddDays(10)
}

Describe 'App credential expiry alerts: stable item Id' {
    BeforeEach {
        $script:Captured = $null
        Mock Write-AlertTrace { $script:Captured = @($data) }
    }

    It 'gives each expiring secret an Id of appId and keyId, and the snooze hash keys on it' {
        Mock New-GraphGetRequest { @(
                [PSCustomObject]@{ appId = 'app-1'; displayName = 'Workflow'; passwordCredentials = @(
                        [PSCustomObject]@{ keyId = 'key-a'; displayName = 'a'; endDateTime = $Soon }
                        [PSCustomObject]@{ keyId = 'key-b'; displayName = 'b'; endDateTime = $Soon }
                    )
                }
            ) }
        Get-CIPPAlertAppSecretExpiry -TenantFilter 'contoso.onmicrosoft.com'

        $script:Captured.Id | Should -Be @('app-1-key-a', 'app-1-key-b')
        $Hash = Get-AlertContentHash -AlertItem $script:Captured[0]
        $Hash.KeyField | Should -Be 'Id'
        $Hash.RawKey | Should -Be 'app-1-key-a'
    }

    It 'gives app certificates appId-keyId and SAML signing certificates appId-thumbprint' {
        Mock New-CIPPDbRequest -ParameterFilter { $Type -eq 'Apps' } { @(
                [PSCustomObject]@{ appId = 'app-1'; displayName = 'App'; keyCredentials = @(
                        [PSCustomObject]@{ keyId = 'cert-a'; endDateTime = $Soon }
                        [PSCustomObject]@{ keyId = 'cert-b'; endDateTime = $Soon }
                    )
                }
            ) }
        Mock New-CIPPDbRequest -ParameterFilter { $Type -eq 'ServicePrincipals' } { @(
                [PSCustomObject]@{ id = 'sp-1'; appId = 'app-1'; displayName = 'App'; preferredTokenSigningKeyEndDateTime = $Soon.ToString('o'); preferredTokenSigningKeyThumbprint = 'THUMB' }
            ) }
        Get-CIPPAlertAppCertificateExpiry -TenantFilter 'contoso.onmicrosoft.com'

        $script:Captured.Id | Should -Be @('app-1-cert-a', 'app-1-cert-b', 'app-1-THUMB')
    }
}
