function Get-CIPPURLName {
    <#
    .SYNOPSIS
        Gets the Graph collection path of an Intune policy that drift can delete
    .DESCRIPTION
        Looks the policy's URLName up in the fixed list of Intune policy types that Get-CIPPDrift collects.
        The returned path always comes from that list, never from the policy, and any other value returns $null.
    .PARAMETER Template
        The policy object carrying the URLName that Get-CIPPDrift added to it
    .FUNCTIONALITY
        Internal
    .EXAMPLE
        Get-CIPPURLName -Template $Policy
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, ValueFromPipeline = $true)]
        [PSCustomObject]$Template
    )

    $DeletablePaths = @(
        'deviceAppManagement/managedAppPolicies'
        'deviceManagement/deviceCompliancePolicies'
        'deviceManagement/groupPolicyConfigurations'
        'deviceManagement/deviceConfigurations'
        'deviceManagement/configurationPolicies'
        'deviceManagement/windowsDriverUpdateProfiles'
        'deviceManagement/windowsFeatureUpdateProfiles'
        'deviceManagement/windowsQualityUpdatePolicies'
        'deviceManagement/windowsQualityUpdateProfiles'
        'deviceManagement/hardwareConfigurations'
    )

    $Requested = $Template.urlName
    if ($Requested -isnot [string]) { return $null }
    foreach ($Path in $DeletablePaths) {
        if ($Path -eq $Requested) { return $Path }
    }
    return $null
}
