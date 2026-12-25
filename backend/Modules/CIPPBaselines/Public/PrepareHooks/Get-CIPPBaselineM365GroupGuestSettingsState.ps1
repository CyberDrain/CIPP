function Get-CIPPBaselineM365GroupGuestSettingsState {
    <#
    .SYNOPSIS
        Prepare hook for M365GroupGuestSettings: the guest values on the Group.Unified
        directory setting.
    .DESCRIPTION
        Grades AllowGuestsToBeGroupOwner, AllowGuestsToAccessGroups and, when configured,
        AllowToAddGuests and EnableMIPLabels on the Group.Unified
        setting (template 62375ab9-6b52-47ed-826b-58e47e0e304b). Directory setting values
        are STRINGS on the wire, so both sides grade as lower-case strings. A tenant with
        no Group.Unified object grades every value against empty - not configured is drift,
        and remediation instantiates the object. Turning EnableMIPLabels on needs Entra P1 and
        a sensitivity label plan, so only that choice adds the licence requirement.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $Settings = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'Settings')
    if ($Settings.Count -eq 0 -and -not (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'Settings')) {
        return @{ Current = $null }
    }

    $V = $Item.Variables
    $AsFlag = { param($Value) if ($Value -eq $true -or "$Value" -eq 'True') { 'true' } else { 'false' } }

    $Existing = @($Settings.Where({ "$($_.displayName)" -eq 'Group.Unified' })) | Select-Object -First 1
    $ValueOf = { param($Name) "$((@($Existing.values) | Where-Object { $_.name -eq $Name }).value)".ToLower() }

    $Current = [PSCustomObject]@{
        allowGuestsToBeGroupOwner = $(if ($Existing) { & $ValueOf 'AllowGuestsToBeGroupOwner' } else { '' })
        allowGuestsToAccessGroups = $(if ($Existing) { & $ValueOf 'AllowGuestsToAccessGroups' } else { '' })
    }
    $Expected = [PSCustomObject]@{
        allowGuestsToBeGroupOwner = & $AsFlag $V.AllowGuestsToBeGroupOwner
        allowGuestsToAccessGroups = & $AsFlag $V.AllowGuestsToAccessGroups
    }
    # Optional: blank leaves owners adding guests ungraded.
    $AllowToAddGuests = "$($V.AllowToAddGuests.value ?? $V.AllowToAddGuests)"
    if ($AllowToAddGuests) {
        $Expected.PSObject.Properties.Add([psnoteproperty]::new('allowToAddGuests', $AllowToAddGuests.ToLower()))
        $Current.PSObject.Properties.Add([psnoteproperty]::new('allowToAddGuests', $(if ($Existing) { & $ValueOf 'AllowToAddGuests' } else { '' })))
    }
    $EnableMIPLabels = "$($V.EnableMIPLabels.value ?? $V.EnableMIPLabels)"
    if ($EnableMIPLabels) {
        $Expected.PSObject.Properties.Add([psnoteproperty]::new('enableMIPLabels', $EnableMIPLabels.ToLower()))
        $Current.PSObject.Properties.Add([psnoteproperty]::new('enableMIPLabels', $(if ($Existing) { & $ValueOf 'EnableMIPLabels' } else { '' })))
    }
    $Current.PSObject.Properties.Add([psnoteproperty]::new('settingId', "$($Existing.id)"))

    @{
        Expected             = $Expected
        Current              = $Current
        RequiredCapabilities = $(if ($EnableMIPLabels -eq 'true') { @(@('AAD_PREMIUM', 'AAD_PREMIUM_P2'), @('RMS_S_PREMIUM', 'RMS_S_PREMIUM2', 'MIP_S_CLP1', 'MIP_S_CLP2')) })
    }
}
