# Pester tests for Invoke-RemoveSensitivityLabelPolicy and Invoke-ExecSensitivityLabelPolicyRetry

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Path = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Security/Compliance-SensitivityLabel'

    ([PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')).GetMethod('Add').Invoke(
        $null, @('HttpStatusCode', [System.Net.HttpStatusCode]))

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    function Write-LogMessage { param($Headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$($Exception.Exception.Message)" } }
    function New-ExoRequest {
        [CmdletBinding()]
        param($tenantid, $cmdlet, $cmdParams, [switch]$Compliance, $useSystemMailbox)
        $script:Calls.Add([pscustomobject]@{ cmdlet = $cmdlet; cmdParams = $cmdParams })
        if ($cmdlet -eq 'Get-LabelPolicy') {
            switch ($script:ReadMode) {
                'Throw' { throw 'The request was refused by Microsoft.' }
                'WriteError' { Write-Error 'Failed to get the Compliance URL for contoso.onmicrosoft.com, invalid URL - check the Anchor and try again.'; return }
                default { $script:Policies }
            }
        } elseif ($script:WriteFails) {
            throw 'The operation could not be performed.'
        }
    }

    . (Join-Path $Path 'Invoke-RemoveSensitivityLabelPolicy.ps1')
    . (Join-Path $Path 'Invoke-ExecSensitivityLabelPolicyRetry.ps1')

    function Invoke-Endpoint($Command, $Name) {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = $Command }
            Headers = @{}
            Query   = [pscustomobject]@{}
            Body    = [pscustomobject]@{ tenantFilter = 'contoso.onmicrosoft.com'; Name = $Name }
        }
        & "Invoke-$Command" -Request $Request -TriggerMetadata $null
    }
    function Get-Writes { @($script:Calls | Where-Object { $_.cmdlet -ne 'Get-LabelPolicy' }) }
}

Describe '<Command>' -ForEach @(
    @{ Command = 'RemoveSensitivityLabelPolicy'; Write = 'Remove-LabelPolicy' }
    @{ Command = 'ExecSensitivityLabelPolicyRetry'; Write = 'Set-LabelPolicy' }
) {
    BeforeEach {
        $script:Calls = [System.Collections.Generic.List[object]]::new()
        $script:ReadMode = 'Ok'
        $script:WriteFails = $false
        $script:Policies = @(
            [pscustomobject]@{ Name = 'Finance team'; Guid = 'aaaaaaaa-0000-0000-0000-000000000001' }
            [pscustomobject]@{ Name = 'Finance team pilot'; Guid = 'aaaaaaaa-0000-0000-0000-000000000002' }
        )
    }

    It 'answers 400 without any call when no name is given' {
        $Response = Invoke-Endpoint $Command ''
        $Response.StatusCode | Should -Be 400
        $script:Calls.Count | Should -Be 0
    }

    It 'acts on the policy with the exact name, by its Guid' {
        $Response = Invoke-Endpoint $Command 'Finance team'
        $Response.StatusCode | Should -Be 200
        $Writes = Get-Writes
        $Writes.Count | Should -Be 1
        $Writes[0].cmdlet | Should -Be $Write
        $Writes[0].cmdParams.Identity | Should -Be 'aaaaaaaa-0000-0000-0000-000000000001'
    }

    It 'answers 404 after a successful read that holds no policy with that exact name' {
        foreach ($Name in @('finance TEAM', 'Finance', 'Finance team*')) {
            $Response = Invoke-Endpoint $Command $Name
            $Response.StatusCode | Should -Be 404 -Because $Name
        }
        (Get-Writes).Count | Should -Be 0
    }

    It 'answers 404 when the tenant has no label policies at all' {
        $script:Policies = $null
        (Invoke-Endpoint $Command 'Finance team').StatusCode | Should -Be 404
    }

    It 'answers 500, never 404 or success, when the read <ReadMode>' -ForEach @(
        @{ ReadMode = 'Throw' }
        @{ ReadMode = 'WriteError' }
    ) {
        $script:ReadMode = $ReadMode
        $Response = Invoke-Endpoint $Command 'Finance team'
        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike 'Could not read the label policies*'
        (Get-Writes).Count | Should -Be 0
    }

    It 'answers 500 with no success text when Microsoft refuses the write' {
        $script:WriteFails = $true
        $Response = Invoke-Endpoint $Command 'Finance team'
        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike 'Failed to *'
        $Response.Body.Results | Should -Not -BeLike 'Deleted*'
        $Response.Body.Results | Should -Not -BeLike 'Asked Microsoft*'
    }
}

Describe 'ExecSensitivityLabelPolicyRetry request' {
    It 'sends RetryDistribution and nothing else besides the Guid' {
        $script:Calls = [System.Collections.Generic.List[object]]::new()
        $script:ReadMode = 'Ok'
        $script:WriteFails = $false
        $script:Policies = @([pscustomobject]@{ Name = 'Finance team'; Guid = 'aaaaaaaa-0000-0000-0000-000000000001' })
        $null = Invoke-Endpoint 'ExecSensitivityLabelPolicyRetry' 'Finance team'
        $Params = (Get-Writes)[0].cmdParams
        $Params.RetryDistribution | Should -BeTrue
        @($Params.Keys | Sort-Object) | Should -Be @('Identity', 'RetryDistribution')
    }
}
