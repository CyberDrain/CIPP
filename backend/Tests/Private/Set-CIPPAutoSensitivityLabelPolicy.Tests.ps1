# Pester tests for Set-CIPPAutoSensitivityLabelPolicy: sending the compare's writes in order, checked first, stopping at the first failure

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue
    $script:Fixture = Get-Content (Join-Path $RepoRoot 'Tests/Security/Fixtures/AutoLabelDeploy.json') -Raw
    $script:Calls = [System.Collections.Generic.List[object]]::new()
    $script:Logs = [System.Collections.Generic.List[object]]::new()
    function Write-LogMessage { param($headers, $API, $tenant, $message, $sev, $LogData) $script:Logs.Add([pscustomobject]@{ Sev = $sev; Tenant = $tenant; API = $API; Message = $message; Headers = $headers; LogData = $LogData }) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$($Exception.Exception.Message)" } }
    function New-ExoRequest {
        [CmdletBinding()]
        param($tenantid, $cmdlet, $cmdParams, [switch]$Compliance, $useSystemMailbox, [switch]$SkipTextReplacement)
        $script:Calls.Add([pscustomobject]@{ tenantid = $tenantid; cmdlet = $cmdlet; cmdParams = $cmdParams; Compliance = [bool]$Compliance; useSystemMailbox = $useSystemMailbox; SkipTextReplacement = [bool]$SkipTextReplacement })
        if ($script:FailOn -and $script:Calls.Count -eq $script:FailOn) { Write-Error $script:FailWith; return }
    }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Compare-CIPPAutoSensitivityLabelPolicy.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Set-CIPPAutoSensitivityLabelPolicy.ps1')

    function Copy-Object($Value) { $Value | ConvertTo-Json -Depth 50 | ConvertFrom-Json }
    function Get-Comparison($Template) {
        Compare-CIPPAutoSensitivityLabelPolicy -Template $Template -Labels $script:Reads.Labels -Policies $script:Reads.Policies -Rules $script:Reads.Rules
    }
    function New-MissingTemplate {
        $Template = Copy-Object $script:Reads.Templates.Regulated
        $Template.Name = 'Brand new'
        foreach ($Rule in $Template.Rules) { $Rule.Name = "$($Rule.Name) new" }
        $Template
    }
    function Invoke-Set($Comparison) {
        Set-CIPPAutoSensitivityLabelPolicy -TenantFilter 'contoso.onmicrosoft.com' -Comparison $Comparison -APIName 'AddAutoSensitivityLabelPolicy' -Headers @{ 'x-ms-client-principal' = 'abc' }
    }
    # A comparison as the compare returns it, with one write of the given cmdlet and parameters
    function New-Comparison($Cmdlet, $Params) {
        [pscustomobject]@{ Name = 'Brand new'; Writes = @([pscustomobject]@{ Cmdlet = $Cmdlet; Params = $Params; Summary = 'did it'; Doing = 'doing it' }) }
    }
}

