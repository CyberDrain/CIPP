# Pester tests for Invoke-ExecAutoSensitivityLabelPolicyMode

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Path = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Security/Compliance-SensitivityLabel'

    ([PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')).GetMethod('Add').Invoke(
        $null, @('HttpStatusCode', [System.Net.HttpStatusCode]))

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    $script:Logs = [System.Collections.Generic.List[object]]::new()
    function Write-LogMessage { param($Headers, $API, $tenant, $message, $Sev, $LogData) $script:Logs.Add([pscustomobject]@{ Sev = $Sev; message = $message }) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$($Exception.Exception.Message)" } }
    function New-ExoRequest {
        [CmdletBinding()]
        param($tenantid, $cmdlet, $cmdParams, [switch]$Compliance, $useSystemMailbox)
        $script:Calls.Add([pscustomobject]@{ cmdlet = $cmdlet; cmdParams = $cmdParams; Compliance = $Compliance.IsPresent })
        if ($cmdlet -eq 'Get-AutoSensitivityLabelPolicy') {
            switch ($script:ReadMode) {
                'Throw' { throw 'The request was refused by Microsoft.' }
                'NotFound' { throw "Ex6F9304|Microsoft.Exchange.Configuration.Tasks.ManagementObjectNotFoundException|The operation couldn't be performed because object '$($cmdParams.Identity)' couldn't be found on 'FfoConfigurationSession'." }
                'WriteError' { Write-Error 'Failed to get the Compliance URL for contoso.onmicrosoft.com, invalid URL - check the Anchor and try again.'; return }
                default { $script:Policy }
            }
        } elseif ($script:WriteFails) {
            throw 'The operation could not be performed.'
        }
    }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CippErrorStatusCode.ps1')
    . (Join-Path $Path 'Invoke-ExecAutoSensitivityLabelPolicyMode.ps1')

    $script:Guid = 'aaaaaaaa-0000-0000-0000-000000000001'
    function Invoke-Mode($Action, $Guid = $script:Guid) {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'ExecAutoSensitivityLabelPolicyMode' }
            Headers = @{}
            Query   = [pscustomobject]@{}
            Body    = [pscustomobject]@{ tenantFilter = 'contoso.onmicrosoft.com'; Guid = $Guid; Action = $Action }
        }
        Invoke-ExecAutoSensitivityLabelPolicyMode -Request $Request -TriggerMetadata $null
    }
    function Get-Writes { @($script:Calls.Where({ $_.cmdlet -ne 'Get-AutoSensitivityLabelPolicy' })) }
    function Set-Policy($Mode, $Status = 'Completed', $Date = $null) {
        $script:Policy = [pscustomobject]@{ Name = 'Finance auto-label'; Guid = $script:Guid; Mode = $Mode; TestModeStatus = $Status; LastSimulationCompletionDate = $Date }
    }
}

