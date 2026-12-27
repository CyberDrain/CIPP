BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function New-GraphGetRequest { param($uri, $tenantid) }
    function New-CIPPDbRequest { param($TenantFilter, $Type) }
    function Write-AlertTrace { param($cmdletName, $tenantFilter, $data) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }
    function Get-CIPPTextReplacement { param($TenantFilter, $Text) $Text }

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

Describe 'App credential expiry alerts: excluded apps' {
    BeforeEach {
        $script:Captured = $null
        Mock Write-AlertTrace { $script:Captured = @($data) }
        Mock New-GraphGetRequest { @(
                [PSCustomObject]@{ appId = 'app-1'; displayName = 'Workflow'; passwordCredentials = @([PSCustomObject]@{ keyId = 'k1'; endDateTime = $Soon }) }
                [PSCustomObject]@{ appId = 'app-2'; displayName = 'Payroll'; passwordCredentials = @([PSCustomObject]@{ keyId = 'k2'; endDateTime = $Soon }) }
                [PSCustomObject]@{ appId = 'app-3'; displayName = 'Backup'; passwordCredentials = @([PSCustomObject]@{ keyId = 'k3'; endDateTime = $Soon }) }
            ) }
    }

    It 'reports every app when no exclusions are set' {
        Get-CIPPAlertAppSecretExpiry -TenantFilter 'contoso.onmicrosoft.com'
        $script:Captured.AppId | Should -Be @('app-1', 'app-2', 'app-3')
    }

    It 'skips apps listed by display name or app id, ignoring case and spaces' {
        Get-CIPPAlertAppSecretExpiry -TenantFilter 'contoso.onmicrosoft.com' -InputValue ' workflow , APP-3,'
        $script:Captured.AppId | Should -Be @('app-2')
    }

    It 'matches the whole display name, so a name that starts with an excluded one is still reported' {
        Mock New-GraphGetRequest { @(
                [PSCustomObject]@{ appId = 'app-1'; displayName = 'CIPP'; passwordCredentials = @([PSCustomObject]@{ keyId = 'k1'; endDateTime = $Soon }) }
                [PSCustomObject]@{ appId = 'app-2'; displayName = 'CIPP - Test'; passwordCredentials = @([PSCustomObject]@{ keyId = 'k2'; endDateTime = $Soon }) }
            ) }
        Get-CIPPAlertAppSecretExpiry -TenantFilter 'contoso.onmicrosoft.com' -InputValue 'cipp'
        $script:Captured.AppId | Should -Be @('app-2')
    }

    It 'expands custom variables in the exclusion list' {
        Mock Get-CIPPTextReplacement { 'Workflow,Payroll' } -ParameterFilter { $Text -eq '%excludedapps%' }
        Get-CIPPAlertAppSecretExpiry -TenantFilter 'contoso.onmicrosoft.com' -InputValue '%excludedapps%'
        $script:Captured.AppId | Should -Be @('app-3')
    }

    It 'skips excluded app certificates and SAML service principals' {
        Mock New-CIPPDbRequest -ParameterFilter { $Type -eq 'Apps' } { @(
                [PSCustomObject]@{ appId = 'app-1'; displayName = 'Workflow'; keyCredentials = @([PSCustomObject]@{ keyId = 'c1'; endDateTime = $Soon }) }
                [PSCustomObject]@{ appId = 'app-2'; displayName = 'Payroll'; keyCredentials = @([PSCustomObject]@{ keyId = 'c2'; endDateTime = $Soon }) }
            ) }
        Mock New-CIPPDbRequest -ParameterFilter { $Type -eq 'ServicePrincipals' } { @(
                [PSCustomObject]@{ id = 'sp-1'; appId = 'app-9'; displayName = 'Saml App'; preferredTokenSigningKeyEndDateTime = $Soon.ToString('o'); preferredTokenSigningKeyThumbprint = 'T' }
            ) }
        Get-CIPPAlertAppCertificateExpiry -TenantFilter 'contoso.onmicrosoft.com' -InputValue 'Workflow,app-9'
        $script:Captured.Id | Should -Be @('app-2-c2')
    }
}
