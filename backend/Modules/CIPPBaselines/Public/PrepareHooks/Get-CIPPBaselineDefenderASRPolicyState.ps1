function Get-CIPPBaselineDefenderASRPolicyState {
    <#
    .SYNOPSIS
        Prepare hook for DefenderASRPolicy: the 'ASR Default rules' settings catalog policy.
    .DESCRIPTION
        Parses the attack surface reduction rules group from the cached policy. A rule counts
        as enabled when it is in the group and not set to off. Every rule that is on, or that
        the baseline wants on, must be in the configured mode: the mode reads as one value when
        they agree and names the rules in another mode when they do not.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $Policies = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'IntuneConfigurationPolicies')
    if ($Policies.Count -eq 0 -and -not (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'IntuneConfigurationPolicies')) {
        return @{ Current = $null }
    }
    $Policy = @($Policies.Where({ "$($_.name)" -eq 'ASR Default rules' })) | Select-Object -First 1

    $ASRPrefix = 'device_vendor_msft_policy_config_defender_attacksurfacereductionrules'
    $ASRRuleDefMap = @{
        'blockexecutionofpotentiallyobfuscatedscripts'                               = 'blockObfuscatedScripts'
        'blockadobereaderfromcreatingchildprocesses'                                 = 'blockAdobeChild'
        'blockwin32apicallsfromofficemacros'                                         = 'blockWin32Macro'
        'blockcredentialstealingfromwindowslocalsecurityauthoritysubsystem'          = 'blockCredentialStealing'
        'blockprocesscreationsfrompsexecandwmicommands'                              = 'blockPSExec'
        'blockpersistencethroughwmieventsubscription'                                = 'wmiPersistence'
        'blockuseofcopiedorimpersonatedsystemtools'                                  = 'blockSystemTools'
        'blockofficeapplicationsfromcreatingexecutablecontent'                       = 'blockOfficeExes'
        'blockofficeapplicationsfrominjectingcodeintootherprocesses'                 = 'blockOfficeApps'
        'blockrebootingmachineinsafemode'                                            = 'blockSafeMode'
        'blockexecutablefilesrunningunlesstheymeetprevalenceagetrustedlistcriterion' = 'blockYoungExe'
        'blockjavascriptorvbscriptfromlaunchingdownloadedexecutablecontent'          = 'blockJSVB'
        'blockwebshellcreationforservers'                                            = 'blockWebshellForServers'
        'blockofficecommunicationappfromcreatingchildprocesses'                      = 'blockOfficeComChild'
        'blockallofficeapplicationsfromcreatingchildprocesses'                       = 'blockOfficeChild'
        'blockuntrustedunsignedprocessesthatrunfromusb'                              = 'blockUntrustedUSB'
        'useadvancedprotectionagainstransomware'                                     = 'enableRansomwareVac'
        'blockexecutablecontentfromemailclientandwebmail'                            = 'blockExesMail'
        'blockabuseofexploitedvulnerablesigneddrivers'                               = 'blockUnsignedDrivers'
    }
    # Definition variable name (PascalCase-ish, as the classic declared them) per graded key.
    $VariableNameMap = @{
        blockObfuscatedScripts = 'BlockObfuscatedScripts'; blockAdobeChild = 'BlockAdobeChild'; blockWin32Macro = 'BlockWin32Macro'
        blockCredentialStealing = 'BlockCredentialStealing'; blockPSExec = 'BlockPSExec'; wmiPersistence = 'WMIPersistence'
        blockSystemTools = 'BlockSystemTools'; blockOfficeExes = 'BlockOfficeExes'; blockOfficeApps = 'BlockOfficeApps'
        blockSafeMode = 'BlockSafeMode'; blockYoungExe = 'BlockYoungExe'; blockJSVB = 'blockJSVB'
        blockWebshellForServers = 'BlockWebshellForServers'; blockOfficeComChild = 'blockOfficeComChild'; blockOfficeChild = 'blockOfficeChild'
        blockUntrustedUSB = 'BlockUntrustedUSB'; enableRansomwareVac = 'EnableRansomwareVac'; blockExesMail = 'BlockExesMail'
        blockUnsignedDrivers = 'BlockUnsignedDrivers'
    }

    $RuleModes = @{}
    $RuleExclusions = @{}
    $OnlyExclusions = $null
    foreach ($Setting in @($Policy.settings)) {
        $Instance = $Setting.settingInstance
        if ("$($Instance.settingDefinitionId)" -eq $ASRPrefix -and $Instance.groupSettingCollectionValue) {
            foreach ($Child in @(@($Instance.groupSettingCollectionValue)[0].children)) {
                $RuleSuffix = "$($Child.settingDefinitionId)" -replace "^${ASRPrefix}_", ''
                if ($ASRRuleDefMap.ContainsKey($RuleSuffix)) {
                    $RuleModes[$ASRRuleDefMap[$RuleSuffix]] = ("$($Child.choiceSettingValue.value)" -split '_')[-1]
                    $RuleExclusions["$($Child.settingDefinitionId)"] = @($Child.choiceSettingValue.children).Where({ "$($_.settingDefinitionId)" -like '*_perruleexclusions' })
                }
            }
        } elseif ("$($Instance.settingDefinitionId)" -eq 'device_vendor_msft_policy_config_defender_attacksurfacereductiononlyexclusions') {
            $OnlyExclusions = $Instance
        }
    }

    $V = $Item.Variables
    $Expected = [ordered]@{
        policyExists = $true
        mode         = [string]($V.Mode.value ?? $V.Mode ?? 'block')
    }
    $Current = [ordered]@{
        policyExists = ($null -ne $Policy)
        mode         = ''
    }
    $GradedRules = [System.Collections.Generic.List[string]]::new()
    $Modes = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Rule in $VariableNameMap.Keys | Sort-Object) {
        $Expected[$Rule] = [bool]$V.($VariableNameMap[$Rule])
        $Current[$Rule] = $RuleModes[$Rule] -and $RuleModes[$Rule] -ne 'off'
        if ($RuleModes[$Rule] -and ($Current[$Rule] -or $Expected[$Rule])) {
            $GradedRules.Add($Rule)
            $null = $Modes.Add($RuleModes[$Rule])
        }
    }
    if ($Modes.Count -le 1) {
        $Current.mode = [string]@($Modes)[0]
    } else {
        $Variables = (Get-CIPPBaselineDefinition -Name 'DefenderASRPolicy').variables
        $Others = foreach ($Rule in $GradedRules) {
            if ($RuleModes[$Rule] -ne $Expected.mode) { '{0} ({1})' -f $Variables.($VariableNameMap[$Rule]).label, $RuleModes[$Rule] }
        }
        $Current.mode = "Not in $($Expected.mode) mode: $($Others -join '; ')"
    }
    $Assignment = Test-CIPPBaselineDefenderAssignment -Policy $Policy -Variables $V -TenantFilter $TenantFilter
    if ($Assignment.NoDataReason) { return @{ Current = $null; NoDataReason = $Assignment.NoDataReason; ConfigError = $Assignment.ConfigError } }
    $IsAssigned = $Assignment.IsAssigned
    if ($null -ne $IsAssigned) {
        $Expected['isAssigned'] = $true
        $Current['isAssigned'] = $IsAssigned
    }

    $CurrentObject = [PSCustomObject]$Current
    if ($IsAssigned -eq $false -and $Policy) {
        $SettingsDiff = Compare-CIPPIntuneObject -ReferenceObject ([PSCustomObject]$Expected) -DifferenceObject $CurrentObject -ExcludeProperties 'isAssigned'
        $CurrentObject | Add-Member -NotePropertyName 'assignmentOnly' -NotePropertyValue (-not $SettingsDiff)
    }
    # Carried for the executor.
    $CurrentObject | Add-Member -NotePropertyName 'policyId' -NotePropertyValue "$($Policy.id)"
    if ($Assignment.Groups) { $CurrentObject | Add-Member -NotePropertyName 'assignmentGroups' -NotePropertyValue $Assignment.Groups }
    $CurrentObject | Add-Member -NotePropertyName 'ruleExclusions' -NotePropertyValue $RuleExclusions
    $CurrentObject | Add-Member -NotePropertyName 'onlyExclusions' -NotePropertyValue $OnlyExclusions

    @{
        Expected = [PSCustomObject]$Expected
        Current  = $CurrentObject
    }
}
