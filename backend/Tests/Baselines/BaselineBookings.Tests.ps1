# Bookings: the hook grades the tenant switch and, when the baseline says who may create booking
# pages, the OWA mailbox policies and mailbox assignments; the executor runs the writes it computed.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Resolve-CIPPBaselineDirectoryReference.ps1')

    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields) }
    function Get-CIPPBaselineCacheRows { param($TenantFilter, $Type, $CollectorType, $CollectorArgs, $Fields) }
    function New-GraphBulkRequest { param($tenantid, $Requests, $asapp, $Version) }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $useSystemMailbox) }
    function New-ExoBulkRequest { param($tenantid, $cmdletArray, $useSystemMailbox, $MaxConcurrency) }
    function Write-LogMessage { param($API, $tenant, $message, $Sev) }
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineBookingsState.ps1')
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaselineBookings.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'

    function New-Policy {
        param($Name, $Creation, [switch]$Default, $Storage = $false, $Conditional = 'ReadOnly')
        [PSCustomObject]@{
            Name = $Name; Identity = $Name; IsDefault = [bool]$Default; BookingsMailboxCreationEnabled = $Creation
            AdditionalStorageProvidersAvailable = $Storage; ConditionalAccessPolicy = $Conditional; ItemsToOtherAccountsEnabled = $null
            PersonalAccountsEnabled = $false; PersonalAccountCalendarsEnabled = $false; FeedbackEnabled = $false; NpsSurveysEnabled = $false; SatisfactionEnabled = $false; SetPhotoEnabled = $false
        }
    }
    function New-Mailbox {
        param($Name, $Policy)
        [PSCustomObject]@{ Guid = "guid-$Name"; ExternalDirectoryObjectId = "u-$Name"; PrimarySmtpAddress = "$Name@contoso.com"; OwaMailboxPolicy = $Policy }
    }
    function Invoke-Hook {
        param($Variables)
        Get-CIPPBaselineBookingsState -Item ([PSCustomObject]@{ Variables = [PSCustomObject]$Variables }) -TenantFilter $script:Tenant
    }
}

