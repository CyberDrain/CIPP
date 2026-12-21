# Pester tests for the CIS Exchange admin center tests (section 6)

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTestData { [CmdletBinding()] param($TenantFilter, $Type) }
    function Get-CIPPDbItem { [CmdletBinding()] param($TenantFilter, $Type, [switch]$CountsOnly) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    foreach ($Id in '6_1_2', '6_1_3', '6_2_1', '6_3_1') {
        . (Join-Path $RepoRoot "Modules/CIPPTests/Public/Tests/CIS/Identity/Invoke-CippTestCIS_$Id.ps1")
    }
    $script:Tenant = 'contoso.onmicrosoft.com'
}

Describe 'Invoke-CippTestCIS_6_1_2' {
    BeforeAll {
        $script:AllDefault = @('Admin', 'Delegate', 'Owner')
        $script:OwnerActions = @('ApplyRecord', 'Create', 'HardDelete', 'MailboxLogin', 'Move', 'MailItemsAccessed', 'MoveToDeletedItems', 'Send', 'SoftDelete', 'Update', 'UpdateCalendarDelegation', 'UpdateFolderPermissions', 'UpdateInboxRules')
    }
    BeforeEach {
        Mock Add-CippTestResult { }
        Mock Get-CIPPTestData { $script:Mailboxes }
    }

    It 'passes a mailbox on the Microsoft default audit set, whatever its action lists hold' {
        $script:Mailboxes = @([PSCustomObject]@{ UPN = 'a@contoso.com'; RecipientTypeDetails = 'UserMailbox'; DefaultAuditSet = $script:AllDefault; AuditOwner = @('Update') })

        Invoke-CippTestCIS_6_1_2 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
    }

    It 'fails a customised sign-in type that lacks CIS actions and names what is missing' {
        $script:Mailboxes = @(
            [PSCustomObject]@{ UPN = 'ok@contoso.com'; RecipientTypeDetails = 'UserMailbox'; DefaultAuditSet = $script:AllDefault }
            [PSCustomObject]@{ UPN = 'bad@contoso.com'; RecipientTypeDetails = 'UserMailbox'; DefaultAuditSet = @('Admin', 'Delegate'); AuditOwner = $script:OwnerActions.Where({ $_ -ne 'MailboxLogin' }) }
        )

        Invoke-CippTestCIS_6_1_2 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '1 of 2*- bad@contoso.com: Owner missing MailboxLogin' }
    }

    It 'passes a customised sign-in type that holds every CIS action' {
        $script:Mailboxes = @([PSCustomObject]@{ UPN = 'a@contoso.com'; RecipientTypeDetails = 'UserMailbox'; DefaultAuditSet = @('Admin', 'Delegate'); AuditOwner = $script:OwnerActions + 'Extra' })

        Invoke-CippTestCIS_6_1_2 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
    }

    It 'ignores mailboxes that are not user mailboxes' {
        $script:Mailboxes = @([PSCustomObject]@{ UPN = 'shared@contoso.com'; RecipientTypeDetails = 'SharedMailbox'; DefaultAuditSet = @() })

        Invoke-CippTestCIS_6_1_2 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
    }

    It 'is skipped without a mailbox cache' {
        $script:Mailboxes = $null

        Invoke-CippTestCIS_6_1_2 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' }
    }
}

# The test once read AuditBypassEnabled from the mailbox cache, where that field is never collected,
# so it passed on every tenant. The flag lives on the bypass association, cached on its own.
Describe 'Invoke-CippTestCIS_6_1_3' {
    BeforeEach {
        Mock Add-CippTestResult { }
        Mock Get-CIPPDbItem { [PSCustomObject]@{ RowKey = 'ExoMailboxAuditBypass-Count'; DataCount = 0 } }
        Mock Get-CIPPTestData { $script:Bypassed } -ParameterFilter { $Type -eq 'ExoMailboxAuditBypass' }
    }

    It 'fails and names the accounts that have audit bypass enabled' {
        $script:Bypassed = @([PSCustomObject]@{ Name = 'svc-a'; Guid = 'aaaaaaaa-0000-0000-0000-000000000001' })

        Invoke-CippTestCIS_6_1_3 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*1 account*- svc-a*' }
    }

    It 'passes when the collected list is empty' {
        $script:Bypassed = @()

        Invoke-CippTestCIS_6_1_3 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
    }

    It 'passes when a cached empty read comes back as a null record' {
        $script:Bypassed = $null
        Mock Get-CIPPTestData { $null } -ParameterFilter { $Type -eq 'ExoMailboxAuditBypass' }

        Invoke-CippTestCIS_6_1_3 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
    }

    It 'is skipped when the list was never collected' {
        $script:Bypassed = @()
        Mock Get-CIPPDbItem { }

        Invoke-CippTestCIS_6_1_3 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' }
    }
}

