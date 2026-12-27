# The cached connector tells "never connected" (notSetUp) apart from "could not be read" (unavailable,
# no id), so a baseline does not take a failed read for a missing connector.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function New-GraphGetRequest { param($uri, $tenantid, $AsApp) }
    function New-GraphBulkRequest { param($tenantid, $Requests) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }
    function Get-NormalizedError { param($Message) $Message }
    function Get-CippException { param($Exception) }
    function Add-CIPPDbItem {
        param($TenantFilter, $Type, $Data, [switch]$AddCount, [switch]$ClearOnEmpty)
        $script:Rows = @($Data)
        $script:ClearOnEmpty = $ClearOnEmpty.IsPresent
    }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPMDEConnector.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheMDEOnboarding.ps1')
}

Describe 'Set-CIPPDBCacheMDEOnboarding' {
    BeforeEach {
        $script:Rows = $null
        $script:Status = 200
        Mock New-GraphBulkRequest {
            $Body = if ($script:Status -eq 200) { @{ '@odata.context' = 'x'; id = 'fc780465-2017-40d4-a0c5-307022471b92'; partnerState = 'enabled' } } else { @{ error = @{ message = 'refused' } } }
            [pscustomobject]@{ id = 'connector'; status = $script:Status; body = [pscustomobject]$Body }
        }
        # The same answer through New-GraphGetRequest, which only throws the message on a failure
        Mock New-GraphGetRequest {
            if ($script:Status -ne 200) { throw 'refused' }
            [pscustomobject]@{ '@odata.context' = 'x'; id = 'fc780465-2017-40d4-a0c5-307022471b92'; partnerState = 'enabled' }
        }
        Mock Write-LogMessage { }
    }

    It 'stores the connector' {
        Set-CIPPDBCacheMDEOnboarding -TenantFilter 'contoso.onmicrosoft.com'

        $script:Rows[0].id | Should -Be 'fc780465-2017-40d4-a0c5-307022471b92'
        $script:Rows[0].partnerState | Should -Be 'enabled'
        $script:Rows[0].PSObject.Properties.Name | Should -Not -Contain '@odata.context'
        $script:ClearOnEmpty | Should -BeTrue -Because 'verification can follow provisioning within five minutes and must remove the recent notSetUp row'
    }

    It 'stores <State> when Graph answers <Status>' -ForEach @(
        @{ Status = 404; State = 'notSetUp' }
        @{ Status = 403; State = 'unavailable' }
    ) {
        $script:Status = $Status

        Set-CIPPDBCacheMDEOnboarding -TenantFilter 'contoso.onmicrosoft.com'

        $script:Rows[0].partnerState | Should -Be $State
        $script:Rows[0].id | Should -BeNullOrEmpty
        $script:ClearOnEmpty | Should -Be ($Status -eq 404)
    }
}
