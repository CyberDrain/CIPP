# Pester tests for Invoke-CippTestCIS_5_3_2 (guest access reviews), Invoke-CippTestCIS_5_3_3
# (privileged role access reviews) and their shared helper Get-CippAccessReviewGap.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTestData { [CmdletBinding()] param($TenantFilter, $Type) }
    function Get-CIPPDbItem { [CmdletBinding()] param($TenantFilter, $Type, [switch]$CountsOnly) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Helpers/ConvertTo-CippMarkdownCell.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Helpers/Get-CippAccessReviewGap.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_5_3_2.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_5_3_3.ps1')
    $script:Tenant = 'contoso.onmicrosoft.com'

    $script:RoleIds = @(
        '62e90394-69f5-4237-9190-012177145e10', 'e8611ab8-c189-46e8-94e1-60213ab1f814', '29232cdf-9323-42fd-ade2-1d097af3e4de'
        'f28a1f50-f6e7-4571-818b-6a12f2af6b6c', '69091246-20e8-4a56-aa4d-066075b2a7a8', '194ae4cb-b126-40b2-bd5b-6091b380977d'
    )

    # A definition that meets every CIS setting; -Override replaces settings, -Scope the scope.
    function New-Review {
        param([string]$Name = 'Review', $Scope, [string]$DefaultDecision = 'Deny', [hashtable]$Override = @{}, [string]$PatternType = 'absoluteMonthly', [int]$Interval = 1, [string]$RangeType = 'noEnd', [string]$StartDate = '2020-01-01', [object[]]$Reviewers = @([PSCustomObject]@{ query = './owners' }))
        $Settings = @{
            mailNotificationsEnabled        = $true
            reminderNotificationsEnabled    = $true
            justificationRequiredOnApproval = $true
            instanceDurationInDays          = 14
            autoApplyDecisionsEnabled       = $true
            defaultDecisionEnabled          = $DefaultDecision -ne 'None'
            defaultDecision                 = $DefaultDecision
            recurrence                      = [PSCustomObject]@{
                pattern = [PSCustomObject]@{ type = $PatternType; interval = $Interval }
                range   = [PSCustomObject]@{ type = $RangeType; startDate = $StartDate }
            }
        }
        foreach ($Key in $Override.Keys) { $Settings[$Key] = $Override[$Key] }
        [PSCustomObject]@{ id = [guid]::NewGuid().ToString(); displayName = $Name; status = 'InProgress'; scope = $Scope; reviewers = $Reviewers; settings = [PSCustomObject]$Settings }
    }
    $script:GuestScope = [PSCustomObject]@{ query = "./members/microsoft.graph.user/?`$count=true&`$filter=(userType eq 'Guest')" }
    function New-RoleScope {
        param([string]$RoleId, [string[]]$Principals = @('/v1.0/users', '/v1.0/groups'))
        [PSCustomObject]@{
            principalScopes = @($Principals.ForEach({ [PSCustomObject]@{ query = $_ } }))
            resourceScopes  = @([PSCustomObject]@{ query = "/roleManagement/directory/roleDefinitions/$RoleId" })
        }
    }
}

Describe 'Get-CippAccessReviewGap' {
    It 'returns nothing for a definition that meets every setting' {
        @(Get-CippAccessReviewGap -Definition (New-Review) -DefaultDecision 'Deny').Count | Should -Be 0
    }

    It 'reports <Expected>' -ForEach @(
        @{ Expected = '*not monthly*'; Review = { New-Review -Interval 3 } }
        @{ Expected = '*not monthly*'; Review = { New-Review -PatternType 'absoluteYearly' } }
        @{ Expected = '*not monthly*'; Review = { New-Review -Interval 0 } }
        @{ Expected = '*not monthly*'; Review = { New-Review -PatternType 'weekly' -Interval 5 } }
        @{ Expected = "*'None', not 'Deny'*"; Review = { New-Review -Override @{ defaultDecisionEnabled = $false } } }
        @{ Expected = '*not started*'; Review = { New-Review -StartDate '2999-01-01' } }
        @{ Expected = '*end date*'; Review = { New-Review -RangeType 'endDate' } }
        @{ Expected = '*no reviewers*'; Review = { New-Review -Reviewers @() } }
        @{ Expected = '*mail notifications*'; Review = { New-Review -Override @{ mailNotificationsEnabled = $false } } }
        @{ Expected = '*reminders*'; Review = { New-Review -Override @{ reminderNotificationsEnabled = $false } } }
        @{ Expected = '*reason*'; Review = { New-Review -Override @{ justificationRequiredOnApproval = $false } } }
        @{ Expected = '*14 days*'; Review = { New-Review -Override @{ instanceDurationInDays = 15 } } }
        @{ Expected = '*auto-applied*'; Review = { New-Review -Override @{ autoApplyDecisionsEnabled = $false } } }
        @{ Expected = "*'Recommendation', not 'Deny'*"; Review = { New-Review -DefaultDecision 'Recommendation' } }
    ) {
        $Gaps = @(Get-CippAccessReviewGap -Definition (& $Review) -DefaultDecision 'Deny')
        $Gaps.Count | Should -Be 1
        $Gaps[0] | Should -BeLike $Expected
    }

    It 'accepts a weekly review' {
        @(Get-CippAccessReviewGap -Definition (New-Review -PatternType 'weekly') -DefaultDecision 'Deny').Count | Should -Be 0
    }

    It 'treats a disabled default decision as no change' {
        @(Get-CippAccessReviewGap -Definition (New-Review -Override @{ defaultDecisionEnabled = $false }) -DefaultDecision 'None').Count | Should -Be 0
    }
}

