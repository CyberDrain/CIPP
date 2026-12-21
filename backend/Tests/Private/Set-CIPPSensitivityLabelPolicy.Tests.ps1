# Pester tests for Set-CIPPSensitivityLabelPolicy: the one write a label policy comparison carries

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:HelperFile = Join-Path $RepoRoot 'Modules/CIPPCore/Public/Set-CIPPSensitivityLabelPolicy.ps1'
    . $script:HelperFile
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPExoHashtable.ps1')

    $script:Calls = [System.Collections.Generic.List[object]]::new()
    $script:Logs = [System.Collections.Generic.List[object]]::new()
    function Write-LogMessage { param($headers, $API, $tenant, $message, $sev, $LogData) $script:Logs.Add([pscustomobject]@{ Sev = $sev; tenant = $tenant; headers = $headers; message = $message }) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$($Exception.Exception.Message)" } }
    function New-ExoRequest {
        [CmdletBinding()]
        param($tenantid, $cmdlet, $cmdParams, [switch]$Compliance, $useSystemMailbox, [switch]$SkipTextReplacement)
        $script:Calls.Add([pscustomobject]@{ tenantid = $tenantid; cmdlet = $cmdlet; cmdParams = $cmdParams; Compliance = [bool]$Compliance; useSystemMailbox = $useSystemMailbox; SkipTextReplacement = [bool]$SkipTextReplacement })
        # Microsoft's refusal of a default label outside the policy (RESULTS-plan-questions Q2e)
        if ($script:Refuse) { Write-Error "|Microsoft.Exchange.Management.UnifiedPolicy.DefaultMipLabelNotFoundException|Default MIP label 'be12e636-a2c6-4691-ad89-937d523808ab' is not found in published labels."; return }
    }

    function Get-Comparison($Cmdlet, $Params) {
        [pscustomobject]@{ Name = 'CIPPLp Probe'; State = 'Drift'; Write = @{ Cmdlet = $Cmdlet; Params = $Params; Summary = "Updated label policy 'CIPPLp Probe': added labels CIPPLp A." } }
    }
    function Invoke-Set($Comparison) {
        Set-CIPPSensitivityLabelPolicy -TenantFilter 'contoso.onmicrosoft.com' -Comparison $Comparison -APIName 'AddSensitivityLabelPolicy' -Headers @{ 'x-ms-client-principal-name' = 'tech@contoso.com' }
    }
}