Describe 'Set-CIPPAutoSensitivityLabelPolicy' {
    BeforeEach {
        $script:Reads = $script:Fixture | ConvertFrom-Json
        $script:Calls.Clear()
        $script:Logs.Clear()
        $script:FailOn = 0
        $script:FailWith = ''
    }

    Context 'sending the writes' {
        It 'sends every write of a create in order, to the compliance endpoint as the system mailbox, without variable replacement' {
            $Comparison = Get-Comparison (New-MissingTemplate)
            $Outcome = Invoke-Set $Comparison
            $Outcome.Failure | Should -BeNullOrEmpty
            @($script:Calls.cmdlet) | Should -Be @($Comparison.Writes.Cmdlet)
            $script:Calls.Count | Should -Be 10
            $script:Calls[-1].cmdParams.StartSimulation | Should -BeTrue
            @($script:Calls.tenantid | Select-Object -Unique) | Should -Be @('contoso.onmicrosoft.com')
            @($script:Calls.Compliance | Select-Object -Unique) | Should -Be @($true)
            @($script:Calls.useSystemMailbox | Select-Object -Unique) | Should -Be @($true)
            @($script:Calls.SkipTextReplacement | Select-Object -Unique) | Should -Be @($true)
            @($Outcome.Done) | Should -Be @($Comparison.Writes.Summary)
        }

        It 'sends AdvancedRule as the JSON text of the compare, and a percent sign in it is not a variable' {
            $Template = New-MissingTemplate
            $Template.Rules[0].AdvancedRule.Condition.SubConditions += [pscustomobject]@{ ConditionName = 'ContentExtensionMatchesWords'; Value = @('100%tax%') }
            $Comparison = Get-Comparison $Template
            $null = Invoke-Set $Comparison
            $Sent = $script:Calls[1].cmdParams.AdvancedRule
            $Sent | Should -BeOfType [string]
            $Sent | Should -BeExactly $Comparison.Writes[1].Params.AdvancedRule
            $Sent | Should -BeLike '*100%tax%*'
            $script:Calls[1].SkipTextReplacement | Should -BeTrue
        }

        It 'sends the parameters as the compare built them, with real booleans' {
            $Comparison = Get-Comparison (New-MissingTemplate)
            $null = Invoke-Set $Comparison
            $script:Calls[0].cmdParams.Mode | Should -Be 'TestWithoutNotifications'
            $script:Calls[0].cmdParams.OverwriteLabel | Should -BeFalse
            $script:Calls[0].cmdParams.OverwriteLabel | Should -BeOfType [bool]
            $script:Calls[1].cmdParams.Policy | Should -Be 'Brand new'
        }

        It 'sends nothing for a comparison with no writes' {
            $Outcome = Invoke-Set (Get-Comparison $script:Reads.Templates.Regulated)
            $script:Calls.Count | Should -Be 0
            $Outcome.Done | Should -BeNullOrEmpty
            $Outcome.Failure | Should -BeNullOrEmpty
        }

        It 'reads nothing from Microsoft' {
            $null = Invoke-Set (Get-Comparison (New-MissingTemplate))
            @($script:Calls.cmdlet | Where-Object { $_ -like 'Get-*' }) | Should -BeNullOrEmpty
        }

        It 'logs each write that succeeds as information with the tenant and the caller''s headers' {
            $Comparison = Get-Comparison (New-MissingTemplate)
            $null = Invoke-Set $Comparison
            @($script:Logs.Sev | Select-Object -Unique) | Should -Be @('Info')
            $script:Logs.Count | Should -Be 10
            $script:Logs[0].Message | Should -Be "Auto-labeling policy 'Brand new': created the policy 'Brand new' in simulation."
            $script:Logs[0].Tenant | Should -Be 'contoso.onmicrosoft.com'
            $script:Logs[0].API | Should -Be 'AddAutoSensitivityLabelPolicy'
            $script:Logs[0].Headers['x-ms-client-principal'] | Should -Be 'abc'
        }
    }

    Context 'writes it refuses to send' {
        It 'throws an ArgumentException and sends nothing for <Case>' -ForEach @(
            @{ Case = 'a cmdlet that is not a write CIPP sends'; Cmdlet = 'Remove-AutoSensitivityLabelPolicy'; Params = [ordered]@{ Identity = 'x' }; Message = '*is not a write CIPP sends*' }
            @{ Case = 'Mode on an existing policy'; Cmdlet = 'Set-AutoSensitivityLabelPolicy'; Params = [ordered]@{ Identity = 'x'; Mode = 'Enable' }; Message = '*Set-AutoSensitivityLabelPolicy may not carry Mode*' }
            @{ Case = 'turning a policy on at creation'; Cmdlet = 'New-AutoSensitivityLabelPolicy'; Params = [ordered]@{ Name = 'x'; Mode = 'Enable' }; Message = '*may only create a policy in simulation*' }
            @{ Case = 'creating a policy without a mode'; Cmdlet = 'New-AutoSensitivityLabelPolicy'; Params = [ordered]@{ Name = 'x'; Mode = '' }; Message = '*has no value for Mode*' }
            @{ Case = 'a location removal'; Cmdlet = 'Set-AutoSensitivityLabelPolicy'; Params = [ordered]@{ Identity = 'x'; RemoveSharePointLocation = 'All' }; Message = '*may not carry RemoveSharePointLocation*' }
            @{ Case = 'automatic turn-on'; Cmdlet = 'Set-AutoSensitivityLabelPolicy'; Params = [ordered]@{ Identity = 'x'; AutoEnableAfter = '1.00:00:00' }; Message = '*may not carry AutoEnableAfter*' }
            @{ Case = 'a priority'; Cmdlet = 'Set-AutoSensitivityLabelPolicy'; Params = [ordered]@{ Identity = 'x'; Priority = 0 }; Message = '*may not carry Priority*' }
            @{ Case = 'a comment on an existing policy'; Cmdlet = 'Set-AutoSensitivityLabelPolicy'; Params = [ordered]@{ Identity = 'x'; Comment = 'x' }; Message = '*may not carry Comment*' }
            @{ Case = 'a location that is not All'; Cmdlet = 'New-AutoSensitivityLabelPolicy'; Params = [ordered]@{ Name = 'x'; SharePointLocation = 'https://contoso.sharepoint.com' }; Message = '*may only set SharePointLocation to All*' }
            @{ Case = 'an added location that is not All'; Cmdlet = 'Set-AutoSensitivityLabelPolicy'; Params = [ordered]@{ Identity = 'x'; AddOneDriveLocation = 'a@contoso.com' }; Message = '*may only set AddOneDriveLocation to All*' }
            @{ Case = 'a simulation start that is not true'; Cmdlet = 'Set-AutoSensitivityLabelPolicy'; Params = [ordered]@{ Identity = 'x'; StartSimulation = $false }; Message = '*needs StartSimulation as true*' }
            @{ Case = 'StartSimulation on a create'; Cmdlet = 'New-AutoSensitivityLabelPolicy'; Params = [ordered]@{ Name = 'x'; StartSimulation = $true }; Message = '*New-AutoSensitivityLabelPolicy may not carry StartSimulation*' }
            @{ Case = 'a rule priority'; Cmdlet = 'New-AutoSensitivityLabelRule'; Params = [ordered]@{ Name = 'x'; Policy = 'p'; Workload = 'SharePoint'; AdvancedRule = '{}'; Priority = 1 }; Message = '*may not carry Priority*' }
            @{ Case = 'an unknown workload'; Cmdlet = 'New-AutoSensitivityLabelRule'; Params = [ordered]@{ Name = 'x'; Policy = 'p'; Workload = 'Teams'; AdvancedRule = '{}' }; Message = '*unknown workload Teams*' }
            @{ Case = 'a condition that is not JSON text'; Cmdlet = 'Set-AutoSensitivityLabelRule'; Params = [ordered]@{ Identity = 'x'; AdvancedRule = 'SSN' }; Message = '*needs AdvancedRule as JSON text*' }
            @{ Case = 'a condition that is an object'; Cmdlet = 'Set-AutoSensitivityLabelRule'; Params = [ordered]@{ Identity = 'x'; AdvancedRule = [pscustomobject]@{ a = 1 } }; Message = '*needs AdvancedRule as JSON text*' }
            @{ Case = 'a Disabled that is text'; Cmdlet = 'Set-AutoSensitivityLabelRule'; Params = [ordered]@{ Identity = 'x'; Disabled = 'true' }; Message = '*needs Disabled as true or false*' }
            @{ Case = 'a blank value'; Cmdlet = 'Set-AutoSensitivityLabelRule'; Params = [ordered]@{ Identity = ' '; Disabled = $true }; Message = '*has no value for Identity*' }
            @{ Case = 'a write that changes nothing'; Cmdlet = 'Set-AutoSensitivityLabelPolicy'; Params = [ordered]@{ Identity = 'x' }; Message = '*changes nothing*' }
        ) {
            { Invoke-Set (New-Comparison $Cmdlet $Params) } | Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage "Nothing was written to auto-labeling policy 'Brand new': $Message"
            $script:Calls.Count | Should -Be 0
        }

        It 'checks every write before it sends the first' {
            $Comparison = Get-Comparison (New-MissingTemplate)
            $Comparison.Writes[7].Params['Priority'] = 1
            { Invoke-Set $Comparison } | Should -Throw -ExceptionType ([System.ArgumentException])
            $script:Calls.Count | Should -Be 0
            $script:Logs.Count | Should -Be 0
        }

        It 'accepts every write the compare produces for a create and for each kind of repair' {
            $Template = Copy-Object $script:Reads.Templates.Regulated
            $Template.ApplySensitivityLabel = [pscustomobject]@{ DisplayName = 'Public' }
            $Template.ApplySensitivityLabelOverwriteWorkloads = 'None'
            $Template.Rules[3] | Add-Member Disabled $true
            $Template.Rules[3].AdvancedRule.Condition.SubConditions[0].Value[0].Groups[0].Sensitivetypes[0].Confidencelevel = 'High'
            $script:Reads.Policies[0].OneDriveLocation = @()
            $script:Reads.Rules = @($script:Reads.Rules | Where-Object { $_.Name -notlike '*-ODB' })
            foreach ($Comparison in @((Get-Comparison $Template), (Get-Comparison (New-MissingTemplate)))) {
                { Invoke-Set $Comparison } | Should -Not -Throw
            }
            @($script:Calls.cmdlet | Select-Object -Unique) | Should -Be @('Set-AutoSensitivityLabelPolicy', 'New-AutoSensitivityLabelRule', 'Set-AutoSensitivityLabelRule', 'New-AutoSensitivityLabelPolicy')
        }
    }

    Context 'a write that fails' {
        It 'stops at the first failure, sends nothing after it and says what was done and what failed' {
            $script:FailOn = 3
            $script:FailWith = 'The rule could not be created.'
            $Comparison = Get-Comparison (New-MissingTemplate)
            $Outcome = Invoke-Set $Comparison
            $script:Calls.Count | Should -Be 3
            @($Outcome.Done) | Should -Be @("created the policy 'Brand new' in simulation", "added the rule 'Regulated 1 identifiers-SPO new'")
            $Outcome.Failure | Should -Be "Created the policy 'Brand new' in simulation, added the rule 'Regulated 1 identifiers-SPO new', then adding the rule 'Regulated 2 health-SPO new' failed in contoso.onmicrosoft.com: The rule could not be created. Deploy again once that is fixed: a deploy adds what is missing."
        }

        It 'says nothing was written when the first write fails' {
            $script:FailOn = 1
            $script:FailWith = 'Protection label not found.'
            $Outcome = Invoke-Set (Get-Comparison (New-MissingTemplate))
            $script:Calls.Count | Should -Be 1
            $Outcome.Done | Should -BeNullOrEmpty
            $Outcome.Failure | Should -Be "Nothing was written to auto-labeling policy 'Brand new' in contoso.onmicrosoft.com: creating the policy 'Brand new' failed: Protection label not found."
        }

        It 'logs the failure once as an error with its details, after the successes as information' {
            $script:FailOn = 3
            $script:FailWith = 'The rule could not be created.'
            $null = Invoke-Set (Get-Comparison (New-MissingTemplate))
            @($script:Logs.Sev) | Should -Be @('Info', 'Info', 'Error')
            $script:Logs[2].Message | Should -BeLike "Created the policy 'Brand new'*then adding the rule*failed*"
            $script:Logs[2].LogData.NormalizedError | Should -Be 'The rule could not be created.'
            $script:Logs[2].Tenant | Should -Be 'contoso.onmicrosoft.com'
        }

        It 'names a sensitive information type the tenant does not have in plain words' {
            $script:FailOn = 2
            $script:FailWith = "Unable to create advanced rule. Error: Could not find rule pack associated with sensitive information type 'Acme Badge Number'."
            $Outcome = Invoke-Set (Get-Comparison (New-MissingTemplate))
            $Outcome.Failure | Should -BeLike "*adding the rule 'Regulated 1 identifiers-SPO new' failed in contoso.onmicrosoft.com: this tenant has no sensitive information type named 'Acme Badge Number'; create it first.*"
        }

        It 'sends the technician to the policies page when only the start of the simulation fails, because a second deploy finds nothing to write' {
            $Comparison = Get-Comparison (New-MissingTemplate)
            $script:FailOn = $Comparison.Writes.Count
            $script:FailWith = 'Consent has not been given.'
            $Outcome = Invoke-Set $Comparison
            $script:Calls[-1].cmdParams.StartSimulation | Should -BeTrue
            $Outcome.Failure | Should -BeLike '*then starting its simulation failed in contoso.onmicrosoft.com: Consent has not been given. Once that is fixed, use Start simulation on the Auto-labeling Policies page.'
        }

        It 'treats an error Microsoft returns without throwing as a failure of that write' {
            $ErrorActionPreference = 'Continue'
            $script:FailOn = 1
            $script:FailWith = 'A refusal'
            $Outcome = Invoke-Set (Get-Comparison (New-MissingTemplate))
            $Outcome.Failure | Should -BeLike '*A refusal*'
            $script:Logs.Count | Should -Be 1
        }
    }
}