Describe 'Invoke-ExecAutoSensitivityLabelPolicyMode' {
    BeforeEach {
        $script:Calls = [System.Collections.Generic.List[object]]::new()
        $script:Logs.Clear()
        $script:ReadMode = 'Ok'
        $script:WriteFails = $false
        Set-Policy 'TestWithoutNotifications'
    }

    It 'answers 400 without any call when the policy GUID is <Case>' -ForEach @(
        @{ Case = 'missing'; Value = '' }
        @{ Case = 'a name'; Value = 'Finance auto-label' }
        @{ Case = 'empty'; Value = '00000000-0000-0000-0000-000000000000' }
    ) {
        (Invoke-Mode 'TurnOff' $Value).StatusCode | Should -Be 400
        $script:Calls.Count | Should -Be 0
    }

    It 'answers 400 without any call when the action is <Action>' -ForEach @(
        @{ Action = $null }
        @{ Action = '' }
        @{ Action = 'Enable' }
        @{ Action = 'turnon' }
        @{ Action = 'Delete' }
        @{ Action = 'RestartSimulation' }
    ) {
        $Response = Invoke-Mode $Action
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -BeLike 'Action must be*'
        $script:Calls.Count | Should -Be 0
    }

    It 'sends <Action> from <From> with exactly <Sent> and reads the policy by its GUID first' -ForEach @(
        @{ Action = 'TurnOn'; From = 'TestWithoutNotifications'; Sent = @{ Mode = 'Enable' } }
        @{ Action = 'Simulation'; From = 'Enable'; Sent = @{ Mode = 'TestWithoutNotifications'; StartSimulation = $true } }
        @{ Action = 'Simulation'; From = 'Disable'; Sent = @{ Mode = 'TestWithoutNotifications'; StartSimulation = $true } }
        @{ Action = 'StartSimulation'; From = 'TestWithoutNotifications'; Sent = @{ StartSimulation = $true } }
        @{ Action = 'TurnOff'; From = 'Enable'; Sent = @{ Mode = 'Disable' } }
        @{ Action = 'TurnOff'; From = 'TestWithoutNotifications'; Sent = @{ Mode = 'Disable' } }
    ) {
        Set-Policy $From
        $Response = Invoke-Mode $Action
        $Response.StatusCode | Should -Be 200
        $script:Calls[0].cmdlet | Should -Be 'Get-AutoSensitivityLabelPolicy'
        $script:Calls[0].cmdParams.Identity | Should -Be $script:Guid
        $script:Calls[0].Compliance | Should -BeTrue
        $Writes = Get-Writes
        $Writes.Count | Should -Be 1
        $Writes[0].cmdlet | Should -Be 'Set-AutoSensitivityLabelPolicy'
        $Writes[0].Compliance | Should -BeTrue
        $Expected = @{ Identity = $script:Guid } + $Sent
        @($Writes[0].cmdParams.Keys | Sort-Object) | Should -Be @($Expected.Keys | Sort-Object)
        foreach ($Key in $Expected.Keys) { $Writes[0].cmdParams[$Key] | Should -Be $Expected[$Key] }
        @($script:Logs.Sev) | Should -Be @('Info')
    }

    It 'refuses to turn a policy on before a simulation has finished (<Status>, completion date <Date>), without a write' -ForEach @(
        @{ Status = 'NotCompleted'; Date = $null }
        @{ Status = 'NotCompleted'; Date = '2026-12-22T09:15:00Z' }
        @{ Status = 'JobSubmissionFailed'; Date = $null }
        @{ Status = $null; Date = $null }
    ) {
        Set-Policy 'TestWithoutNotifications' $Status $Date
        $Response = Invoke-Mode 'TurnOn'
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -BeLike 'Run the simulation first and review its results in Purview*'
        (Get-Writes).Count | Should -Be 0
        @($script:Logs.Sev) | Should -Be @('Warning')
    }

    It 'turns a policy on when Microsoft reports the simulation as completed, with or without a completion date' -ForEach @(
        @{ Date = $null }
        @{ Date = '2026-12-22T09:15:00Z' }
    ) {
        Set-Policy 'TestWithoutNotifications' 'Completed' $Date
        (Invoke-Mode 'TurnOn').StatusCode | Should -Be 200
        (Get-Writes)[0].cmdParams.Mode | Should -Be 'Enable'
    }

    It 'starts a new simulation when the last one reads <Status>' -ForEach @(
        @{ Status = 'NotCompleted' }
        @{ Status = 'JobSubmissionFailed' }
        @{ Status = 'Completed' }
    ) {
        Set-Policy 'TestWithoutNotifications' $Status
        (Invoke-Mode 'StartSimulation').StatusCode | Should -Be 200
        (Get-Writes)[0].cmdParams.StartSimulation | Should -BeTrue
    }

    It 'asks for the simulation results with the read by GUID' {
        $null = Invoke-Mode 'TurnOff'
        $script:Calls[0].cmdParams.IncludeTestModeResults | Should -BeTrue
    }

    It 'refuses <Action> on a policy that is <From>, without a write' -ForEach @(
        @{ Action = 'TurnOn'; From = 'Enable' }
        @{ Action = 'TurnOn'; From = 'Disable' }
        @{ Action = 'Simulation'; From = 'TestWithoutNotifications' }
        @{ Action = 'StartSimulation'; From = 'Enable' }
        @{ Action = 'StartSimulation'; From = 'Disable' }
        @{ Action = 'TurnOff'; From = 'Disable' }
    ) {
        Set-Policy $From
        $Response = Invoke-Mode $Action
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -BeLike "*Finance auto-label*"
        (Get-Writes).Count | Should -Be 0
        @($script:Logs.Sev) | Should -Be @('Warning')
    }

    It 'refuses <Action> on a policy that is being deleted, without a write' -ForEach @(
        @{ Action = 'TurnOn' }
        @{ Action = 'Simulation' }
        @{ Action = 'StartSimulation' }
        @{ Action = 'TurnOff' }
    ) {
        Set-Policy 'PendingDeletion'
        $Response = Invoke-Mode $Action
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -BeLike '*is being deleted*'
        (Get-Writes).Count | Should -Be 0
    }

    It 'answers 404 without a write when Microsoft cannot find the policy, and logs a warning' {
        $script:ReadMode = 'NotFound'
        $Response = Invoke-Mode 'TurnOff'
        $Response.StatusCode | Should -Be 404
        (Get-Writes).Count | Should -Be 0
        @($script:Logs.Sev) | Should -Be @('Warning')
    }

    It 'answers 500, never 404 or success, and writes nothing when the read <ReadMode>' -ForEach @(
        @{ ReadMode = 'Throw' }
        @{ ReadMode = 'WriteError' }
    ) {
        $script:ReadMode = $ReadMode
        $Response = Invoke-Mode 'TurnOff'
        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike 'Could not read auto-labeling policy*'
        (Get-Writes).Count | Should -Be 0
        @($script:Logs.Sev) | Should -Be @('Error')
    }

    It 'answers 500 with no success text and logs an error when Microsoft refuses the write' {
        $script:WriteFails = $true
        $Response = Invoke-Mode 'TurnOff'
        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike 'Failed to change auto-labeling policy*'
        $Response.Body.Results | Should -Not -BeLike 'Turned off*'
        @($script:Logs.Sev) | Should -Be @('Error')
    }
}
