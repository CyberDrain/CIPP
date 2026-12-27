BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    function Get-CIPPAudienceTemplate { param($Id, $TenantFilter) }
    function Get-CIPPAudienceTarget { param($TenantFilter, $AudienceId) }
    function Invoke-CIPPAudienceEvaluation { param($TenantFilter, $Rule, $Audiences, $AudienceId, $ObjectType, $AlwaysInclude, [switch]$ValidateOnly) }
    function Resolve-CIPPBaselineDirectoryReference { param($TenantFilter, $Kind, $Reference, $Fields) }
    function Test-CIPPBaselineCacheCollected { param($TenantFilter, $Type) $true }
    function New-CIPPDbRequest { param($TenantFilter, $Type, $Id, $Fields, [switch]$AsDictionary) }
    function New-GraphPOSTRequest { param($uri, $tenantid, $type, $body) }
    function New-GraphGetRequest { param($uri, $tenantid) }
    function New-GraphBulkRequest { param($tenantid, $Requests, $Version) }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams) }
    function New-ExoBulkRequest { param($tenantid, $cmdletArray) }
    function Test-CIPPStandardLicense { param($StandardName, $TenantFilter, $Preset, [switch]$SkipLog, [switch]$ListCapabilities) $true }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Remove-AzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Get-CIPPTenantPartitionKey { param($TenantFilter) [PSCustomObject]@{ Primary = 'customer-1'; All = @('customer-1') } }
    function Write-LogMessage { param($API, $tenant, $message, $Sev) }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GraphHelper/Resolve-CippExoBulkResult.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GraphHelper/Get-CippExoErrorText.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineAudienceTemplateState.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaselineAudienceTemplate.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Baselines/New-CIPPAudienceGroup.ps1')

    $script:AudienceId = '11111111-1111-1111-1111-111111111111'
    function New-TestItem([hashtable]$Variables = @{}) {
        $V = [PSCustomObject]@{ audienceTemplate = [PSCustomObject]@{ label = 'Sales'; value = $script:AudienceId } }
        foreach ($Key in $Variables.Keys) { $V | Add-Member -NotePropertyName $Key -NotePropertyValue $Variables[$Key] }
        @{ Variables = $V }
    }
    function New-TestAudience([hashtable]$Extra = @{}) {
        $A = [PSCustomObject]@{ GUID = $script:AudienceId; name = 'Sales'; description = ''; rules = [PSCustomObject]@{ users = @{} }; groupType = 'security'; adoptExisting = $false; recreateIfMissing = $true; maxRemovalPercent = $null; allowEmptyGroup = $false; roleAssignable = $false; removeMembers = $true }
        foreach ($Key in $Extra.Keys) { $A | Add-Member -NotePropertyName $Key -NotePropertyValue $Extra[$Key] -Force }
        $A
    }
    function New-TestGroup($Id, $Name, [hashtable]$Extra = @{}) {
        $G = [PSCustomObject]@{ id = $Id; displayName = $Name; description = ''; groupTypes = @(); securityEnabled = $true; mailEnabled = $false; onPremisesSyncEnabled = $null; isAssignableToRole = $null }
        foreach ($Key in $Extra.Keys) { $G.$Key = $Extra[$Key] }
        $G
    }
    function Set-Evaluation([string[]]$Ids) {
        $script:Evaluation = [PSCustomObject]@{ Count = $Ids.Count; MemberIds = $Ids; MemberNames = [string[]]@(foreach ($Id in $Ids) { "$Id@contoso.com" }); MemberMails = [string[]]@(foreach ($Id in $Ids) { if ($Id -notlike '*nomail*') { "$Id@mail.contoso.com" } else { '' } }) }
    }
    function Present([string[]]$Ids) { $P = @{}; foreach ($Id in $Ids) { $P[$Id] = "$Id@contoso.com" }; $P }
    function Member($Id, $Type = 'user') { @{ id = $Id; userPrincipalName = "$Id@contoso.com"; displayName = "$Id-name"; '@odata.type' = "#microsoft.graph.$Type" } }
    # What the resolver returns: every group by id, and per reference the group with that id or those with that name.
    function Get-TestLookup($Reference) {
        $ById = @{}
        foreach ($G in $script:Groups) { $ById[$G.id] = $G }
        $Matches = @{}
        foreach ($Ref in $Reference) {
            $Matches[$Ref] = [System.Collections.Generic.List[object]]@($(if ($ById.ContainsKey($Ref)) { $ById[$Ref] } else { $script:Groups.Where({ $_.displayName -eq $Ref }) }))
        }
        @{ ById = $ById; Matches = $Matches; Failed = $script:LookupFailed }
    }
    function New-TestCurrent($GroupId, [string[]]$MemberIds, [hashtable]$Extra = @{}) {
        $C = [PSCustomObject]@{ audienceId = $script:AudienceId; groupId = $GroupId; groupName = 'Sales'; newDescription = 'All sales'; mailEnabled = $false; roleAssignable = $false; removeMembers = $true; record = $false; describe = $false; dynamic = $false; groupTypes = @(); memberIds = $MemberIds; addresses = @{}; noMail = 0; present = @{} }
        foreach ($Key in $Extra.Keys) { $C | Add-Member -NotePropertyName $Key -NotePropertyValue $Extra[$Key] -Force }
        $C
    }
}

