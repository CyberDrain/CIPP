# Intune refuses an auto-from-connector EDR policy on a tenant that is not connected to Defender, with a
# message that says nothing. The cached connector state turns that into one a technician can act on.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function New-GraphGETRequest { param($uri, $tenantid) }
    function New-GraphPOSTRequest { param($uri, $tenantid, $type, $body) }
    function New-CIPPDbRequest { param($TenantFilter, $Type) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Set-CIPPDefenderEDRPolicy.ps1')
}

Describe 'Set-CIPPDefenderEDRPolicy when Intune refuses the policy' {
    BeforeEach {
        Mock New-GraphGETRequest { }
        Mock New-GraphPOSTRequest { throw 'An error has occurred' }
        Mock Write-LogMessage { }
    }

    It 'points to the connector baseline when the tenant is <Name>' -ForEach @(
        @{ Name = 'not set up'; Row = [pscustomobject]@{ partnerState = 'notSetUp' } }
        @{ Name = 'deprovisioned'; Row = [pscustomobject]@{ id = 'c'; partnerState = 'unavailable' } }
    ) {
        Mock New-CIPPDbRequest { $Row }

        { Set-CIPPDefenderEDRPolicy -TenantFilter 'contoso.onmicrosoft.com' -EDR @{ Config = $true; SampleSharing = $true } } |
            Should -Throw '*not connected to Microsoft Defender for Endpoint*Intune Compliance Connector*'
    }

    It 'keeps Microsoft''s message when <Name>' -ForEach @(
        @{ Name = 'the connector is up'; Config = $true; Row = [pscustomobject]@{ id = 'c'; partnerState = 'enabled' } }
        @{ Name = 'the cache holds a failed read'; Config = $true; Row = [pscustomobject]@{ partnerState = 'unavailable' } }
        @{ Name = 'the policy does not use the connector'; Config = $false; Row = [pscustomobject]@{ partnerState = 'notSetUp' } }
    ) {
        Mock New-CIPPDbRequest { $Row }

        { Set-CIPPDefenderEDRPolicy -TenantFilter 'contoso.onmicrosoft.com' -EDR @{ Config = $Config; SampleSharing = $true } } |
            Should -Throw 'An error has occurred'
    }
}
