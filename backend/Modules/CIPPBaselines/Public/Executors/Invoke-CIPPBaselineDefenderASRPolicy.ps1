function Invoke-CIPPBaselineDefenderASRPolicy {
    <#
    .SYNOPSIS
        DefenderASRPolicy executor: creates or updates the 'ASR Default rules' settings catalog policy.
    .DESCRIPTION
        A missing policy is created through the Set-CIPPDefenderASRPolicy helper, which owns the
        rules group and the assignment. An existing one is rewritten in place with the same
        body plus the exclusions it already had, so its id and assignments survive.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    $Pick = { param($Value, $Default) [string]($Value.value ?? $Value ?? $Default) }
    $ASRSettings = @{
        Mode                    = (& $Pick $Remediate.mode 'block')
        BlockObfuscatedScripts  = [bool]$Remediate.blockObfuscatedScripts
        BlockAdobeChild         = [bool]$Remediate.blockAdobeChild
        BlockWin32Macro         = [bool]$Remediate.blockWin32Macro
        BlockCredentialStealing = [bool]$Remediate.blockCredentialStealing
        BlockPSExec             = [bool]$Remediate.blockPSExec
        WMIPersistence          = [bool]$Remediate.wmiPersistence
        BlockSystemTools        = [bool]$Remediate.blockSystemTools
        BlockOfficeExes         = [bool]$Remediate.blockOfficeExes
        BlockOfficeApps         = [bool]$Remediate.blockOfficeApps
        BlockSafeMode           = [bool]$Remediate.blockSafeMode
        BlockYoungExe           = [bool]$Remediate.blockYoungExe
        blockJSVB               = [bool]$Remediate.blockJSVB
        BlockWebshellForServers = [bool]$Remediate.blockWebshellForServers
        blockOfficeComChild     = [bool]$Remediate.blockOfficeComChild
        blockOfficeChild        = [bool]$Remediate.blockOfficeChild
        BlockUntrustedUSB       = [bool]$Remediate.blockUntrustedUSB
        EnableRansomwareVac     = [bool]$Remediate.enableRansomwareVac
        BlockExesMail           = [bool]$Remediate.blockExesMail
        BlockUnsignedDrivers    = [bool]$Remediate.blockUnsignedDrivers
        AssignTo                = (& $Pick $Remediate.assignTo 'none')
    }

    if ($ASRSettings.AssignTo -ne 'none' -and ($ASRSettings.AssignTo -eq 'customGroup' -or "$($Remediate.excludeGroup)".Trim()) -and -not $Current.assignmentGroups) {
        throw 'The Intune policies could not be read on this run, so the groups were not checked. Nothing was changed.'
    }

    if ([string]::IsNullOrWhiteSpace("$($Current.policyId)")) {
        $Result = Set-CIPPDefenderASRPolicy -TenantFilter $TenantFilter -ASR $ASRSettings -Groups $Current.assignmentGroups -APIName 'Baselines'
        Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "$Result" -Sev 'Info'
    } else {
        if ($ASRSettings.Values -notcontains $true) { throw 'No attack surface rule is switched on, so there is nothing to write to the policy. Switch at least one on.' }
        $Body = Set-CIPPDefenderASRPolicy -ASR $ASRSettings -TemplateOnly
        # The helper sends no exclusions, so write back the ones set on the policy.
        foreach ($Rule in $Body.settings.settingInstance.groupSettingCollectionValue.children) {
            $Exclusions = $Current.ruleExclusions.($Rule.settingDefinitionId)
            if ($Exclusions) { $Rule.choiceSettingValue.children = @($Exclusions) }
        }
        if ($Current.onlyExclusions) {
            $Body.settings = @($Body.settings; @{ '@odata.type' = '#microsoft.graph.deviceManagementConfigurationSetting'; settingInstance = $Current.onlyExclusions })
        }
        Edit-CIPPBaselineDefenderPolicy -TenantFilter $TenantFilter -Current $Current -Body $Body -AssignTo $ASRSettings.AssignTo
    }
}
