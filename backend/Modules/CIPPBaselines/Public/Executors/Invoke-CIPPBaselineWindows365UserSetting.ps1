function Invoke-CIPPBaselineWindows365UserSetting {
    <#
    .SYNOPSIS
        Windows365UserSetting executor: creates or updates the named Windows 365 user setting and assigns it.
    .DESCRIPTION
        Reads the user settings live, so a setting created earlier in the same run is updated rather than
        duplicated. An update sends the name with the other fields, which Windows 365 requires.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    $Base = 'https://graph.microsoft.com/beta/deviceManagement/virtualEndpoint/userSettings'
    $DisplayName = "$($Remediate.displayName.value ?? $Remediate.displayName)"
    $Frequency = "$($Remediate.restorePointFrequency.value ?? $Remediate.restorePointFrequency)"
    # Without a configured frequency an update keeps the current one
    if (-not $Frequency) { $Frequency = "$($Current.restorePointFrequency)" }
    $RestorePoint = @{ userRestoreEnabled = $Remediate.userRestoreEnabled -eq $true }
    if ($Frequency) { $RestorePoint.frequencyType = $Frequency }
    $Body = ConvertTo-Json -Depth 5 -Compress -InputObject @{
        displayName         = $DisplayName
        localAdminEnabled   = $Remediate.localAdminEnabled -eq $true
        resetEnabled        = $Remediate.resetEnabled -eq $true
        restorePointSetting = $RestorePoint
    }

    $Id = $null
    foreach ($Setting in @(New-GraphGetRequest -uri $Base -tenantid $TenantFilter)) { if ("$($Setting.displayName)" -eq $DisplayName) { $Id = $Setting.id; break } }
    if ($Id) {
        $null = New-GraphPOSTRequest -uri "$Base/$Id" -tenantid $TenantFilter -type PATCH -body $Body
    } else {
        $Id = (New-GraphPOSTRequest -uri $Base -tenantid $TenantFilter -type POST -body $Body).id
        if (-not $Id) { throw "Windows 365 did not return the new user setting '$DisplayName'." }
    }

    # Assigning replaces every existing assignment, so it always sends the full list
    if ($null -ne $Current.groupIds) {
        $Assignments = @(foreach ($GroupId in @($Current.groupIds)) {
                @{ target = @{ '@odata.type' = 'microsoft.graph.cloudPcManagementGroupAssignmentTarget'; groupId = "$GroupId" } }
            })
        $null = New-GraphPOSTRequest -uri "$Base/$Id/assign" -tenantid $TenantFilter -type POST -body (ConvertTo-Json -Depth 6 -Compress -InputObject @{ assignments = $Assignments })
    }
}