Describe 'Invoke-CippTestCIS_5_3_2' {
    BeforeEach {
        Mock Add-CippTestResult { }
        Mock Get-CIPPTestData { $script:Definitions }
        Mock Get-CIPPDbItem { $script:CountRow }
        $script:CountRow = [PSCustomObject]@{ DataCount = 0 }
    }

    It 'passes when one guest review meets every setting' {
        $script:Definitions = @(
            New-Review -Name 'Quarterly guests' -Scope $script:GuestScope -Interval 3
            New-Review -Name 'Monthly guests' -Scope $script:GuestScope
        )
        Invoke-CippTestCIS_5_3_2 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' -and $ResultMarkdown -like '1 of 2*' -and $ResultMarkdown -like '*Quarterly guests*not monthly*' }
    }

    It 'finds a guest filter that is URL-encoded (<Query>) in a principal scope' -ForEach @(
        @{ Query = "/users?`$filter=(userType+eq+'Guest')" }
        @{ Query = '/users?$filter=(userType%20eq%20%27Guest%27)' }
    ) {
        $script:Definitions = @(New-Review -Scope ([PSCustomObject]@{ principalScopes = @([PSCustomObject]@{ query = $Query }); resourceScopes = @([PSCustomObject]@{ query = '/groups/1' }) }))
        Invoke-CippTestCIS_5_3_2 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
    }

    It 'fails when the only guest review misses a setting' {
        $script:Definitions = @(New-Review -Scope $script:GuestScope -DefaultDecision 'None')
        Invoke-CippTestCIS_5_3_2 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like "*'None', not 'Deny'*" }
    }

    It 'fails when no review is scoped to guests' {
        $script:Definitions = @(New-Review -Scope ([PSCustomObject]@{ query = '/groups/1/transitiveMembers' }))
        Invoke-CippTestCIS_5_3_2 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like 'No access review scoped to guest users*' }
    }

    It 'fails when the cache was collected and holds no review' {
        $script:Definitions = $null
        Invoke-CippTestCIS_5_3_2 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like 'No access review scoped to guest users*' }
    }

    It 'is skipped when the cache was never collected' {
        $script:Definitions = $null
        $script:CountRow = $null
        Invoke-CippTestCIS_5_3_2 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' }
    }
}

Describe 'Invoke-CippTestCIS_5_3_3' {
    BeforeEach {
        Mock Add-CippTestResult { }
        Mock Get-CIPPTestData { $script:Definitions }
        Mock Get-CIPPDbItem { $script:CountRow }
        $script:CountRow = [PSCustomObject]@{ DataCount = 0 }
    }

    It 'passes when all six roles have a compliant review' {
        $script:Definitions = @($script:RoleIds.ForEach({ New-Review -Scope (New-RoleScope -RoleId $_) -DefaultDecision 'None' }))
        Invoke-CippTestCIS_5_3_3 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
    }

    It 'fails and names the role when one role has no review' {
        $script:Definitions = @($script:RoleIds[0..4].ForEach({ New-Review -Scope (New-RoleScope -RoleId $_) -DefaultDecision 'None' }))
        Invoke-CippTestCIS_5_3_3 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '1 of 6*' -and $ResultMarkdown -like '*Security Administrator | No access review*' }
    }

    It 'fails when a review removes access on no response' {
        $script:Definitions = @($script:RoleIds.ForEach({ New-Review -Scope (New-RoleScope -RoleId $_) -DefaultDecision 'Deny' }))
        Invoke-CippTestCIS_5_3_3 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '6 of 6*' -and $ResultMarkdown -like "*'Deny', not 'None'*" }
    }

    It 'fails when a review covers users but not groups' {
        $script:Definitions = @($script:RoleIds.ForEach({ New-Review -Scope (New-RoleScope -RoleId $_ -Principals '/v1.0/users') -DefaultDecision 'None' }))
        Invoke-CippTestCIS_5_3_3 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*does not cover all users and groups*' }
    }

    It 'fails when the user scope is filtered to guests' {
        $script:Definitions = @($script:RoleIds.ForEach({ New-Review -Scope (New-RoleScope -RoleId $_ -Principals "/v1.0/users?`$filter=(userType eq 'Guest')", '/v1.0/groups') -DefaultDecision 'None' }))
        Invoke-CippTestCIS_5_3_3 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '6 of 6*does not cover all users and groups*' }
    }

    It 'accepts principal paths without a version prefix' {
        $script:Definitions = @($script:RoleIds.ForEach({ New-Review -Scope (New-RoleScope -RoleId $_ -Principals '/users', '/groups/') -DefaultDecision 'None' }))
        Invoke-CippTestCIS_5_3_3 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
    }

    It 'takes the compliant review when a role has two' {
        $script:Definitions = @(
            $script:RoleIds.ForEach({ New-Review -Name 'Loose' -Scope (New-RoleScope -RoleId $_) -DefaultDecision 'None' -Interval 6 })
            $script:RoleIds.ForEach({ New-Review -Name 'Strict' -Scope (New-RoleScope -RoleId $_) -DefaultDecision 'None' })
        )
        Invoke-CippTestCIS_5_3_3 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' -and $ResultMarkdown -notlike '*Loose*' }
    }

    It 'fails when the cache was collected and holds no review' {
        $script:Definitions = $null
        Invoke-CippTestCIS_5_3_3 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '6 of 6*' }
    }

    It 'is skipped when the cache was never collected' {
        $script:Definitions = $null
        $script:CountRow = $null
        Invoke-CippTestCIS_5_3_3 -Tenant $script:Tenant
        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' }
    }
}
