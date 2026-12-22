# Policy mode of the auto-labeling baseline: Compare-CIPPAutoSensitivityLabelPolicy -PolicyMode and the one mode write
# Set-CIPPAutoSensitivityLabelPolicy accepts. Leave is the compare as the deploy uses it and is covered by its own file.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue
    $script:Fixture = Get-Content (Join-Path $RepoRoot 'Tests/Security/Fixtures/AutoLabelDeploy.json') -Raw
    $script:Calls = [System.Collections.Generic.List[object]]::new()
    function Write-LogMessage { param($headers, $API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$($Exception.Exception.Message)" } }
    function New-ExoRequest {
        [CmdletBinding()]
        param($tenantid, $cmdlet, $cmdParams, [switch]$Compliance, $useSystemMailbox, [switch]$SkipTextReplacement)
        $script:Calls.Add([pscustomobject]@{ cmdlet = $cmdlet; cmdParams = $cmdParams })
    }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPAutoSensitivityLabelPolicy.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Set-CIPPAutoSensitivityLabelPolicy.ps1')

    function Copy-Object($Value) { $Value | ConvertTo-Json -Depth 50 | ConvertFrom-Json }
    function Get-Policy($Name) { foreach ($Policy in $script:Policies) { if ($Policy.Name -eq $Name) { return $Policy } } }
    function Invoke-Compare($Template, $PolicyMode) {
        if ($PolicyMode) {
            Compare-CIPPAutoSensitivityLabelPolicy -Template $Template -Labels $script:Labels -Policies $script:Policies -Rules $script:Rules -PolicyMode $PolicyMode
        } else {
            Compare-CIPPAutoSensitivityLabelPolicy -Template $Template -Labels $script:Labels -Policies $script:Policies -Rules $script:Rules
        }
    }
    # The writes of a result without the simulation start, which comes once, last
    function Get-Calls($Result) { @($Result.Writes | Where-Object { -not $_.Params.Contains('StartSimulation') } | ForEach-Object { "$($_.Cmdlet) $((@($_.Params.Keys) -join ','))" }) }
    function Assert-RestartLast($Result) {
        $Restarts = @($Result.Writes | Where-Object { $_.Params.Contains('StartSimulation') })
        $Restarts.Count | Should -Be 1
        $Result.Writes[-1].Params.Contains('StartSimulation') | Should -BeTrue
    }
    # The Regulated template with its overwrite pair changed, which is one policy Set when the policy is in simulation
    function New-DriftTemplate {
        $Template = Copy-Object $script:Reads.Templates.Regulated
        $Template.ApplySensitivityLabelOverwriteWorkloads = 'None'
        $Template
    }
    # The Regulated template with a missing rule and an Exchange location the policy does not hold: three kinds of write
    function New-BigDriftTemplate {
        $Template = New-DriftTemplate
        $Template | Add-Member ExchangeLocation @('All')
        $Template.Rules += [pscustomobject]@{ Name = 'Regulated 5 extra-SPO'; Workload = 'SharePoint'; AdvancedRule = $Template.Rules[3].AdvancedRule }
        $Template
    }
}

Describe 'Compare-CIPPAutoSensitivityLabelPolicy -PolicyMode' {
    BeforeEach {
        $script:Reads = $script:Fixture | ConvertFrom-Json
        $script:Labels = $script:Reads.Labels
        $script:Policies = @($script:Reads.Policies)
        $script:Rules = @($script:Reads.Rules)
    }

    Context 'Leave' {
        It 'is the default and never writes the mode of a policy that is <Mode>' -ForEach @(
            @{ Mode = 'Enable' }
            @{ Mode = 'Disable' }
            @{ Mode = 'TestWithoutNotifications' }
        ) {
            (Get-Policy 'Regulated data policy').Mode = $Mode
            $Default = Invoke-Compare (New-DriftTemplate)
            $Leave = Invoke-Compare (New-DriftTemplate) 'Leave'
            $Leave.State | Should -Be $Default.State
            @(Get-Calls $Leave) | Should -Be @(Get-Calls $Default)
            foreach ($Write in $Leave.Writes) { $Write.Params.Contains('Mode') | Should -BeFalse }
        }
    }

    Context 'Simulation' {
        It 'sets a policy that is <Mode> back to simulation with one write, ahead of any restart of its simulation' -ForEach @(
            @{ Mode = 'Enable' }
            @{ Mode = 'Disable' }
        ) {
            (Get-Policy 'Regulated data policy').Mode = $Mode
            $Result = Invoke-Compare $script:Reads.Templates.Regulated 'Simulation'
            $Result.State | Should -Be 'Drift'
            @(Get-Calls $Result) | Should -Be @('Set-AutoSensitivityLabelPolicy Identity,Mode')
            Assert-RestartLast $Result
            $Result.Writes[0].Params['Mode'] | Should -Be 'TestWithoutNotifications'
            $Result.Writes[0].Params['Identity'] | Should -Be 'Regulated data policy'
            @($Result.Differences) | Should -Be @('Mode')
            $Result.Message | Should -BeLike "Updated auto-labeling policy 'Regulated data policy': set it back to simulation*"
        }

        It 'tells the technician to start the simulation, not that the change applied at once, after setting a policy that is on back to simulation' {
            (Get-Policy 'Regulated data policy').Mode = 'Enable'
            $Message = (Invoke-Compare $script:Reads.Templates.Regulated 'Simulation').Message
            $Message | Should -BeLike '*A new simulation was started*'
            $Message | Should -Not -BeLike '*This policy is on*'
        }

        It 'puts the mode first among the other repairs of a policy that is on, with any restart last' {
            (Get-Policy 'Regulated data policy').Mode = 'Enable'
            $Result = Invoke-Compare (New-BigDriftTemplate) 'Simulation'
            $Result.State | Should -Be 'Drift'
            $Calls = @(Get-Calls $Result)
            $Calls[0] | Should -Be 'Set-AutoSensitivityLabelPolicy Identity,Mode'
            @($Calls | Where-Object { $_ -like '*Mode' }).Count | Should -Be 1
            Assert-RestartLast $Result
            $Calls | Should -Contain 'Set-AutoSensitivityLabelPolicy Identity,AddExchangeLocation'
            $Calls | Should -Contain 'New-AutoSensitivityLabelRule Name,Policy,Workload,AdvancedRule'
            $Calls | Should -Contain 'Set-AutoSensitivityLabelPolicy Identity,OverwriteLabel,ApplySensitivityLabelOverwriteWorkloads'
            @($Result.Differences) | Should -Contain 'Mode'
        }

        It 'writes nothing about the mode of a policy that is in simulation (<Mode>)' -ForEach @(
            @{ Mode = 'TestWithoutNotifications' }
            @{ Mode = 'TestWithNotifications' }
        ) {
            (Get-Policy 'Regulated data policy').Mode = $Mode
            $Result = Invoke-Compare $script:Reads.Templates.Regulated 'Simulation'
            $Result.State | Should -Be 'InSync'
            $Result.Writes | Should -BeNullOrEmpty
            $Drift = Invoke-Compare (New-DriftTemplate) 'Simulation'
            @(Get-Calls $Drift) | Should -Be @('Set-AutoSensitivityLabelPolicy Identity,OverwriteLabel,ApplySensitivityLabelOverwriteWorkloads')
        }

        It 'sends no mode for a policy whose mode is not known, and repairs it as usual' {
            (Get-Policy 'Regulated data policy').Mode = $null
            $Result = Invoke-Compare (New-DriftTemplate) 'Simulation'
            $Result.State | Should -Be 'Drift'
            foreach ($Write in $Result.Writes) { $Write.Params.Contains('Mode') | Should -BeFalse }
        }

        It 'still sets a policy that is <Mode> back to simulation, and only that, when it is <Case>' -ForEach @(
            @{ Case = 'limited to named sites'; State = 'ScopeDiffers'; Mode = 'Enable'; Edit = { (Get-Policy 'Regulated data policy').SharePointLocation = @('https://contoso.sharepoint.com/sites/finance') } }
            @{ Case = 'held by a label the tenant does not have'; State = 'LabelMissing'; Mode = 'Disable'; Edit = { $script:Labels = @() } }
            @{ Case = 'blocked by a rule name another policy holds'; State = 'RuleNameTaken'; Mode = 'Enable'; Edit = { $script:Rules = @($script:Rules | ForEach-Object { if ($_.Name -eq 'Regulated 1 identifiers-SPO') { $_.ParentPolicyName = 'Email only policy'; $_.Policy = '00000000-0000-4000-8000-000000000002' }; $_ }) } }
        ) {
            (Get-Policy 'Regulated data policy').Mode = $Mode
            & $Edit
            $Result = Invoke-Compare $script:Reads.Templates.Regulated 'Simulation'
            $Result.State | Should -Be $State
            @(Get-Calls $Result) | Should -Be @('Set-AutoSensitivityLabelPolicy Identity,Mode')
            $Result.Writes[0].Params['Mode'] | Should -Be 'TestWithoutNotifications'
            @($Result.Differences) | Should -Contain 'Mode'
            $Result.Message | Should -BeLike 'Only a return to simulation is possible because *'
        }

        It 'writes nothing about the mode of a policy in simulation that is <Case>' -ForEach @(
            @{ Case = 'limited to named sites'; Edit = { (Get-Policy 'Regulated data policy').SharePointLocation = @('https://contoso.sharepoint.com/sites/finance') } }
            @{ Case = 'held by a label the tenant does not have'; Edit = { $script:Labels = @() } }
        ) {
            & $Edit
            $Result = Invoke-Compare $script:Reads.Templates.Regulated 'Simulation'
            $Result.Writes | Should -BeNullOrEmpty
            $Result.Message | Should -BeLike 'Nothing was written: *'
        }

        It 'writes nothing, not even the mode, to a policy that is being deleted' {
            (Get-Policy 'Regulated data policy').Mode = 'PendingDeletion'
            $Result = Invoke-Compare $script:Reads.Templates.Regulated 'Simulation'
            $Result.State | Should -Be 'PendingDeletion'
            $Result.Writes | Should -BeNullOrEmpty
        }

        It 'sends no mode when the policy does not exist yet' {
            $Template = New-DriftTemplate
            $Template.Name = 'Brand new'
            foreach ($Rule in $Template.Rules) { $Rule.Name = "$($Rule.Name) new" }
            $Result = Invoke-Compare $Template 'Simulation'
            $Result.State | Should -Be 'Missing'
            foreach ($Write in $Result.Writes) { $Write.Params.Contains('Mode') -and $Write.Cmdlet -like 'Set-*' | Should -BeFalse }
        }

        It 'sets a policy that is on back to simulation even when it has no drift to repair beyond the mode' {
            (Get-Policy 'Email only policy').Mode = 'Enable'
            $Result = Invoke-Compare $script:Reads.Templates.Email 'Simulation'
            @(Get-Calls $Result) | Should -Be @('Set-AutoSensitivityLabelPolicy Identity,Mode')
            Assert-RestartLast $Result
        }
    }

    Context 'On' {
        It 'finds a policy that is on in line' {
            (Get-Policy 'Regulated data policy').Mode = 'Enable'
            $Result = Invoke-Compare $script:Reads.Templates.Regulated 'On'
            $Result.State | Should -Be 'InSync'
            $Result.Writes | Should -BeNullOrEmpty
        }

        It 'grades a policy that is <Mode> and otherwise in line as not on, and writes nothing' -ForEach @(
            @{ Mode = 'TestWithoutNotifications'; Words = 'still in simulation'; Next = 'turn it on from Auto-labeling Policies after reviewing the simulation.' }
            @{ Mode = 'TestWithNotifications'; Words = 'still in simulation'; Next = 'turn it on from Auto-labeling Policies after reviewing the simulation.' }
            @{ Mode = 'Disable'; Words = 'off'; Next = 'on Auto-labeling Policies return it to simulation, review the results once the simulation has finished, then turn it on.' }
        ) {
            (Get-Policy 'Regulated data policy').Mode = $Mode
            $Result = Invoke-Compare $script:Reads.Templates.Regulated 'On'
            $Result.State | Should -Be 'NotOn'
            $Result.Writes | Should -BeNullOrEmpty
            @($Result.Differences) | Should -Be @('Mode')
            $Result.Message | Should -Be "Auto-labeling policy 'Regulated data policy' already has everything the template sets, but it is $Words and this baseline expects it on. Nothing was written: $Next"
        }

        It 'repairs a policy in simulation as usual, names the mode too, and never writes the mode' {
            $Leave = Invoke-Compare (New-BigDriftTemplate) 'Leave'
            $Result = Invoke-Compare (New-BigDriftTemplate) 'On'
            $Result.State | Should -Be 'Drift'
            @(Get-Calls $Result) | Should -Be @(Get-Calls $Leave)
            foreach ($Write in $Result.Writes) { $Write.Params.Contains('Mode') | Should -BeFalse }
            @($Result.Differences) | Should -Be (@($Leave.Differences) + @('Mode'))
            $Result.Message | Should -BeLike '*It is not on yet and this baseline expects it on: turn it on from Auto-labeling Policies after reviewing the simulation.'
        }

        It 'repairs a policy that is on like any other under Expect it on, in line on its mode, and never writes the mode' {
            (Get-Policy 'Regulated data policy').Mode = 'Enable'
            $Leave = Invoke-Compare (New-DriftTemplate) 'Leave'
            $Result = Invoke-Compare (New-DriftTemplate) 'On'
            $Result.State | Should -Be 'Drift'
            @(Get-Calls $Result) | Should -Be @(Get-Calls $Leave)
            @(Get-Calls $Result).Count | Should -BeGreaterThan 0
            foreach ($Write in $Result.Writes) { $Write.Params.Contains('Mode') | Should -BeFalse }
            @($Result.Differences) | Should -Be @($Leave.Differences)
            $Result.Message | Should -BeLike '*This policy is on: the change applies at once*'
        }

        It 'repairs a policy that is off and names that it should be on, without writing the mode' {
            (Get-Policy 'Regulated data policy').Mode = 'Disable'
            $Result = Invoke-Compare (New-DriftTemplate) 'On'
            $Result.State | Should -Be 'Drift'
            foreach ($Write in $Result.Writes) { $Write.Params.Contains('Mode') | Should -BeFalse }
            @($Result.Differences) | Should -Contain 'Mode'
            $Result.Message | Should -BeLike '*It is off and this baseline expects it on: on Auto-labeling Policies return it to simulation, review the results once the simulation has finished, then turn it on.'
        }
    }

    It 'refuses a policy mode it does not know' {
        { Invoke-Compare $script:Reads.Templates.Regulated 'Enable' } | Should -Throw
    }
}

Describe 'Set-CIPPAutoSensitivityLabelPolicy and the mode write' {
    BeforeEach { $script:Calls.Clear() }

    It 'sends the write that sets a policy back to simulation' {
        $Comparison = [pscustomobject]@{ Name = 'Regulated data policy'; Writes = @([pscustomobject]@{ Cmdlet = 'Set-AutoSensitivityLabelPolicy'; Params = [ordered]@{ Identity = 'Regulated data policy'; Mode = 'TestWithoutNotifications' }; Summary = 'set it back to simulation'; Doing = 'setting the policy back to simulation' }) }
        $Outcome = Set-CIPPAutoSensitivityLabelPolicy -TenantFilter 'contoso.onmicrosoft.com' -Comparison $Comparison -APIName 'Baselines'
        $Outcome.Failure | Should -BeNullOrEmpty
        $script:Calls.Count | Should -Be 1
        $script:Calls[0].cmdlet | Should -Be 'Set-AutoSensitivityLabelPolicy'
        $script:Calls[0].cmdParams['Mode'] | Should -Be 'TestWithoutNotifications'
    }

    It 'refuses to send <Mode> to <Cmdlet> and sends nothing' -ForEach @(
        @{ Cmdlet = 'Set-AutoSensitivityLabelPolicy'; Mode = 'Enable'; Identity = 'Identity' }
        @{ Cmdlet = 'Set-AutoSensitivityLabelPolicy'; Mode = 'Disable'; Identity = 'Identity' }
        @{ Cmdlet = 'Set-AutoSensitivityLabelPolicy'; Mode = 'TestWithNotifications'; Identity = 'Identity' }
        @{ Cmdlet = 'Set-AutoSensitivityLabelRule'; Mode = 'TestWithoutNotifications'; Identity = 'Identity' }
    ) {
        $Comparison = [pscustomobject]@{ Name = 'Regulated data policy'; Writes = @([pscustomobject]@{ Cmdlet = $Cmdlet; Params = [ordered]@{ Identity = 'x'; Mode = $Mode }; Summary = 'did it'; Doing = 'doing it' }) }
        { Set-CIPPAutoSensitivityLabelPolicy -TenantFilter 'contoso.onmicrosoft.com' -Comparison $Comparison -APIName 'Baselines' } | Should -Throw "*may not carry Mode*"
        $script:Calls.Count | Should -Be 0
    }
}
