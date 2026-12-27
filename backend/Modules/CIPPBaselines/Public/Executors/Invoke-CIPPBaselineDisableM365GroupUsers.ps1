function Invoke-CIPPBaselineDisableM365GroupUsers {
    <#
    .SYNOPSIS
        DisableM365GroupUsers executor: turns off user-driven M365 group creation, with an
        optional exempt group.
    .DESCRIPTION
        The classic's three-step write: create the exempt group when requested and missing
        (through New-CIPPGroup), then write EnableGroupCreation false plus - when an exempt
        group is configured and resolved - GroupCreationAllowedGroupId through
        Set-CIPPBaselineGroupUnifiedSetting, which creates Group.Unified when missing.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    $AllowedGroupName = "$($Remediate.allowedGroupName)"
    $GroupId = "$($Current.resolvedGroupId)"

    if (-not [string]::IsNullOrWhiteSpace($AllowedGroupName) -and [string]::IsNullOrWhiteSpace($GroupId) -and ($Remediate.createGroup -eq $true -or "$($Remediate.createGroup)" -eq 'True')) {
        $Username = ($AllowedGroupName -replace '[^a-zA-Z0-9]', '')
        if ($Username.Length -gt 64) { $Username = $Username.Substring(0, 64) }
        $Result = New-CIPPGroup -GroupObject ([PSCustomObject]@{
                groupType = 'generic'; displayName = $AllowedGroupName; username = $Username; securityEnabled = $true
            }) -TenantFilter $TenantFilter -APIName 'Baselines'
        $GroupId = "$($Result.GroupId)"
    }
    if (-not [string]::IsNullOrWhiteSpace($AllowedGroupName) -and [string]::IsNullOrWhiteSpace($GroupId)) {
        throw "The allowed group '$AllowedGroupName' does not exist and group creation was not enabled - refusing to disable group creation without the exemption."
    }

    $Values = @{ EnableGroupCreation = 'false' }
    if (-not [string]::IsNullOrWhiteSpace($GroupId)) { $Values['GroupCreationAllowedGroupId'] = $GroupId }
    Set-CIPPBaselineGroupUnifiedSetting -TenantFilter $TenantFilter -Values $Values
    Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Disabled user M365 group creation$(if ($GroupId) { " (exempt group $AllowedGroupName)" })." -Sev 'Info'
}
