BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Test-IsGuid { param($String) [guid]::TryParse($String, [ref][guid]::Empty) }
    function Write-LogMessage { param($Headers, $API, $message, $Sev) }
    function New-CIPPGroup { param($GroupObject, $TenantFilter, $APIName) }
    function Get-CIPPAudienceTemplate { param($Id, $TenantFilter) }
    function New-CIPPAudienceGroup { param($TenantFilter, $Audience, $Replace) }
    function Get-CIPPTable { param($tablename) }
    function Get-CIPPAzDataTableEntity { param($Filter) }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Convert-CIPPCAGroupNameToId.ps1')
}

Describe 'Convert-CIPPCAGroupNameToId' {
    BeforeEach {
        Mock Get-CIPPAudienceTemplate { @{ a1 = [PSCustomObject]@{ GUID = 'a1'; name = 'Break glass' } } }
        Mock New-CIPPAudienceGroup { @{ GroupId = 'audience-group'; Created = $true } }
        Mock New-CIPPGroup { [PSCustomObject]@{ Success = $true; GroupId = 'plain-group' } }
        Mock Get-CIPPTable { @{} }
        Mock Get-CIPPAzDataTableEntity { @([PSCustomObject]@{ JSON = '{"displayName":"Licensed Users","groupType":"dynamic","membershipRules":"(user.assignedPlans -any (assignedPlan.capabilityStatus -eq \"Enabled\"))"}' }) }
    }

    It 'loads the group templates itself when none are passed, and creates the group from the matching one' {
        $Ids = Convert-CIPPCAGroupNameToId -TenantFilter 'contoso.com' -GroupNames 'Licensed Users', 'Other' -Groups @() -CreateGroups $true
        @($Ids) | Should -Be @('plain-group', 'plain-group')
        Should -Invoke New-CIPPGroup -Times 1 -Exactly -ParameterFilter { $GroupObject.groupType -eq 'dynamic' -and $GroupObject.membershipRules }
        Should -Invoke New-CIPPGroup -Times 1 -Exactly -ParameterFilter { $GroupObject.displayName -eq 'Other' -and $GroupObject.securityEnabled }
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly
    }

    It 'creates a missing group named like an audience as that audience''s group, and others as before' {
        $Ids = Convert-CIPPCAGroupNameToId -TenantFilter 'contoso.com' -GroupNames 'Existing', 'Break glass', 'Other' -Groups @([PSCustomObject]@{ id = 'existing-id'; displayName = 'Existing' }) -CreateGroups $true
        @($Ids) | Should -Be @('existing-id', 'audience-group', 'plain-group')
        Should -Invoke New-CIPPAudienceGroup -Times 1 -Exactly -ParameterFilter { $Audience.GUID -eq 'a1' -and $TenantFilter -eq 'contoso.com' }
        Should -Invoke New-CIPPGroup -Times 1 -Exactly -ParameterFilter { $GroupObject.displayName -eq 'Other' }
        Should -Invoke Get-CIPPAudienceTemplate -Times 1 -Exactly
    }

    It 'reads no audiences when every group exists or creating is off' {
        { Convert-CIPPCAGroupNameToId -TenantFilter 'contoso.com' -GroupNames 'Break glass' -Groups @() -CreateGroups $false } | Should -Throw '*not found*'
        Should -Invoke Get-CIPPAudienceTemplate -Times 0 -Exactly
    }
}