Describe 'Get-CIPPBaselineAudienceTemplateState' {
    BeforeEach {
        $script:Groups = @()
        $script:Members = @()
        $script:Stored = $null
        $script:LookupFailed = @{}
        $script:Audience = New-TestAudience
        Set-Evaluation @('u1', 'u2')
        Mock Get-CIPPAudienceTemplate { @{ $script:AudienceId = $script:Audience } }
        Mock Get-CIPPAudienceTarget { $script:Stored }
        Mock Invoke-CIPPAudienceEvaluation { $script:Evaluation }
        Mock Resolve-CIPPBaselineDirectoryReference { Get-TestLookup $Reference }
        Mock New-CIPPDbRequest { @{ id = $Id; members = @($script:Members); owners = @($script:Owners) } }
        $script:Owners = @()
    }

    It 'adds always-included users to the users the rules match, and grades owners only when the audience names some' {
        $script:Audience = New-TestAudience @{ rules = [PSCustomObject]@{}; alwaysInclude = @('pinned@contoso.com') }
        Mock Invoke-CIPPAudienceEvaluation { $script:Evaluation }
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com'
        Should -Invoke Invoke-CIPPAudienceEvaluation -Times 1 -Exactly -ParameterFilter { $ObjectType -eq 'users' -and $null -eq $Rule -and $AlwaysInclude -contains 'pinned@contoso.com' }
        $State.Current.memberIds | Should -Be @('u1', 'u2')
        $State.Current.PSObject.Properties['ownersJoining'] | Should -BeNullOrEmpty
        $State.StrictCompare | Should -Be @('joining', 'leaving')
    }

    It 'plans owners from the list and rules: adds the missing, removes the rest only when members are removed and one is wanted' {
        $script:Groups = @(New-TestGroup 'g1' 'Sales')
        $script:Stored = [PSCustomObject]@{ GroupId = 'g1' }
        $script:Owners = @(@{ id = 'o1'; userPrincipalName = 'o1@contoso.com' }, @{ id = 'old'; userPrincipalName = 'old@contoso.com' })
        $script:Audience = New-TestAudience @{ ownerList = @('boss'); ownerRules = $null }
        Mock Invoke-CIPPAudienceEvaluation {
            if ($AlwaysInclude -contains 'boss') { [PSCustomObject]@{ MemberIds = [string[]]$script:OwnerIds; MemberNames = [string[]]@(foreach ($Id in $script:OwnerIds) { "$Id@contoso.com" }) } } else { $script:Evaluation }
        }
        $script:OwnerIds = @('o1', 'o2')
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com'
        $State.Current.ownersJoining | Should -Be @('o2@contoso.com')
        $State.Current.ownersLeaving | Should -Be @('old@contoso.com')
        $State.Expected.ownersJoining.Count | Should -Be 0
        $State.StrictCompare | Should -Contain 'ownersLeaving'
        @($State.Current.ownerIds | Sort-Object) | Should -Be @('o1', 'o2')
        $State.Current.presentOwners['old'] | Should -Be 'old@contoso.com'

        $script:OwnerIds = @()
        (Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').Current.ownersLeaving | Should -BeNullOrEmpty
        $script:OwnerIds = @('o1')
        $script:Audience.removeMembers = $false
        (Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').Current.ownersLeaving | Should -BeNullOrEmpty
    }

    It 'keeps to Graph''s 100 owners: the first matched, fewer when owners kept outside the audience take slots' {
        $script:Groups = @(New-TestGroup 'g1' 'Sales')
        $script:Stored = [PSCustomObject]@{ GroupId = 'g1' }
        $script:Owners = @(@{ id = 'o1'; userPrincipalName = 'o1@contoso.com' }, @{ id = 'old'; userPrincipalName = 'old@contoso.com' })
        $script:Audience = New-TestAudience @{ ownerList = @('boss'); ownerRules = $null }
        $script:OwnerIds = [string[]]@(foreach ($i in 1..150) { "w$i" }) + 'o1'
        Mock Invoke-CIPPAudienceEvaluation {
            if ($AlwaysInclude -contains 'boss') { [PSCustomObject]@{ MemberIds = $script:OwnerIds; MemberNames = [string[]]@(foreach ($Id in $script:OwnerIds) { "$Id@contoso.com" }) } } else { $script:Evaluation }
        }
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com'
        @($State.Current.ownerIds).Count | Should -Be 100
        $State.Current.ownersJoining[-1] | Should -Be 'w100@contoso.com'
        @($State.Current.ownersLeaving | Sort-Object) | Should -Be @('o1@contoso.com', 'old@contoso.com')

        $script:Audience.removeMembers = $false
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com'
        @($State.Current.ownersJoining).Count | Should -Be 98
        $State.Current.ownersJoining[-1] | Should -Be 'w98@contoso.com'
        $State.Current.ownerIds | Should -Contain 'o1'
        $State.Current.ownersLeaving | Should -BeNullOrEmpty
    }

    It 'carries a recorded group that was deleted so its row can be replaced' {
        $script:Stored = [PSCustomObject]@{ GroupId = 'gone' }
        (Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').Current.staleGroupId | Should -Be 'gone'
    }

    It 'plans a new group with everyone joining when there is no recorded or same-name group' {
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com'
        $State.Current.groupExists | Should -BeFalse
        $State.Current.record | Should -BeTrue
        @($State.Current.joining) | Should -Be @('u1@contoso.com', 'u2@contoso.com')
    }

    It 'follows the recorded group by id after it was renamed in the tenant, planning only member changes' {
        $script:Stored = [PSCustomObject]@{ GroupId = 'g1' }
        $script:Groups = @(New-TestGroup 'g1' 'Old name')
        $script:Members = @((Member 'u1'), (Member 'u3'), (Member 'd1' 'device'))
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com'
        $State.Current.managed | Should -BeTrue
        $State.Current.record | Should -BeFalse
        $State.Current.PSObject.Properties['displayName'] | Should -BeNullOrEmpty
        $State.Current.PSObject.Properties['rename'] | Should -BeNullOrEmpty
        @($State.Current.joining) | Should -Be @('u2@contoso.com')
        @($State.Current.leaving) | Should -Be @('u3@contoso.com')
    }

    It 'grades the description only when the audience sets one' {
        $script:Stored = [PSCustomObject]@{ GroupId = 'g1' }
        $script:Groups = @(New-TestGroup 'g1' 'Sales' @{ description = 'old' })
        (Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').Expected.PSObject.Properties['description'] | Should -BeNullOrEmpty
        $script:Audience = New-TestAudience @{ description = 'All sales' }
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com'
        $State.Expected.description | Should -Be 'All sales'
        $State.Current.description | Should -Be 'old'
        $State.Current.describe | Should -BeTrue
    }

    It 'asks the resolver for the recorded id and the name together, and grades joining and leaving strictly' {
        $script:Stored = [PSCustomObject]@{ GroupId = 'g9' }
        $script:Groups = @(New-TestGroup 'g9' 'Sales')
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com'
        $State.Current.groupId | Should -Be 'g9'
        $State.StrictCompare | Should -Be @('joining', 'leaving')
        Should -Invoke Resolve-CIPPBaselineDirectoryReference -Times 1 -Exactly -ParameterFilter { "$Reference" -eq 'Sales g9' }
    }

    It 'leaves users without a mail address out of a mail-enabled group, and counts them' {
        $script:Audience = New-TestAudience @{ groupType = 'mailEnabledSecurity' }
        Set-Evaluation @('u1', 'nomail1', 'u2')
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com'
        $State.Current.memberIds | Should -Be @('u1', 'u2')
        $State.Current.noMail | Should -Be 1
        $State.Current.addresses['u2'] | Should -Be 'u2@mail.contoso.com'
        @($State.Current.joining) | Should -Be @('u1@contoso.com', 'u2@contoso.com')
    }

    It 'keeps managing its recorded group when another group has the audience''s name' {
        $script:Stored = [PSCustomObject]@{ GroupId = 'g1' }
        $script:Groups = @((New-TestGroup 'g1' 'Old name'), (New-TestGroup 'g2' 'Sales'))
        (Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').Current.groupId | Should -Be 'g1'
        $script:Groups = @((New-TestGroup 'g1' 'Sales'), (New-TestGroup 'g2' 'Sales'))
        (Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').Current.groupId | Should -Be 'g1'
    }

    It 'adopts the one same-name group when adoption is on (<Case>)' -ForEach @(
        @{ Case = 'audience on'; Audience = @{ adoptExisting = $true }; Variables = @{} }
        @{ Case = 'baseline yes'; Audience = @{}; Variables = @{ adoptExisting = 'yes' } }
    ) {
        $script:Audience = New-TestAudience $Audience
        $script:Groups = @(New-TestGroup 'g7' 'Sales' @{ groupTypes = @('DynamicMembership') })
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem $Variables) -TenantFilter 'contoso.com'
        $State.Current.groupId | Should -Be 'g7'
        $State.Current.managed | Should -BeFalse
        $State.Current.record | Should -BeTrue
        $State.Current.dynamic | Should -BeTrue
    }

    It 'refuses to grade <Case>' -ForEach @(
        @{ Case = 'a same-name group while adoption is off'; Audience = @{}; Variables = @{}; Groups = @(@{ id = 'g7'; displayName = 'Sales' }); Reason = '*adopting existing groups*' }
        @{ Case = 'a same-name group when the baseline says no'; Audience = @{ adoptExisting = $true }; Variables = @{ adoptExisting = 'no' }; Groups = @(@{ id = 'g7'; displayName = 'Sales' }); Reason = '*adopting existing groups*' }
        @{ Case = 'two same-name groups'; Audience = @{ adoptExisting = $true }; Variables = @{}; Groups = @(@{ id = 'g7'; displayName = 'Sales' }, @{ id = 'g8'; displayName = 'Sales' }); Reason = '*2 groups are named*' }
        @{ Case = 'a mail-enabled group for a security audience'; Audience = @{ adoptExisting = $true }; Variables = @{}; Groups = @(@{ id = 'g7'; displayName = 'Sales'; mailEnabled = $true }); Reason = '*is not a security group*' }
        @{ Case = 'a Microsoft 365 group'; Audience = @{ adoptExisting = $true }; Variables = @{}; Groups = @(@{ id = 'g7'; displayName = 'Sales'; groupTypes = @('Unified') }); Reason = '*Microsoft 365 group*' }
        @{ Case = 'a synced group'; Audience = @{ adoptExisting = $true }; Variables = @{}; Groups = @(@{ id = 'g7'; displayName = 'Sales'; onPremisesSyncEnabled = $true }); Reason = '*synced from on-premises*' }
        @{ Case = 'a role-assignable group for an ordinary audience'; Audience = @{ adoptExisting = $true }; Variables = @{}; Groups = @(@{ id = 'g7'; displayName = 'Sales'; isAssignableToRole = $true }); Reason = '*is role-assignable*' }
        @{ Case = 'an ordinary group for a role-assignable audience'; Audience = @{ adoptExisting = $true; roleAssignable = $true }; Variables = @{}; Groups = @(@{ id = 'g7'; displayName = 'Sales' }); Reason = '*is not role-assignable*' }
    ) {
        $script:Audience = New-TestAudience $Audience
        $script:Groups = @(foreach ($G in $Groups) { $Extra = @{} + $G; $Extra.Remove('id'); $Extra.Remove('displayName'); New-TestGroup $G.id $G.displayName $Extra })
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem $Variables) -TenantFilter 'contoso.com'
        $State.Current | Should -BeNullOrEmpty
        $State.NoDataReason | Should -BeLike $Reason
        $State.ConfigError | Should -BeTrue
    }

    It 'plans to re-create a deleted recorded group only when re-creating is on' {
        $script:Stored = [PSCustomObject]@{ GroupId = 'gone' }
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com'
        $State.Current.groupExists | Should -BeFalse
        $State.Current.record | Should -BeTrue
        (Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem @{ recreateIfMissing = 'no' }) -TenantFilter 'contoso.com').NoDataReason | Should -BeLike '*no longer exists*re-creating*'
    }

    It 're-creates a deleted group only when no group has its name, and adopts the one that does only when adoption is on' {
        $script:Stored = [PSCustomObject]@{ GroupId = 'gone' }
        $script:Groups = @(New-TestGroup 'g5' 'Sales')
        (Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').NoDataReason | Should -BeLike '*already exists*adopting*'
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem @{ adoptExisting = 'yes' }) -TenantFilter 'contoso.com'
        $State.Current.groupId | Should -Be 'g5'
        $State.Current.record | Should -BeTrue
        $script:Groups = @((New-TestGroup 'g5' 'Sales'), (New-TestGroup 'g6' 'Sales'))
        (Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem @{ adoptExisting = 'yes' }) -TenantFilter 'contoso.com').NoDataReason | Should -BeLike '*2 groups are named*never creates another*'
    }

    It 'refuses a managed group that became dynamic' {
        $script:Stored = [PSCustomObject]@{ GroupId = 'g1' }
        $script:Groups = @(New-TestGroup 'g1' 'Sales' @{ groupTypes = @('DynamicMembership') })
        (Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').NoDataReason | Should -BeLike '*has become dynamic*'
    }

    It 'reports a failed group lookup as a retryable failure, not a settings problem' {
        $script:LookupFailed = @{ Sales = 'Graph timed out' }
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com'
        $State.NoDataReason | Should -BeLike '*could not look up*Graph timed out*'
        $State.ConfigError | Should -BeNullOrEmpty
    }

    It 'lists the first 100 joiners and counts the rest' {
        Set-Evaluation @(1..150 | ForEach-Object { "u$_" })
        $Joining = @((Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').Current.joining)
        $Joining.Count | Should -Be 101
        $Joining[-1] | Should -Be '...and 50 more'
    }

    It 'refuses to empty a group or remove too many of its members at once' {
        $script:Audience = New-TestAudience @{ maxRemovalPercent = 20 }
        $script:Stored = [PSCustomObject]@{ GroupId = 'g1' }
        $script:Groups = @(New-TestGroup 'g1' 'Sales')
        $script:Members = @(1..30 | ForEach-Object { Member "u$_" })
        Set-Evaluation @()
        (Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').NoDataReason | Should -BeLike '*do not allow emptying*'
        Set-Evaluation @(1..23 | ForEach-Object { "u$_" })
        (Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').NoDataReason | Should -BeLike '*would remove 7 of the 30*limit of 20%*'
        Set-Evaluation @(1..24 | ForEach-Object { "u$_" })
        @((Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').Current.leaving).Count | Should -Be 6
    }

    It 'applies no removal limit unless the audience sets one, then applies it' {
        $script:Stored = [PSCustomObject]@{ GroupId = 'g1' }
        $script:Groups = @(New-TestGroup 'g1' 'Sales')
        $script:Members = @(1..30 | ForEach-Object { Member "u$_" })
        Set-Evaluation @(1..20 | ForEach-Object { "u$_" })
        @((Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').Current.leaving).Count | Should -Be 10
        $script:Audience = New-TestAudience @{ maxRemovalPercent = 20 }
        (Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').NoDataReason | Should -BeLike '*remove 10 of the 30*limit of 20%*'
        $script:Audience = New-TestAudience @{ maxRemovalPercent = 50 }
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com'
        @($State.Current.leaving).Count | Should -Be 10
        $State.Current.present.Count | Should -Be 30
        # The audience's share is the whole limit: 0% refuses any removal, and a small group gets no minimum.
        $script:Audience = New-TestAudience @{ maxRemovalPercent = 0 }
        Set-Evaluation @(1..29 | ForEach-Object { "u$_" })
        (Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').NoDataReason | Should -BeLike '*remove 1 of the 30*'
        $script:Audience = New-TestAudience @{ maxRemovalPercent = 20 }
        $script:Members = @(1..10 | ForEach-Object { Member "u$_" })
        Set-Evaluation @(1..8 | ForEach-Object { "u$_" })
        @((Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').Current.leaving).Count | Should -Be 2
        Set-Evaluation @(1..7 | ForEach-Object { "u$_" })
        (Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').NoDataReason | Should -BeLike '*remove 3 of the 10*'
        $script:Members = @(1..30 | ForEach-Object { Member "u$_" })
        $script:Audience = New-TestAudience @{ maxRemovalPercent = 100 }
        Set-Evaluation @('u1')
        @((Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').Current.leaving).Count | Should -Be 29
        Set-Evaluation @()
        (Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').NoDataReason | Should -BeLike '*do not allow emptying*'
        $script:Audience = New-TestAudience @{ maxRemovalPercent = 100; allowEmptyGroup = $true }
        @((Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').Current.leaving).Count | Should -Be 30
    }

    It 'evaluates the audience''s object type and reads only that type of member, by name' {
        $script:Audience = New-TestAudience @{ rules = [PSCustomObject]@{ devices = @{} } }
        $script:Stored = [PSCustomObject]@{ GroupId = 'g1' }
        $script:Groups = @(New-TestGroup 'g1' 'Sales')
        $script:Members = @((Member 'd1' 'device'), (Member 'u1'), (Member 'd2' 'device'))
        Set-Evaluation @('d1', 'd3')
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com'
        @($State.Current.leaving) | Should -Be @('d2-name')
        @($State.Current.joining) | Should -Be @('d3@contoso.com')
        @($State.Current.present.Keys | Sort-Object) | Should -Be @('d1', 'd2')
        Should -Invoke Invoke-CIPPAudienceEvaluation -Times 1 -Exactly
        Should -Invoke Invoke-CIPPAudienceEvaluation -ParameterFilter { $ObjectType -eq 'devices' }
    }

    It 'never adds the audience''s own group, or a group that holds it, to itself' {
        $script:Audience = New-TestAudience @{ rules = [PSCustomObject]@{ groups = @{} } }
        $script:Stored = [PSCustomObject]@{ GroupId = 'g1' }
        $script:Groups = @(New-TestGroup 'g1' 'Sales')
        # g5 holds g1 directly and g6 holds g5, so adding either to g1 would loop.
        Mock New-CIPPDbRequest {
            if ($Id) { @{ id = $Id; members = @() } }
            else { @{ id = 'g5'; members = @(@{ id = 'g1' }) }; @{ id = 'g6'; members = @(@{ id = 'g5' }) }; @{ id = 'g9'; members = @() } }
        }
        Set-Evaluation @('g1', 'g5', 'g6', 'g9')
        @((Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').Current.memberIds) | Should -Be @('g9')
    }

    It 'unions the members of every rules section and manages members of those types only' {
        $script:Audience = New-TestAudience @{ rules = [PSCustomObject]@{ users = @{}; devices = @{} } }
        $script:Stored = [PSCustomObject]@{ GroupId = 'g1' }
        $script:Groups = @(New-TestGroup 'g1' 'Sales')
        $script:Members = @((Member 'u9'), (Member 'd9' 'device'), (Member 'g9' 'group'))
        Mock Invoke-CIPPAudienceEvaluation {
            if ($ObjectType -eq 'devices') { [PSCustomObject]@{ MemberIds = [string[]]@('d1'); MemberNames = [string[]]@('LAPTOP'); MemberMails = [string[]]@('') } }
            else { [PSCustomObject]@{ MemberIds = [string[]]@('u1'); MemberNames = [string[]]@('u1@contoso.com'); MemberMails = [string[]]@('u1@mail.contoso.com') } }
        }
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com'
        @($State.Current.memberIds) | Should -Be @('u1', 'd1')
        @($State.Current.leaving | Sort-Object) | Should -Be @('d9-name', 'u9@contoso.com')
        @($State.Current.joining) | Should -Be @('u1@contoso.com', 'LAPTOP')
    }

    It 'lets an audience saved without the setting empty its group' {
        $script:Audience = New-TestAudience @{ allowEmptyGroup = $null; maxRemovalPercent = 100 }
        $script:Stored = [PSCustomObject]@{ GroupId = 'g1' }
        $script:Groups = @(New-TestGroup 'g1' 'Sales')
        $script:Members = @(Member 'u1')
        Set-Evaluation @()
        @((Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').Current.leaving) | Should -Be @('u1@contoso.com')
    }

    It 'manages a role-assignable group for a role-assignable audience' {
        $script:Audience = New-TestAudience @{ roleAssignable = $true }
        $script:Stored = [PSCustomObject]@{ GroupId = 'g1' }
        $script:Groups = @(New-TestGroup 'g1' 'Sales' @{ isAssignableToRole = $true })
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com'
        $State.NoDataReason | Should -BeNullOrEmpty
        $State.Current.roleAssignable | Should -BeTrue
    }

    It 'only adds members when removing is off, so the removal limits never stop it' {
        $script:Audience = New-TestAudience @{ removeMembers = $false }
        $script:Stored = [PSCustomObject]@{ GroupId = 'g1' }
        $script:Groups = @(New-TestGroup 'g1' 'Sales')
        $script:Members = @(1..30 | ForEach-Object { Member "u$_" })
        Set-Evaluation @('u1', 'u31')
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com'
        $State.NoDataReason | Should -BeNullOrEmpty
        @($State.Current.leaving).Count | Should -Be 0
        @($State.Current.joining) | Should -Be @('u31@contoso.com')
        $State.Current.removeMembers | Should -BeFalse
        Set-Evaluation @()
        (Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').NoDataReason | Should -BeNullOrEmpty
    }

    It 'reports an audience it cannot evaluate, and a missing selection or audience, without re-collecting' {
        Mock Invoke-CIPPAudienceEvaluation { throw [System.ArgumentException]::new("'riskLevel' needs Entra ID P2") }
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com'
        $State.NoDataReason | Should -BeLike '*could not be evaluated*Entra ID P2*'
        $State.ConfigError | Should -BeTrue
        Mock Invoke-CIPPAudienceEvaluation { throw 'table storage unavailable' }
        (Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').ConfigError | Should -BeFalse
        Mock Invoke-CIPPAudienceEvaluation { $script:Evaluation }
        (Get-CIPPBaselineAudienceTemplateState -Item @{ Variables = [PSCustomObject]@{} } -TenantFilter 'contoso.com').ConfigError | Should -BeTrue
        Mock Get-CIPPAudienceTemplate { @{} }
        (Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com').NoDataReason | Should -BeLike '*no longer exists*'
    }

    It 'hands the licences the rules need to the engine, so a tenant without one shows as unlicensed' {
        $script:Audience = New-TestAudience @{ ownerRules = [PSCustomObject]@{ match = 'all'; conditions = @() } }
        Mock Invoke-CIPPAudienceEvaluation { if ($ValidateOnly) { if ($Rule -eq $script:Audience.ownerRules) { 'Exchange' } else { 'EntraP2' } } else { throw [System.ArgumentException]::new("'riskLevel' needs Entra ID P2") } }
        Mock Test-CIPPStandardLicense { @{ EntraP2 = @('AAD_PREMIUM_P2'); Exchange = @('EXCHANGE_S_STANDARD', 'EXCHANGE_S_ENTERPRISE') }[$Preset] } -ParameterFilter { $ListCapabilities }
        $State = Get-CIPPBaselineAudienceTemplateState -Item (New-TestItem) -TenantFilter 'contoso.com'
        # One any-of group per licence, all required, as the engine reads a hook's RequiredCapabilities.
        @($State.RequiredCapabilities).Where({ $_ -isnot [array] }) | Should -BeNullOrEmpty
        @(foreach ($Group in $State.RequiredCapabilities) { $Group -join ',' }) | Sort-Object | Should -Be @('AAD_PREMIUM_P2', 'EXCHANGE_S_STANDARD,EXCHANGE_S_ENTERPRISE')
        $State.NoDataReason | Should -BeLike '*Entra ID P2*'
    }
}

Describe 'Invoke-CIPPBaselineAudienceTemplate' {
    BeforeEach {
        $script:Sent = $null
        $script:Order = [System.Collections.Generic.List[string]]::new()
        Mock New-GraphPOSTRequest { $script:Order.Add("$type $uri"); [PSCustomObject]@{ id = 'new-group' } }
        Mock New-GraphGetRequest { throw 'baselines do not read Graph live' }
        Mock New-GraphBulkRequest { $script:Sent = $Requests; foreach ($R in $Requests) { [PSCustomObject]@{ id = $R.id; status = 204 } } }
        Mock Add-CIPPAzDataTableEntity { $script:Order.Add("record $($Entity.GroupId)") }
        Mock Write-LogMessage { }
    }

    It 'creates the group, records it, and adds every member' {
        $null = Invoke-CIPPBaselineAudienceTemplate -Remediate @{} -TenantFilter 'contoso.com' -Current (New-TestCurrent $null @('u1', 'u2') @{ record = $true })
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { ($body | ConvertFrom-Json).displayName -eq 'Sales' -and ($body | ConvertFrom-Json).description -eq 'All sales' -and ($body | ConvertFrom-Json).mailNickname -eq 'Sales' }
        Should -Invoke Add-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.PartitionKey -eq 'customer-1' -and $Entity.RowKey -eq $script:AudienceId -and $Entity.GroupId -eq 'new-group' -and $Entity.Kind -eq 'security' }
        @($script:Sent.url) | Should -Be @('/groups/new-group/members/$ref', '/groups/new-group/members/$ref')
    }

    It 'records an adopted group before converting it from dynamic' {
        $null = Invoke-CIPPBaselineAudienceTemplate -Remediate @{} -TenantFilter 'contoso.com' -Current (New-TestCurrent 'g7' @('u1') @{ record = $true; dynamic = $true; present = (Present 'u1') })
        @($script:Order) | Should -Be @('record g7', 'PATCH https://graph.microsoft.com/v1.0/groups/g7')
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $body -like '*"groupTypes":`[`]*' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $message -like '*adopted and made assigned*' }
    }

    It 'updates the description when the audience changed, and never the name' {
        $null = Invoke-CIPPBaselineAudienceTemplate -Remediate @{} -TenantFilter 'contoso.com' -Current (New-TestCurrent 'g1' @('u1') @{ describe = $true; present = (Present 'u1') })
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'PATCH' -and ($body | ConvertFrom-Json).description -eq 'All sales' -and $body -notlike '*displayName*' -and $body -notlike '*groupTypes*' }
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'changes only the difference from the cached members, counting already-done changes as done, without reading Graph' {
        Mock New-GraphBulkRequest {
            $script:Sent = $Requests
            foreach ($R in $Requests) { [PSCustomObject]@{ id = $R.id; status = if ($R.method -eq 'POST') { 400 } else { 404 }; body = @{ error = @{ message = 'One or more added object references already exist' } } } }
        }
        $Result = Invoke-CIPPBaselineAudienceTemplate -Remediate @{} -TenantFilter 'contoso.com' -Current (New-TestCurrent 'g1' @('u1', 'u2') @{ present = (Present 'u1', 'u3') })
        @($script:Sent | ForEach-Object { "$($_.method) $($_.url)" }) | Should -Be @('POST /groups/g1/members/$ref', 'DELETE /groups/g1/members/u3/$ref')
        $Result | Should -BeNullOrEmpty
        Should -Invoke New-GraphGetRequest -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' }
    }

    It 'creates a role-assignable group, and removes nobody when removing is off' {
        $null = Invoke-CIPPBaselineAudienceTemplate -Remediate @{} -TenantFilter 'contoso.com' -Current (New-TestCurrent $null @('u1') @{ record = $true; roleAssignable = $true })
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'POST' -and ($body | ConvertFrom-Json).isAssignableToRole -eq $true }
        Mock New-GraphBulkRequest { $script:Sent = $Requests; foreach ($R in $Requests) { [PSCustomObject]@{ id = $R.id; status = 204 } } }
        $null = Invoke-CIPPBaselineAudienceTemplate -Remediate @{} -TenantFilter 'contoso.com' -Current (New-TestCurrent 'g1' @('u1', 'u2') @{ removeMembers = $false; present = (Present 'u1', 'u3') })
        @($script:Sent | ForEach-Object { "$($_.method) $($_.url)" }) | Should -Be @('POST /groups/g1/members/$ref')
    }

    It 'reports nothing changed when the members already match' {
        (Invoke-CIPPBaselineAudienceTemplate -Remediate @{} -TenantFilter 'contoso.com' -Current (New-TestCurrent 'g1' @('u1') @{ present = (Present 'u1') })).Changed | Should -BeFalse
        Should -Invoke New-GraphBulkRequest -Times 0 -Exactly
    }

    It 'logs a partial failure and throws only when every change failed' {
        Mock New-GraphBulkRequest { foreach ($R in $Requests) { [PSCustomObject]@{ id = $R.id; status = if ($R.id -eq '0') { 403 } else { 204 }; body = @{ error = @{ message = 'Forbidden' } } } } }
        $null = Invoke-CIPPBaselineAudienceTemplate -Remediate @{} -TenantFilter 'contoso.com' -Current (New-TestCurrent 'g1' @('u1', 'u2'))
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Warning' -and $message -like '*1 of 2*Forbidden*' }
        Mock New-GraphBulkRequest { foreach ($R in $Requests) { [PSCustomObject]@{ id = $R.id; status = 403; body = @{ error = @{ message = 'Forbidden' } } } } }
        { Invoke-CIPPBaselineAudienceTemplate -Remediate @{} -TenantFilter 'contoso.com' -Current (New-TestCurrent 'g1' @('u1', 'u2')) } | Should -Throw '*all 2 membership changes failed*'
    }

    It 'creates and fills a mail-enabled security group through Exchange, counting already-done changes as done' {
        Mock New-ExoRequest { [PSCustomObject]@{ ExternalDirectoryObjectId = 'mail-group' } }
        Mock New-ExoBulkRequest {
            foreach ($C in $cmdletArray) {
                if ($C.CmdletInput.Parameters.Member -eq 'u2@mail.contoso.com') { [PSCustomObject]@{ OperationGuid = $C.OperationGuid; error = 'The recipient "u2" is already a member of the group "Sales".' } }
            }
        }
        $null = Invoke-CIPPBaselineAudienceTemplate -Remediate @{} -TenantFilter 'contoso.com' -Current (New-TestCurrent $null @('u1', 'u2') @{ mailEnabled = $true; record = $true; addresses = @{ u1 = 'u1@mail.contoso.com'; u2 = 'u2@mail.contoso.com' } })
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'New-DistributionGroup' -and $cmdParams.Type -eq 'Security' -and $cmdParams.Description -eq 'All sales' -and $cmdParams.Name -eq 'Sales' -and $cmdParams.Alias -eq 'Sales' }
        Should -Invoke Add-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.GroupId -eq 'mail-group' -and $Entity.Kind -eq 'mailEnabledSecurity' }
        Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter { @($cmdletArray).Count -eq 2 -and $cmdletArray[0].CmdletInput.Parameters.Identity -eq 'mail-group' -and $cmdletArray[0].CmdletInput.Parameters.Member -like '*@mail.contoso.com' }
        Should -Invoke New-GraphBulkRequest -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' -and $message -like '*2 of 2*' }
    }

    It 'removes mail-enabled members by their cached UPN, and reads the id back when the create returns none' {
        Mock New-ExoRequest { }
        Mock New-ExoBulkRequest { }
        $null = Invoke-CIPPBaselineAudienceTemplate -Remediate @{} -TenantFilter 'contoso.com' -Current (New-TestCurrent 'mg1' @('u1') @{ mailEnabled = $true; present = (Present 'u1', 'u9') })
        Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter { $cmdletArray[0].CmdletInput.CmdletName -eq 'Remove-DistributionGroupMember' -and $cmdletArray[0].CmdletInput.Parameters.Member -eq 'u9@contoso.com' }
        Mock New-ExoRequest { if ($cmdlet -eq 'Get-DistributionGroup') { [PSCustomObject]@{ ExternalDirectoryObjectId = 'read-back' } } }
        $null = Invoke-CIPPBaselineAudienceTemplate -Remediate @{} -TenantFilter 'contoso.com' -Current (New-TestCurrent $null @('u1') @{ mailEnabled = $true; record = $true; addresses = @{ u1 = 'u1@mail.contoso.com' } })
        Should -Invoke Add-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.GroupId -eq 'read-back' }
    }

    It 'uses the group another run created instead of creating a second one' {
        Mock Get-CIPPAudienceTarget { [PSCustomObject]@{ RowKey = $script:AudienceId; GroupId = 'made-elsewhere' } }
        $null = Invoke-CIPPBaselineAudienceTemplate -Remediate @{} -TenantFilter 'contoso.com' -Current (New-TestCurrent $null @('u1') @{ record = $true })
        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
        @($script:Sent.url) | Should -Be @('/groups/made-elsewhere/members/$ref')
    }

    It 'adds and removes owners in the same batch as members' {
        $null = Invoke-CIPPBaselineAudienceTemplate -Remediate @{} -TenantFilter 'contoso.com' -Current (New-TestCurrent 'g1' @('u1') @{ present = (Present 'u1'); ownerIds = @('o1', 'o2'); ownerUpns = @{ o1 = 'o1@contoso.com'; o2 = 'o2@contoso.com' }; presentOwners = @{ o1 = 'o1@contoso.com'; old = 'old@contoso.com' } })
        @($script:Sent | ForEach-Object { "$($_.method) $($_.url)" }) | Should -Be @('POST /groups/g1/owners/$ref', 'DELETE /groups/g1/owners/old/$ref')
        $script:Sent[0].body.'@odata.id' | Should -BeLike '*/directoryObjects/o2'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $message -like '*1 owners to add, 1 to remove*' }
        $null = Invoke-CIPPBaselineAudienceTemplate -Remediate @{} -TenantFilter 'contoso.com' -Current (New-TestCurrent 'g1' @('u1') @{ removeMembers = $false; present = (Present 'u1'); ownerIds = @('o1'); ownerUpns = @{ o1 = 'o1@contoso.com' }; presentOwners = @{ old = 'old@contoso.com' } })
        @($script:Sent | ForEach-Object { "$($_.method) $($_.url)" }) | Should -Be @('POST /groups/g1/owners/$ref')
    }

    It 'changes a mail-enabled group''s owners through its ManagedBy list' {
        Mock New-ExoRequest { }
        Mock New-ExoBulkRequest { }
        $null = Invoke-CIPPBaselineAudienceTemplate -Remediate @{} -TenantFilter 'contoso.com' -Current (New-TestCurrent 'mg1' @('u1') @{ mailEnabled = $true; present = (Present 'u1'); ownerIds = @('o2'); ownerUpns = @{ o2 = 'o2@contoso.com' }; presentOwners = @{ old = 'old@contoso.com' } })
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'Set-DistributionGroup' -and $cmdParams.Identity -eq 'mg1' -and $cmdParams.ManagedBy.'@odata.type' -eq '#Exchange.GenericHashTable' -and $cmdParams.ManagedBy.Add -contains 'o2@contoso.com' -and $cmdParams.ManagedBy.Remove -contains 'old@contoso.com' }
        Mock New-ExoRequest { throw 'denied' }
        { Invoke-CIPPBaselineAudienceTemplate -Remediate @{} -TenantFilter 'contoso.com' -Current (New-TestCurrent 'mg1' @('u1') @{ mailEnabled = $true; present = (Present 'u1'); ownerIds = @('o2'); ownerUpns = @{ o2 = 'o2@contoso.com' }; presentOwners = @{} }) } | Should -Throw '*all 1 membership changes failed*'
    }

    It 'updates a mail-enabled security group''s description through Exchange, and never its name' {
        Mock New-ExoRequest { }
        $null = Invoke-CIPPBaselineAudienceTemplate -Remediate @{} -TenantFilter 'contoso.com' -Current (New-TestCurrent 'mg1' @('u1') @{ mailEnabled = $true; describe = $true; present = (Present 'u1') })
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'Set-DistributionGroup' -and $cmdParams.Identity -eq 'mg1' -and $cmdParams.Description -eq 'All sales' -and -not $cmdParams.ContainsKey('DisplayName') }
        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
    }
}

Describe 'New-CIPPAudienceGroup' {
    BeforeEach {
        $script:Row = $null
        $script:Adds = [System.Collections.Generic.List[object]]::new()
        Mock Get-CIPPAudienceTarget { $script:Row }
        Mock Add-CIPPAzDataTableEntity { $script:Adds.Add($Entity.Clone()) }
        Mock Remove-AzDataTableEntity { }
        Mock New-GraphPOSTRequest { [PSCustomObject]@{ id = 'new-group' } }
        Mock Write-LogMessage { }
        $script:Sales = @{ GUID = $script:AudienceId; name = 'Sales'; description = 'All sales'; groupType = 'security'; roleAssignable = $true }
    }

    It 'claims the row before creating the group, then records the group' {
        $Result = New-CIPPAudienceGroup -TenantFilter 'contoso.com' -Audience $script:Sales
        $Result.GroupId | Should -Be 'new-group'
        $Result.Created | Should -BeTrue
        @($script:Adds.GroupId) | Should -Be @('', 'new-group')
        Should -Invoke Add-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { -not $Force -and $Entity.RowKey -eq $script:AudienceId }
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { ($body | ConvertFrom-Json).isAssignableToRole -eq $true }
    }

    It 'returns a group another run recorded, and refuses while another run is still creating it' {
        $script:Row = [PSCustomObject]@{ RowKey = $script:AudienceId; GroupId = 'theirs'; Timestamp = [datetimeoffset]::UtcNow }
        (New-CIPPAudienceGroup -TenantFilter 'contoso.com' -Audience $script:Sales).GroupId | Should -Be 'theirs'
        $script:Row = [PSCustomObject]@{ RowKey = $script:AudienceId; GroupId = ''; Timestamp = [datetimeoffset]::UtcNow }
        { New-CIPPAudienceGroup -TenantFilter 'contoso.com' -Audience $script:Sales } | Should -Throw '*being created by another run*'
        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
    }

    It 'takes over an abandoned claim, and replaces the row of a deleted group' {
        $script:Row = [PSCustomObject]@{ RowKey = $script:AudienceId; GroupId = ''; Timestamp = [datetimeoffset]::UtcNow.AddMinutes(-30) }
        (New-CIPPAudienceGroup -TenantFilter 'contoso.com' -Audience $script:Sales).Created | Should -BeTrue
        $script:Row = [PSCustomObject]@{ RowKey = $script:AudienceId; GroupId = 'gone'; Timestamp = [datetimeoffset]::UtcNow }
        (New-CIPPAudienceGroup -TenantFilter 'contoso.com' -Audience $script:Sales -Replace 'gone').GroupId | Should -Be 'new-group'
        Should -Invoke Remove-AzDataTableEntity -Times 2 -Exactly
    }

    It 'uses the winner''s group when it loses the claim, and releases its claim when the create fails' {
        Mock Add-CIPPAzDataTableEntity { $script:Row = [PSCustomObject]@{ RowKey = $script:AudienceId; GroupId = 'winner' }; throw 'The specified entity already exists.' }
        (New-CIPPAudienceGroup -TenantFilter 'contoso.com' -Audience $script:Sales).GroupId | Should -Be 'winner'
        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
        Mock Add-CIPPAzDataTableEntity { }
        Mock New-GraphPOSTRequest { throw 'Graph said no' }
        $script:Row = $null
        { New-CIPPAudienceGroup -TenantFilter 'contoso.com' -Audience $script:Sales } | Should -Throw '*Graph said no*'
        Should -Invoke Remove-AzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Entity.RowKey -eq $script:AudienceId -and $Entity.GroupId -eq '' }
    }
}