Describe 'Set-CIPPSensitivityLabelPolicy' {
    BeforeEach {
        $script:Calls.Clear()
        $script:Logs.Clear()
        $script:Refuse = $false
    }

    It 'sends the labels and settings in one Set-LabelPolicy call to the tenant, by Guid, without text replacement' {
        $Comparison = Get-Comparison 'Set-LabelPolicy' ([ordered]@{ Identity = '5aaf0c33-bbc5-4b2c-9350-40f624e6888c'; AddLabels = @('CIPPLp A'); AdvancedSettings = [ordered]@{ defaultlabelid = '329a8cc6-8806-40dc-a5c6-8b06d32e7fad'; mandatory = 'true' } })
        Invoke-Set $Comparison | Should -Be "Updated label policy 'CIPPLp Probe': added labels CIPPLp A."
        $script:Calls.Count | Should -Be 1
        $Call = $script:Calls[0]
        $Call.cmdlet | Should -Be 'Set-LabelPolicy'
        $Call.tenantid | Should -Be 'contoso.onmicrosoft.com'
        $Call.Compliance | Should -BeTrue
        $Call.useSystemMailbox | Should -BeTrue
        $Call.SkipTextReplacement | Should -BeTrue
        $Call.cmdParams.Identity | Should -Be '5aaf0c33-bbc5-4b2c-9350-40f624e6888c'
        $Call.cmdParams.AddLabels | Should -Be @('CIPPLp A')
        $Call.cmdParams.AdvancedSettings['@odata.type'] | Should -Be '#Exchange.GenericHashTable'
        $Call.cmdParams.AdvancedSettings['defaultlabelid'] | Should -Be '329a8cc6-8806-40dc-a5c6-8b06d32e7fad'
        $Call.cmdParams.AdvancedSettings['mandatory'] | Should -Be 'true'
    }

    It 'creates a policy for all users in one New-LabelPolicy call' {
        $Comparison = Get-Comparison 'New-LabelPolicy' ([ordered]@{ Name = 'CIPPLp Copy'; Labels = @('CIPPLp A', 'CIPPLp Child'); ExchangeLocation = 'All'; Comment = 'From CIPP' })
        $null = Invoke-Set $Comparison
        $script:Calls.Count | Should -Be 1
        $script:Calls[0].cmdlet | Should -Be 'New-LabelPolicy'
        $script:Calls[0].cmdParams.ExchangeLocation | Should -Be 'All'
        $script:Calls[0].cmdParams.ContainsKey('AdvancedSettings') | Should -BeFalse
    }

    It 'logs the change after Microsoft accepts it, with the technician and the tenant' {
        $null = Invoke-Set (Get-Comparison 'Set-LabelPolicy' ([ordered]@{ Identity = '5aaf0c33-bbc5-4b2c-9350-40f624e6888c'; AddLabels = @('CIPPLp A') }))
        $script:Logs.Count | Should -Be 1
        $script:Logs[0].Sev | Should -Be 'Info'
        $script:Logs[0].tenant | Should -Be 'contoso.onmicrosoft.com'
        $script:Logs[0].headers.'x-ms-client-principal-name' | Should -Be 'tech@contoso.com'
        $script:Logs[0].message | Should -Be "Updated label policy 'CIPPLp Probe': added labels CIPPLp A."
    }

    It 'logs an error and throws Microsoft''s refusal when the write fails' {
        $script:Refuse = $true
        { Invoke-Set (Get-Comparison 'Set-LabelPolicy' ([ordered]@{ Identity = '5aaf0c33-bbc5-4b2c-9350-40f624e6888c'; AdvancedSettings = [ordered]@{ defaultlabelid = 'be12e636-a2c6-4691-ad89-937d523808ab' } })) } |
            Should -Throw "Could not write label policy 'CIPPLp Probe' in contoso.onmicrosoft.com: *Default MIP label 'be12e636-a2c6-4691-ad89-937d523808ab' is not found in published labels."
        @($script:Logs.Sev) | Should -Be @('Error')
    }

    It 'refuses, without any call, <Case>' -ForEach @(
        @{ Case = 'a comparison with nothing to write'; Cmdlet = $null; Params = $null; Message = '*there is no write to send*' }
        @{ Case = 'a label removal'; Cmdlet = 'Set-LabelPolicy'; Params = [ordered]@{ Identity = 'x'; RemoveLabels = @('CIPPLp A') }; Message = '*Set-LabelPolicy may not carry RemoveLabels*' }
        @{ Case = 'a location on an existing policy'; Cmdlet = 'Set-LabelPolicy'; Params = [ordered]@{ Identity = 'x'; AddExchangeLocation = 'All' }; Message = '*Set-LabelPolicy may not carry AddExchangeLocation*' }
        @{ Case = 'a new policy for named users'; Cmdlet = 'New-LabelPolicy'; Params = [ordered]@{ Name = 'P'; Labels = @('CIPPLp A'); ExchangeLocation = 'Demo User' }; Message = '*New-LabelPolicy may not carry ExchangeLocation Demo User*' }
        @{ Case = 'a blank setting value, which Microsoft reads as clearing the setting'; Cmdlet = 'Set-LabelPolicy'; Params = [ordered]@{ Identity = 'x'; AdvancedSettings = [ordered]@{ mandatory = '' } }; Message = '*the setting mandatory has no value*' }
        @{ Case = 'another cmdlet'; Cmdlet = 'Remove-LabelPolicy'; Params = [ordered]@{ Identity = 'x' }; Message = '*there is no write to send*' }
    ) {
        $Comparison = [pscustomobject]@{ Name = 'CIPPLp Probe'; Write = if ($Cmdlet) { @{ Cmdlet = $Cmdlet; Params = $Params; Summary = 's' } } }
        { Invoke-Set $Comparison } | Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage $Message
        $script:Calls.Count | Should -Be 0
        $script:Logs.Count | Should -Be 0
    }

    It 'never reads from Microsoft' {
        $null = Invoke-Set (Get-Comparison 'Set-LabelPolicy' ([ordered]@{ Identity = 'x'; AddLabels = @('CIPPLp A') }))
        @($script:Calls.cmdlet).Where({ $_ -like 'Get-*' }) | Should -BeNullOrEmpty
        $Ast = [System.Management.Automation.Language.Parser]::ParseFile($script:HelperFile, [ref]$null, [ref]$null)
        $Commands = $Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] -and $args[0].GetCommandName() -match '^New-(Exo|Graph)' }, $true)
        @($Commands.Extent.Text) | Should -Be @('New-ExoRequest -tenantid $TenantFilter -cmdlet $Write.Cmdlet -cmdParams $Params -Compliance -useSystemMailbox $true -SkipTextReplacement -ErrorAction Stop')
    }
}
