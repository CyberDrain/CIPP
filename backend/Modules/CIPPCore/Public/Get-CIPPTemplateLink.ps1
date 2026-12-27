function Get-CIPPTemplateLink {
    <#
    .SYNOPSIS
        Lists the templates a stored template links by GUID.
    .DESCRIPTION
        A Conditional Access template links the Global Secure Access security profile template its
        session control applies, a security profile template links its filtering policy
        templates, and an audience links the audiences its rules use ('audience:<guid>' values). Exports and repo pushes use this so linked templates travel with the template.
        Returns one object per link: Partition, Ref (the linked template's GUID) and Label.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [string]$PartitionKey,
        # The template's parsed JSON
        $Template
    )

    switch ($PartitionKey) {
        'CATemplate' {
            $Link = $Template.sessionControls.globalSecureAccessFilteringProfile.profileId
            if ($Link.value) { [pscustomobject]@{ Partition = 'GSASecurityProfileTemplate'; Ref = "$($Link.value)"; Label = "$($Link.label)" } }
        }
        'GSASecurityProfileTemplate' {
            foreach ($Link in @($Template.policies)) {
                if ($Link.policy.value) { [pscustomobject]@{ Partition = 'GSAFilteringPolicyTemplate'; Ref = "$($Link.policy.value)"; Label = "$($Link.policy.label)" } }
            }
        }
        'AudienceTemplate' {
            $Seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            $Stack = [System.Collections.Generic.Stack[object]]::new()
            foreach ($Rule in @($Template.rules.users, $Template.rules.devices, $Template.rules.groups, $Template.ownerRules)) { if ($null -ne $Rule) { $Stack.Push($Rule) } }
            while ($Stack.Count -gt 0) {
                $Node = $Stack.Pop()
                foreach ($Child in @($Node.conditions)) { if ($null -ne $Child) { $Stack.Push($Child) } }
                foreach ($Value in @($Node.value)) {
                    $Text = "$($Value.value ?? $Value)"
                    if ($Text.StartsWith('audience:', [StringComparison]::OrdinalIgnoreCase) -and $Seen.Add($Text.Substring(9))) {
                        [pscustomobject]@{ Partition = 'AudienceTemplate'; Ref = $Text.Substring(9); Label = "$($Value.label ?? $Text.Substring(9))" }
                    }
                }
            }
        }
    }
}
