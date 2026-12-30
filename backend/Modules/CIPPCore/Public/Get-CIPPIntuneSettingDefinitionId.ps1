function Get-CIPPIntuneSettingDefinitionId {
    <#
    .SYNOPSIS
        Lists the setting definition ids a settings catalog policy configures.
    .DESCRIPTION
        A setting can sit under a parent setting (a choice's children, a group collection), so this walks
        every setting instance tree of the policy and returns the ids as a case-insensitive set.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Generic.HashSet[string]])]
    param(
        # The policy's settings, as returned by configurationPolicies with $expand=settings
        $Settings
    )

    $Ids = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $Pending = [System.Collections.Generic.Stack[object]]::new()
    # a setting that cannot be read throws: left out, the policy would read as not configuring it
    foreach ($Setting in @($Settings)) {
        if (-not $Setting.settingInstance) { throw 'Intune returned a policy setting without its content' }
        $Pending.Push($Setting.settingInstance)
    }
    while ($Pending.Count -gt 0) {
        $Instance = $Pending.Pop()
        if (-not $Instance.settingDefinitionId) { throw 'Intune returned a policy setting without its definition id' }
        [void]$Ids.Add([string]$Instance.settingDefinitionId)
        foreach ($Child in @($Instance.choiceSettingValue.children) + @($Instance.groupSettingValue.children) + @($Instance.groupSettingCollectionValue.children) + @($Instance.choiceSettingCollectionValue.children)) {
            if ($Child) { $Pending.Push($Child) }
        }
    }
    , $Ids
}
