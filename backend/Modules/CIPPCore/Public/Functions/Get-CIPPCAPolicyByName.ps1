function Get-CIPPCAPolicyByName {
    <#
    .SYNOPSIS
        Returns the one Conditional Access policy with a display name, or nothing when there is none
    .DESCRIPTION
        Microsoft-managed policies (named "Microsoft-managed: ..." and created from a Microsoft template) cannot be
        renamed or deleted, so they are left out. Throws an ArgumentException when more than one policy remains.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param($Policies, [string]$DisplayName)

    $Matched = @(foreach ($Policy in $Policies) {
            if ($Policy.displayName -eq $DisplayName -and -not ($Policy.templateId -and $Policy.displayName -like 'Microsoft-managed:*')) { $Policy }
        })
    if ($Matched.Count -gt 1) {
        throw [System.ArgumentException]::new("$($Matched.Count) Conditional Access policies are named '$DisplayName'. Rename or delete the duplicates.")
    }
    if ($Matched.Count) { $Matched[0] }
}