Describe 'Get-CIPPBaselineBookingsState' {
    BeforeEach {
        $script:Org = @([PSCustomObject]@{ BookingsEnabled = $true })
        $script:Policies = @(
            (New-Policy 'OwaMailboxPolicy-Default' $true -Default)
            (New-Policy 'Custom' $true)
        )
        $script:Mailboxes = @(
            (New-Mailbox 'ann' 'OwaMailboxPolicy-Default')
            (New-Mailbox 'ben' 'Custom')
            (New-Mailbox 'cat' $null)
        )
        $script:Members = @('u-ann', 'u-ben')
        Mock New-CIPPDbRequest { $script:Org }
        Mock Get-CIPPBaselineCacheRows { $script:Policies } -ParameterFilter { $Type -eq 'OwaMailboxPolicy' }
        # Projected to -Fields as the real read is, so a field the hook forgets to ask for reads as missing
        Mock Get-CIPPBaselineCacheRows { $script:Mailboxes | Select-Object -Property $Fields } -ParameterFilter { $Type -eq 'CASMailbox' }
        Mock Get-CIPPBaselineCacheRows { @([PSCustomObject]@{ id = 'grp-book'; displayName = 'Bookers' }) } -ParameterFilter { $Type -eq 'Groups' }
        Mock New-GraphBulkRequest {
            @([PSCustomObject]@{ id = 'grp-book'; status = 200; body = [PSCustomObject]@{ value = @(foreach ($Id in $script:Members) { [PSCustomObject]@{ id = $Id } }) } })
        } -ParameterFilter { $Requests.url -like '*transitiveMembers*' }
        Mock New-GraphBulkRequest { @() }
    }

    It 'grades only the tenant switch when page creation is left unchanged, reading no other cache' {
        $Prepared = Invoke-Hook @{ enabled = $true; pageCreation = 'unchanged' }
        @($Prepared.Expected.PSObject.Properties.Name) | Should -Be @('BookingsEnabled')
        $Prepared.Expected.BookingsEnabled | Should -BeTrue
        $Prepared.Current.BookingsEnabled | Should -BeTrue
        Should -Invoke Get-CIPPBaselineCacheRows -Times 0
    }

    It 'ignores the page creation choice while Bookings is turned off' {
        $Prepared = Invoke-Hook @{ enabled = $false; pageCreation = 'restricted'; allowedGroups = @('Bookers') }
        @($Prepared.Expected.PSObject.Properties.Name) | Should -Be @('BookingsEnabled')
        $Prepared.Expected.BookingsEnabled | Should -BeFalse
        Should -Invoke Get-CIPPBaselineCacheRows -Times 0
    }

    It 'returns No Data without an organization config row, with a reason only when page creation is graded' {
        $script:Org = @()
        $Prepared = Invoke-Hook @{ enabled = $true }
        $Prepared.Current | Should -BeNullOrEmpty
        $Prepared.NoDataReason | Should -BeNullOrEmpty
        (Invoke-Hook @{ enabled = $true; pageCreation = 'restricted' }).NoDataReason | Should -BeLike '*organization config*'
        (Invoke-Hook @{ enabled = $true; pageCreation = 'everyone' }).NoDataReason | Should -BeLike '*organization config*'
    }

    It 'restricted: counts a policy whose page creation setting is unknown as allowing' {
        $script:Policies = @((New-Policy 'OwaMailboxPolicy-Default' $false -Default), (New-Policy 'Unknown' $null))
        @((Invoke-Hook @{ enabled = $true; pageCreation = 'restricted' }).Current.PoliciesAllowingPageCreation) | Should -Be @('Unknown')
    }

    It 'everyone: flags every policy with page creation off and turns it on' {
        $script:Policies = @((New-Policy 'OwaMailboxPolicy-Default' $false -Default), (New-Policy 'Custom' $true), (New-Policy 'Blank' $null))
        $Prepared = Invoke-Hook @{ enabled = $true; pageCreation = 'everyone' }
        @($Prepared.Expected.PoliciesBlockingPageCreation) | Should -HaveCount 0
        @($Prepared.Current.PoliciesBlockingPageCreation) | Should -Be @('Blank', 'OwaMailboxPolicy-Default')
        @($Prepared.Current.policyWrites.Identity) | Should -Be @('OwaMailboxPolicy-Default', 'Blank')
        @($Prepared.Current.policyWrites.BookingsMailboxCreationEnabled) | Should -Be @($true, $true)
        @($Prepared.Current.mailboxWrites) | Should -HaveCount 0
        $Prepared.Current.createAllowPolicy | Should -BeFalse
    }

    It 'restricted: turns page creation off on every policy, creates the allow policy and assigns the members' {
        $Prepared = Invoke-Hook @{ enabled = $true; pageCreation = 'restricted'; allowedGroups = @('Bookers') }
        @($Prepared.Current.PoliciesAllowingPageCreation) | Should -Be @('Custom', 'OwaMailboxPolicy-Default')
        $Prepared.Current.AllowPolicy | Should -BeNullOrEmpty
        $Prepared.Current.createAllowPolicy | Should -BeTrue
        @($Prepared.Current.MailboxesMissingAllowPolicy) | Should -Be @('ann@contoso.com', 'ben@contoso.com')
        @($Prepared.Current.MailboxesToRemoveFromAllowPolicy) | Should -HaveCount 0

        $Writes = @($Prepared.Current.policyWrites)
        @($Writes.Identity) | Should -Be @('OwaMailboxPolicy-Default', 'Custom', 'CIPP-BookingsPageCreators')
        @($Writes[0..1].BookingsMailboxCreationEnabled) | Should -Be @($false, $false)
        $Writes[2].BookingsMailboxCreationEnabled | Should -BeTrue
        $Writes[2].AdditionalStorageProvidersAvailable | Should -BeFalse
        $Writes[2].ConditionalAccessPolicy | Should -Be 'ReadOnly'
        $Writes[2].ContainsKey('ItemsToOtherAccountsEnabled') | Should -BeFalse
        Should -Invoke Get-CIPPBaselineCacheRows -Times 1 -Exactly -ParameterFilter { $Type -eq 'CASMailbox' -and $CollectorType -eq 'CASMailboxes' }

        @($Prepared.Current.mailboxWrites.Identity) | Should -Be @('guid-ann', 'guid-ben')
        @($Prepared.Current.mailboxWrites.OwaMailboxPolicy | Select-Object -Unique) | Should -Be @('CIPP-BookingsPageCreators')
    }

    It 'restricted: expects the allow policy to mirror the default policy and skips settings the default leaves unset' {
        $Prepared = Invoke-Hook @{ enabled = $true; pageCreation = 'restricted'; allowedGroups = @('Bookers') }
        @($Prepared.Expected.AllowPolicy.PSObject.Properties.Name) | Should -Be @('BookingsMailboxCreationEnabled', 'AdditionalStorageProvidersAvailable', 'PersonalAccountsEnabled', 'PersonalAccountCalendarsEnabled', 'ConditionalAccessPolicy', 'FeedbackEnabled', 'NpsSurveysEnabled', 'SatisfactionEnabled', 'SetPhotoEnabled')
        $Prepared.Expected.AllowPolicy.BookingsMailboxCreationEnabled | Should -BeTrue
        $Prepared.Expected.AllowPolicy.ConditionalAccessPolicy | Should -Be 'ReadOnly'
    }

    It 'restricted: is clean when everything is in place, and never turns the allow policy off' {
        $script:Policies = @((New-Policy 'OwaMailboxPolicy-Default' $false -Default), (New-Policy 'CIPP-BookingsPageCreators' $true))
        $script:Mailboxes = @((New-Mailbox 'ann' 'CIPP-BookingsPageCreators'), (New-Mailbox 'ben' 'CIPP-BookingsPageCreators'), (New-Mailbox 'cat' $null))
        $Prepared = Invoke-Hook @{ enabled = $true; pageCreation = 'restricted'; allowedGroups = @('Bookers') }
        @($Prepared.Current.PoliciesAllowingPageCreation) | Should -HaveCount 0
        @($Prepared.Current.policyWrites) | Should -HaveCount 0
        @($Prepared.Current.mailboxWrites) | Should -HaveCount 0
        $Prepared.Current.createAllowPolicy | Should -BeFalse
        $Prepared.Current.AllowPolicy.ConditionalAccessPolicy | Should -Be 'ReadOnly'
    }

    It 'restricted: writes only the allow policy settings that drifted from the default policy' {
        $script:Policies = @((New-Policy 'OwaMailboxPolicy-Default' $false -Default), (New-Policy 'CIPP-BookingsPageCreators' $true -Conditional 'Off'))
        $Prepared = Invoke-Hook @{ enabled = $true; pageCreation = 'restricted'; allowedGroups = @('Bookers') }
        $Writes = @($Prepared.Current.policyWrites)
        $Writes | Should -HaveCount 1
        @($Writes[0].Keys | Sort-Object) | Should -Be @('ConditionalAccessPolicy', 'Identity')
        $Prepared.Current.AllowPolicy.ConditionalAccessPolicy | Should -Be 'Off'
    }

    It 'restricted: moves a mailbox that left the group back to the default policy' {
        $script:Policies = @((New-Policy 'OwaMailboxPolicy-Default' $false -Default), (New-Policy 'CIPP-BookingsPageCreators' $true))
        $script:Mailboxes = @((New-Mailbox 'ann' 'CIPP-BookingsPageCreators'), (New-Mailbox 'ben' 'CIPP-BookingsPageCreators'), (New-Mailbox 'cat' 'CIPP-BookingsPageCreators'))
        $Prepared = Invoke-Hook @{ enabled = $true; pageCreation = 'restricted'; allowedGroups = @('Bookers') }
        @($Prepared.Current.MailboxesToRemoveFromAllowPolicy) | Should -Be @('cat@contoso.com')
        $Prepared.Current.mailboxWrites | Should -HaveCount 1
        $Prepared.Current.mailboxWrites[0].Identity | Should -Be 'guid-cat'
        $Prepared.Current.mailboxWrites[0].OwaMailboxPolicy | Should -Be 'OwaMailboxPolicy-Default'
    }

    It 'restricted with no groups: nobody may create pages, no allow policy is expected or created' {
        $script:Policies = @((New-Policy 'OwaMailboxPolicy-Default' $false -Default), (New-Policy 'CIPP-BookingsPageCreators' $true))
        $script:Mailboxes = @((New-Mailbox 'ann' 'CIPP-BookingsPageCreators'), (New-Mailbox 'cat' $null))
        $Prepared = Invoke-Hook @{ enabled = $true; pageCreation = 'restricted' }
        $Prepared.Expected.PSObject.Properties['AllowPolicy'] | Should -BeNullOrEmpty
        $Prepared.Current.createAllowPolicy | Should -BeFalse
        @($Prepared.Current.policyWrites) | Should -HaveCount 0
        @($Prepared.Current.MailboxesToRemoveFromAllowPolicy) | Should -Be @('ann@contoso.com')
        Should -Invoke New-GraphBulkRequest -Times 0
    }

    It 'restricted: returns No Data for a group that does not exist, without reading members' {
        $Prepared = Invoke-Hook @{ enabled = $true; pageCreation = 'restricted'; allowedGroups = @('Missing') }
        $Prepared.Current | Should -BeNullOrEmpty
        $Prepared.NoDataReason | Should -BeLike "*no group named 'Missing'*"
        $Prepared.ConfigError | Should -BeTrue
        Should -Invoke New-GraphBulkRequest -Times 0 -ParameterFilter { $Requests.url -like '*transitiveMembers*' }
    }

    It 'restricted: returns No Data when the membership lookup fails' {
        Mock New-GraphBulkRequest { @([PSCustomObject]@{ id = 'grp-book'; status = 403; body = $null }) } -ParameterFilter { $Requests.url -like '*transitiveMembers*' }
        $Prepared = Invoke-Hook @{ enabled = $true; pageCreation = 'restricted'; allowedGroups = @('Bookers') }
        $Prepared.Current | Should -BeNullOrEmpty
        $Prepared.NoDataReason | Should -BeLike '*returned 403*'
    }

    It 'restricted: returns No Data when a membership page is missing or a group gets no answer, so nobody loses the policy' {
        $script:Mailboxes = @((New-Mailbox 'ann' 'CIPP-BookingsPageCreators'), (New-Mailbox 'ben' 'CIPP-BookingsPageCreators'))
        Mock New-GraphBulkRequest {
            @([PSCustomObject]@{ id = 'grp-book'; status = 200; PagingIncomplete = $true; PagingError = 'continuation page returned 503'; body = [PSCustomObject]@{ value = @([PSCustomObject]@{ id = 'u-ann' }) } })
        } -ParameterFilter { $Requests.url -like '*transitiveMembers*' }
        $Prepared = Invoke-Hook @{ enabled = $true; pageCreation = 'restricted'; allowedGroups = @('Bookers') }
        $Prepared.Current | Should -BeNullOrEmpty
        $Prepared.NoDataReason | Should -BeLike '*incomplete*503*'

        Mock New-GraphBulkRequest { @() } -ParameterFilter { $Requests.url -like '*transitiveMembers*' }
        $Prepared = Invoke-Hook @{ enabled = $true; pageCreation = 'restricted'; allowedGroups = @('Bookers') }
        $Prepared.Current | Should -BeNullOrEmpty
        $Prepared.NoDataReason | Should -BeLike '*0 of 1 groups*'
    }

    It 'restricted: an empty group is a valid answer and removes everyone from the allow policy' {
        $script:Policies = @((New-Policy 'OwaMailboxPolicy-Default' $false -Default), (New-Policy 'CIPP-BookingsPageCreators' $true))
        $script:Mailboxes = @((New-Mailbox 'ann' 'CIPP-BookingsPageCreators'))
        $script:Members = @()
        $Prepared = Invoke-Hook @{ enabled = $true; pageCreation = 'restricted'; allowedGroups = @('Bookers') }
        @($Prepared.Current.MailboxesToRemoveFromAllowPolicy) | Should -Be @('ann@contoso.com')
    }

    It 'restricted: returns No Data when the allow policy is the tenant default' {
        $script:Policies = @((New-Policy 'OwaMailboxPolicy-Default' $false), (New-Policy 'CIPP-BookingsPageCreators' $true -Default))
        $Prepared = Invoke-Hook @{ enabled = $true; pageCreation = 'restricted'; allowedGroups = @('Bookers') }
        $Prepared.Current | Should -BeNullOrEmpty
        $Prepared.NoDataReason | Should -BeLike '*default OWA mailbox policy*'
    }

    It 'restricted: sends removed mailboxes to the policy flagged default, not the one named default' {
        $script:Policies = @((New-Policy 'OwaMailboxPolicy-Default' $false), (New-Policy 'Corp' $false -Default), (New-Policy 'CIPP-BookingsPageCreators' $true))
        $script:Mailboxes = @((New-Mailbox 'cat' 'CIPP-BookingsPageCreators'))
        $Prepared = Invoke-Hook @{ enabled = $true; pageCreation = 'restricted'; allowedGroups = @('Bookers') }
        $Prepared.Current.mailboxWrites[0].OwaMailboxPolicy | Should -Be 'Corp'
    }

    It 'restricted: returns No Data when the policies or the mailboxes cannot be read' {
        $script:Mailboxes = @()
        (Invoke-Hook @{ enabled = $true; pageCreation = 'restricted'; allowedGroups = @('Bookers') }).Current | Should -BeNullOrEmpty
        $script:Policies = @()
        (Invoke-Hook @{ enabled = $true; pageCreation = 'everyone' }).Current | Should -BeNullOrEmpty
    }
}

