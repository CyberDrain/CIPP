BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    ([PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')).GetMethod('Add').Invoke(
        $null, @('HttpStatusCode', [System.Net.HttpStatusCode]))
    class HttpResponseContext { [int]$StatusCode; [object]$Body }

    function Get-CIPPBaseline { param($ID) }
    function New-CIPPBaseline { param($Baseline, $User, $Source, $SHA, $SourcePath, [bool]$LocalChanges) }
    function Get-CIPPBaselineDefinition { param($Name) }
    function Get-CIPPBaselineOutOfScopeAssignment { param($Assignments) }
    function Write-LogMessage { param($headers, $API, $message, $Sev, $tenant, $LogData) }
    function Get-CippException { param($Exception) }
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Get-CippErrorStatusCode.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Tenant/Standards/Invoke-ExecBaselineAddStandard.ps1')

    $script:Request = [pscustomobject]@{
        Params  = @{ CIPPEndpoint = 'ExecBaselineAddStandard' }
        Headers = @{}
        Body    = [pscustomobject]@{ baselineId = 'b-1'; standard = 'OauthConsentLowSec' }
    }
}

Describe 'Invoke-ExecBaselineAddStandard' {
    It 'refuses a retired standard, names its replacement and saves nothing' {
        Mock Get-CIPPBaselineDefinition {
            if ($Name -eq 'OauthConsentLowSec') { [pscustomobject]@{ name = $Name; label = 'Low-risk consent'; deprecated = $true; replacedBy = 'OauthConsent' } }
            else { [pscustomobject]@{ name = $Name; label = 'Require admin consent' } }
        }
        Mock Get-CIPPBaseline { }
        Mock New-CIPPBaseline { }
        Mock Write-LogMessage { }

        $Response = Invoke-ExecBaselineAddStandard -Request $script:Request
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -BeLike '*Low-risk consent is retired*Add Require admin consent instead.'
        Should -Invoke New-CIPPBaseline -Times 0
        Should -Invoke Write-LogMessage -Times 1 -ParameterFilter { $Sev -eq 'Warning' }
    }
}
