# Pester tests for Invoke-RemoveAutoSensitivityLabelPolicy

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
    . (Join-Path $Path 'Invoke-RemoveAutoSensitivityLabelPolicy.ps1')

    $script:Guid = 'aaaaaaaa-0000-0000-0000-000000000001'
    function Invoke-Remove($Guid = $script:Guid) {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'RemoveAutoSensitivityLabelPolicy' }
            Headers = @{}
            Query   = [pscustomobject]@{}
            Body    = [pscustomobject]@{ tenantFilter = 'contoso.onmicrosoft.com'; Guid = $Guid }
        }
        Invoke-RemoveAutoSensitivityLabelPolicy -Request $Request -TriggerMetadata $null
    }
    function Get-Writes { @($script:Calls.Where({ $_.cmdlet -ne 'Get-AutoSensitivityLabelPolicy' })) }
}

Describe 'Invoke-RemoveAutoSensitivityLabelPolicy' {
    BeforeEach {
        $script:Calls = [System.Collections.Generic.List[object]]::new()
        $script:Logs.Clear()
        $script:ReadMode = 'Ok'
        $script:WriteFails = $false
        $script:Policy = [pscustomobject]@{ Name = 'Finance auto-label'; Guid = $script:Guid; Mode = 'TestWithoutNotifications' }
    }

    It 'answers 400 without any call when the policy GUID is <Case>' -ForEach @(
        @{ Case = 'missing'; Value = '' }
        @{ Case = 'a name'; Value = 'Finance auto-label' }
        @{ Case = 'empty'; Value = '00000000-0000-0000-0000-000000000000' }
    ) {
        (Invoke-Remove $Value).StatusCode | Should -Be 400
        $script:Calls.Count | Should -Be 0
        @($script:Logs.Sev) | Should -Be @('Warning')
    }

    It 'reads the policy by its GUID and deletes that policy, telling the technician the labels on files stay' {
        $Response = Invoke-Remove
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -BeLike "*'Finance auto-label'*Labels already applied stay on files*"
        $script:Calls[0].cmdParams.Identity | Should -Be $script:Guid
        $Writes = Get-Writes
        $Writes.Count | Should -Be 1
        $Writes[0].cmdlet | Should -Be 'Remove-AutoSensitivityLabelPolicy'
        $Writes[0].Compliance | Should -BeTrue
        $Writes[0].cmdParams.Identity | Should -Be $script:Guid
        @($script:Logs.Sev) | Should -Be @('Info')
    }

    It 'answers 404 without a write when Microsoft cannot find the policy' {
        $script:ReadMode = 'NotFound'
        (Invoke-Remove).StatusCode | Should -Be 404
        (Get-Writes).Count | Should -Be 0
        @($script:Logs.Sev) | Should -Be @('Warning')
    }

    It 'answers 400 without a write when the policy is already being deleted' {
        $script:Policy.Mode = 'PendingDeletion'
        $Response = Invoke-Remove
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -BeLike '*already being deleted*'
        (Get-Writes).Count | Should -Be 0
    }

    It 'answers 500, never 404 or success, and deletes nothing when the read <ReadMode>' -ForEach @(
        @{ ReadMode = 'Throw' }
        @{ ReadMode = 'WriteError' }
    ) {
        $script:ReadMode = $ReadMode
        $Response = Invoke-Remove
        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike 'Could not read auto-labeling policy*'
        (Get-Writes).Count | Should -Be 0
        @($script:Logs.Sev) | Should -Be @('Error')
    }

    It 'answers 500 with no success text and logs an error when Microsoft refuses the delete' {
        $script:WriteFails = $true
        $Response = Invoke-Remove
        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike 'Failed to delete auto-labeling policy*'
        $Response.Body.Results | Should -Not -BeLike 'Deleted*'
        @($script:Logs.Sev) | Should -Be @('Error')
    }
}
