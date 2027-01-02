# The Groups and Users caches are collected once a day, so a hook that resolves the group or user names a
# baseline is configured with against them alone misses anything created since. Those hooks go through
# Resolve-CIPPBaselineDirectoryReference, which looks misses up live. A baseline file that reads either
# cache directly must be listed here with the reason it does not resolve configured names.

BeforeDiscovery {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Allowed = @{
        'Get-CIPPBaselineAdminRoleLimitState.ps1'              = 'needs cached group members'
        'Get-CIPPBaselineAntiPhishPolicyState.ps1'             = 'sweeps every user'
        'Get-CIPPBaselineAudienceTemplateState.ps1'            = 'reads its recorded group''s members by id; the audience name goes through the resolver'
        'Get-CIPPBaselineDisableInactiveUsersState.ps1'        = 'sweeps every user'
        'Get-CIPPBaselineDisableResourceMailboxState.ps1'      = 'sweeps every user'
        'Get-CIPPBaselineDisableSharedMailboxState.ps1'        = 'sweeps every user'
        'Get-CIPPBaselineEnforcePrivateGroupsState.ps1'        = 'sweeps every group'
        'Get-CIPPBaselineGroupTemplateState.ps1'               = 'declares requiredCaches, so the engine refreshes the Groups cache first'
        'Get-CIPPBaselineIntegratedAppDeployState.ps1'         = 'needs cached group members'
        'Get-CIPPBaselineOneDriveLicensedQuotaState.ps1'       = 'sweeps every user'
        'Get-CIPPBaselinePerUserMFAState.ps1'                  = 'sweeps every user'
        'Get-CIPPBaselinePriorityAccountGroupState.ps1'        = 'needs cached group members'
        'Get-CIPPBaselineTeamsDisableResourceAccountsState.ps1' = 'sweeps every user'
        'Get-CIPPBaselineUsageLocationState.ps1'               = 'sweeps every user; its groups go through the resolver'
        'Get-CIPPBaselineUserPreferredLanguageState.ps1'       = 'sweeps every user'
        'Get-CIPPBaselineCATemplateState.ps1'                  = 'names ids for display and looks leftover ids up live itself'
        'Resolve-CIPPBaselineDirectoryReference.ps1'           = 'the resolver'
    }
    $script:Cases = foreach ($File in Get-ChildItem (Join-Path $RepoRoot 'Modules/CIPPBaselines/Public') -Recurse -Filter '*.ps1') {
        $Text = Get-Content -Raw $File.FullName
        if ($Text -match "-Type\s+['""]?(Groups|Users)['""]?(\s|\))" -or $Text -match "\`$CacheType = .*'Groups'") {
            @{ Name = $File.Name; Allowed = $Allowed.ContainsKey($File.Name) }
        }
    }
}

Describe 'Baseline hooks resolve configured groups and users through Resolve-CIPPBaselineDirectoryReference' {
    It '<Name> reads the Groups or Users cache only for a listed reason' -ForEach $script:Cases {
        $Allowed | Should -BeTrue -Because 'a hook resolving configured group or user names must use Resolve-CIPPBaselineDirectoryReference, or be listed with its reason'
    }
}