Describe 'Invoke-CippTestCIS_6_2_1' {
    BeforeEach {
        $script:Rules = @()
        $script:Domains = @([PSCustomObject]@{ DomainName = 'contoso.com' })
        $script:Outbound = @([PSCustomObject]@{ Identity = 'Default'; IsDefault = $true; AutoForwardingMode = 'Off' })
        Mock Add-CippTestResult { }
        Mock Get-CIPPDbItem { [PSCustomObject]@{ RowKey = 'ExoTransportRules-Count'; DataCount = 0 } }
        Mock Get-CIPPTestData { $script:Outbound } -ParameterFilter { $Type -eq 'ExoHostedOutboundSpamFilterPolicy' }
        Mock Get-CIPPTestData { $script:Rules } -ParameterFilter { $Type -eq 'ExoTransportRules' }
        Mock Get-CIPPTestData { $script:Domains } -ParameterFilter { $Type -eq 'ExoAcceptedDomains' }
    }

    It 'is skipped when transport rules were never collected' {
        Mock Get-CIPPDbItem { }

        Invoke-CippTestCIS_6_2_1 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' -and $ResultMarkdown -like 'ExoTransportRules*' }
    }

    It 'still fails on a known problem when other evidence is missing' {
        $script:Outbound[0].AutoForwardingMode = 'On'
        $script:Rules = @([PSCustomObject]@{ Name = 'Leak'; State = 'Enabled'; RedirectMessageTo = @('out@evil.example') })
        $script:Domains = $null

        Invoke-CippTestCIS_6_2_1 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*AutoForwardingMode: On' }
    }

    It 'fails on a custom outbound policy that still allows forwarding' {
        $script:Outbound += [PSCustomObject]@{ Identity = 'Sales'; IsDefault = $false; AutoForwardingMode = 'Automatic' }

        Invoke-CippTestCIS_6_2_1 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like "*policy 'Sales' AutoForwardingMode: Automatic" }
    }

    It 'passes with forwarding off and a collected, empty transport rule list' {
        Invoke-CippTestCIS_6_2_1 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
    }

    It 'fails on an enabled rule that redirects to an external domain' {
        $script:Rules = @([PSCustomObject]@{ Name = 'Leak'; State = 'Enabled'; RedirectMessageTo = @('in@CONTOSO.com', 'out@evil.example') })

        Invoke-CippTestCIS_6_2_1 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like "*Transport rule 'Leak' redirects to out@evil.example" }
    }

    It 'passes on internal redirects and on disabled external ones' {
        $script:Rules = @(
            [PSCustomObject]@{ Name = 'Internal'; State = 'Enabled'; RedirectMessageTo = @('team@contoso.com') }
            [PSCustomObject]@{ Name = 'Off'; State = 'Disabled'; RedirectMessageTo = @('out@evil.example') }
        )

        Invoke-CippTestCIS_6_2_1 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
    }

    It 'is skipped when a redirect rule cannot be judged without accepted domains' {
        $script:Rules = @([PSCustomObject]@{ Name = 'Leak'; State = 'Enabled'; RedirectMessageTo = @('out@evil.example') })
        $script:Domains = $null

        Invoke-CippTestCIS_6_2_1 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' }
    }
}

Describe 'Invoke-CippTestCIS_6_3_1' {
    BeforeEach {
        Mock Add-CippTestResult { }
        Mock Get-CIPPTestData { $script:Policies }
    }

    It 'fails and names the add-in roles on the default policy' {
        $script:Policies = @(
            [PSCustomObject]@{ Name = 'Other'; IsDefault = $false; AssignedRoles = @('MyBaseOptions') }
            [PSCustomObject]@{ Name = 'Default Role Assignment Policy'; IsDefault = $true; AssignedRoles = @('MyBaseOptions', 'My Custom Apps', 'My Marketplace Apps') }
        )

        Invoke-CippTestCIS_6_3_1 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*still assigns: My Custom Apps, My Marketplace Apps.' }
    }

    It 'passes when only a non-default policy holds add-in roles' {
        $script:Policies = @(
            [PSCustomObject]@{ Name = 'Other'; IsDefault = $false; AssignedRoles = @('My Custom Apps') }
            [PSCustomObject]@{ Name = 'Default Role Assignment Policy'; IsDefault = $true; AssignedRoles = @('MyBaseOptions') }
        )

        Invoke-CippTestCIS_6_3_1 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' }
    }

    It 'is skipped without a cached default policy' {
        $script:Policies = $null

        Invoke-CippTestCIS_6_3_1 -Tenant $script:Tenant

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' }
    }
}
