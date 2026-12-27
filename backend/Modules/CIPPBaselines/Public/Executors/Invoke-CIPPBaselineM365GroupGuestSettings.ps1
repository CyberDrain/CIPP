function Invoke-CIPPBaselineM365GroupGuestSettings {
    <#
    .SYNOPSIS
        M365GroupGuestSettings executor: writes the guest and sensitivity label values on the
        Group.Unified directory setting.
    .DESCRIPTION
        Writes through Set-CIPPBaselineGroupUnifiedSetting, which keeps every other value, so
        group creation and naming settings owned by other standards are untouched. When this
        run turns EnableMIPLabels on, the tenant's labels are then synced to Entra ID through
        the Security & Compliance endpoint (Execute-AzureAdLabelSync), so they can be chosen
        for groups and sites straight away.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    $AsFlag = { param($Value) if ($Value -eq $true -or "$Value" -eq 'True') { 'true' } else { 'false' } }
    $Desired = @{
        AllowGuestsToBeGroupOwner = & $AsFlag $Remediate.allowGuestsToBeGroupOwner
        AllowGuestsToAccessGroups = & $AsFlag $Remediate.allowGuestsToAccessGroups
    }
    $AllowToAddGuests = "$($Remediate.allowToAddGuests.value ?? $Remediate.allowToAddGuests)"
    if ($AllowToAddGuests) { $Desired['AllowToAddGuests'] = $AllowToAddGuests.ToLower() }
    $EnableMIPLabels = "$($Remediate.enableMIPLabels.value ?? $Remediate.enableMIPLabels)"
    if ($EnableMIPLabels) { $Desired['EnableMIPLabels'] = $EnableMIPLabels.ToLower() }

    Set-CIPPBaselineGroupUnifiedSetting -TenantFilter $TenantFilter -Values $Desired
    Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Applied M365 group guest settings: guests as owners $($Desired.AllowGuestsToBeGroupOwner), guest access to groups $($Desired.AllowGuestsToAccessGroups)$(if ($Desired.AllowToAddGuests) { ", owners adding guests $($Desired.AllowToAddGuests)" })$(if ($Desired.EnableMIPLabels) { ", sensitivity labels for groups and sites $($Desired.EnableMIPLabels)" })." -Sev 'Info'

    if ($Desired.EnableMIPLabels -eq 'true' -and "$($Current.enableMIPLabels)" -ne 'true') {
        try {
            $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Execute-AzureAdLabelSync' -Compliance -ErrorAction Stop
        } catch {
            throw "Sensitivity labels for groups and sites were turned on, but syncing the labels to Entra ID failed: $($_.Exception.Message)"
        }
    }
}
