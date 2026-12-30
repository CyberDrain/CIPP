BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $BackendRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Tenant/Standards/Invoke-ExecUpdateBaselineDeviation.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Get-CIPPIntuneCompareExclusions.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Compare-CIPPIntuneObject.ps1')

    ([PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')).GetMethod('Add').Invoke(
        $null, @('HttpStatusCode', [System.Net.HttpStatusCode]))
    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    function Get-CippTable { param($tablename) @{} }
    function ConvertTo-CIPPODataFilterValue { param($Value) $Value }
    function Get-CIPPAzDataTableEntity { param($Filter) $script:Row }
    function Add-CIPPAzDataTableEntity { param($Entity, [switch]$Force) $script:Saved = $Entity }
    function Add-CIPPBaselineHistoryEvent { param($TenantFilter, $Standard, $Mode, $TriggeredBy, $Outcome, $Detail) }
    function Write-LogMessage { param($headers, $API, $message, $Sev) }
    function Get-CippErrorStatusCode { param($ErrorRecord) 500 }

    function New-CatalogPolicy($Value) {
        ConvertTo-Json -Compress -Depth 20 -InputObject @{
            name     = 'Policy'
            settings = @(@{ id = '0'; settingInstance = @{ settingDefinitionId = 'wake'; choiceSettingValue = @{ value = "wake_$Value"; children = @() } } })
        }
    }
    function Invoke-Triage($Action, $Path) {
        $Principal = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{"userDetails":"tech"}'))
        Invoke-ExecUpdateBaselineDeviation -Request ([pscustomobject]@{
                Params  = @{ CIPPEndpoint = 'ExecUpdateBaselineDeviation' }
                Headers = @{ 'x-ms-client-principal' = $Principal }
                Body    = [pscustomobject]@{ action = $Action; tenantFilter = 'contoso.com'; standard = 'IntuneTemplate#1'; path = $Path; reason = 'ok' }
            })
    }
}

Describe 'Accepting one property of a settings catalog deviation' {
    BeforeEach {
        # Catalog deviations are named after the setting, not after a property of the stored policy.
        $script:Row = [pscustomobject]@{
            Status        = 'Drift'
            AcceptedPaths = '{}'
            ExpectedValue = New-CatalogPolicy 1
            CurrentValue  = New-CatalogPolicy 0
            Diff          = '[{"Property":"Require a password on wake","ExpectedValue":"Enabled","ReceivedValue":"Disabled"}]'
        }
    }

    It 'is Accepted when that was the only deviation' {
        $Response = Invoke-Triage 'AcceptPath' 'Require a password on wake'

        $Response.StatusCode | Should -Be 200
        $script:Saved.Status | Should -Be 'Accepted'
        $Response.Body.Results | Should -Not -Match 'untriaged'
    }

    It 'is Partially Accepted while another setting still deviates' {
        $script:Row.Diff = '[{"Property":"Require a password on wake"},{"Property":"Screen lock"}]'

        $Response = Invoke-Triage 'AcceptPath' 'Require a password on wake'

        $script:Saved.Status | Should -Be 'Partially Accepted'
        $Response.Body.Results | Should -Match '1 untriaged deviating property keeps alerting'
    }
}