Describe 'Bookings definition' {
    It 'keeps the enabled switch, defaults page creation to unchanged and refreshes every cache the hook grades' {
        $Definition = Get-Content -Raw (Join-Path $script:RepoRoot 'Config/BaselineStandards/Exchange Standards/Bookings.json') | ConvertFrom-Json
        $Definition.variables.enabled.type | Should -Be 'switch'
        # With an expected template the tenant override form pre-fills from it and drops the other settings
        $Definition.PSObject.Properties['expected'] | Should -BeNullOrEmpty
        $Definition.variables.pageCreation.default | Should -Be 'unchanged'
        @($Definition.variables.pageCreation.options.value) | Should -Be @('unchanged', 'everyone', 'restricted')
        $Definition.prepare | Should -Be 'Get-CIPPBaselineBookingsState'
        $Definition.remediate.executor | Should -Be 'Bookings'
        @($Definition.remediate.refreshCaches) | Should -Be @('ExoOrganizationConfig', 'OwaMailboxPolicy', 'CASMailboxes')
    }
}

Describe 'Invoke-CIPPBaselineBookings' {
    BeforeEach {
        Mock Write-LogMessage {}
        $script:Order = [System.Collections.Generic.List[string]]::new()
        Mock New-ExoRequest { $script:Order.Add("$cmdlet $($cmdParams.Identity ?? $cmdParams.Name ?? $cmdParams.BookingsEnabled)") }
        Mock New-ExoBulkRequest { @(foreach ($Cmd in $cmdletArray) { [PSCustomObject]@{ Success = $true; OperationGuid = $Cmd.OperationGuid } }) }
        $script:Remediate = [PSCustomObject]@{ enabled = $true }
        $script:Full = [PSCustomObject]@{
            BookingsEnabled   = $false
            createAllowPolicy = $true
            policyWrites      = @(@{ Identity = 'OwaMailboxPolicy-Default'; BookingsMailboxCreationEnabled = $false }, @{ Identity = 'CIPP-BookingsPageCreators'; BookingsMailboxCreationEnabled = $true })
            mailboxWrites     = @(@{ Identity = 'guid-ann'; OwaMailboxPolicy = 'CIPP-BookingsPageCreators' }, @{ Identity = 'guid-cat'; OwaMailboxPolicy = 'OwaMailboxPolicy-Default' })
        }
    }

    It 'always writes the tenant switch, also when it already matches or nothing was read, as the declarative version did' {
        Invoke-CIPPBaselineBookings -Remediate ([PSCustomObject]@{ enabled = $false }) -TenantFilter $script:Tenant -Current ([PSCustomObject]@{ BookingsEnabled = $false })
        Invoke-CIPPBaselineBookings -Remediate ([PSCustomObject]@{ enabled = $false }) -TenantFilter $script:Tenant -Current $null
        @($script:Order) | Should -Be @('Set-OrganizationConfig False', 'Set-OrganizationConfig False')
        Should -Invoke New-ExoRequest -Times 2 -Exactly -ParameterFilter { $cmdParams.BookingsEnabled -eq $false -and $useSystemMailbox -eq $true }
        Should -Invoke New-ExoBulkRequest -Times 0
    }

    It 'restricts the policies before turning Bookings on, then assigns the mailboxes in one bulk request' {
        Invoke-CIPPBaselineBookings -Remediate $script:Remediate -TenantFilter $script:Tenant -Current $script:Full
        @($script:Order) | Should -Be @('New-OwaMailboxPolicy CIPP-BookingsPageCreators', 'Set-OwaMailboxPolicy OwaMailboxPolicy-Default', 'Set-OwaMailboxPolicy CIPP-BookingsPageCreators', 'Set-OrganizationConfig True')
        Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter {
            @($cmdletArray).Count -eq 2 -and $cmdletArray[0].CmdletInput.CmdletName -eq 'Set-CASMailbox' -and
            $cmdletArray[0].CmdletInput.Parameters.Identity -eq 'guid-ann' -and $cmdletArray[1].CmdletInput.Parameters.OwaMailboxPolicy -eq 'OwaMailboxPolicy-Default'
        }
    }

    It 'carries on when the allow policy already exists, and stops before turning Bookings on for any other policy failure' {
        Mock New-ExoRequest { throw "The object 'CIPP-BookingsPageCreators' already exists." } -ParameterFilter { $cmdlet -eq 'New-OwaMailboxPolicy' }
        { Invoke-CIPPBaselineBookings -Remediate $script:Remediate -TenantFilter $script:Tenant -Current $script:Full } | Should -Not -Throw
        @($script:Order)[-1] | Should -Be 'Set-OrganizationConfig True'

        $script:Order.Clear()
        Mock New-ExoRequest { throw 'Access denied' } -ParameterFilter { $cmdlet -eq 'New-OwaMailboxPolicy' }
        { Invoke-CIPPBaselineBookings -Remediate $script:Remediate -TenantFilter $script:Tenant -Current $script:Full } | Should -Throw '*Access denied*'
        @($script:Order) | Should -HaveCount 0
    }

    It 'continues past one failed mailbox and throws when every mailbox failed' {
        Mock New-ExoBulkRequest { @([PSCustomObject]@{ error = 'not found'; OperationGuid = 'guid-ann' }, [PSCustomObject]@{ Success = $true; OperationGuid = 'guid-cat' }) }
        { Invoke-CIPPBaselineBookings -Remediate $script:Remediate -TenantFilter $script:Tenant -Current $script:Full } | Should -Not -Throw
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Warning' -and $message -like '*1 of 2*guid-ann*' }

        Mock New-ExoBulkRequest { @([PSCustomObject]@{ error = 'denied'; OperationGuid = 'guid-ann' }, [PSCustomObject]@{ error = 'denied'; OperationGuid = 'guid-cat' }) }
        { Invoke-CIPPBaselineBookings -Remediate $script:Remediate -TenantFilter $script:Tenant -Current $script:Full } | Should -Throw '*all 2*'
    }

    It 'treats a bulk request that returned nothing as failed' {
        Mock New-ExoBulkRequest { @() }
        { Invoke-CIPPBaselineBookings -Remediate $script:Remediate -TenantFilter $script:Tenant -Current $script:Full } | Should -Throw '*all 2*no result*'
    }
}
