# The Groups and Users caches are collected once a day. A baseline configured with a group or user
# created since then must still resolve it: misses are looked up live, in one batch, and only a
# confirmed miss (or a 404) is reported as not found. A failed lookup is unknown, never missing.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Get-CIPPBaselineCacheRows { param($TenantFilter, $Type, $CollectorType, $CollectorArgs, $Fields) }
    function New-GraphBulkRequest { param($tenantid, $Requests) }
    function Get-CIPPDbItem { param($TenantFilter, $Type, [switch]$CountsOnly) }
    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields) }
    . (Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public/Helpers/Resolve-CIPPBaselineDirectoryReference.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:GroupId = '11111111-1111-1111-1111-111111111111'
    $script:Groups = @(
        [PSCustomObject]@{ id = $script:GroupId; displayName = 'Device Joiners' }
        [PSCustomObject]@{ id = '22222222-2222-2222-2222-222222222222'; displayName = 'Sales' }
        [PSCustomObject]@{ id = '33333333-3333-3333-3333-333333333333'; displayName = 'Sales EMEA' }
        [PSCustomObject]@{ id = '44444444-4444-4444-4444-444444444444'; displayName = 'Team [Ops]' }
    )
    $script:Users = @(
        [PSCustomObject]@{ id = '55555555-5555-5555-5555-555555555555'; displayName = 'IT Admin'; userPrincipalName = 'itadmin@contoso.com' }
    )
}

Describe 'Resolve-CIPPBaselineDirectoryReference' {
    BeforeEach {
        Mock Get-CIPPBaselineCacheRows { if ($Type -eq 'Users') { $script:Users } else { $script:Groups } }
        Mock New-GraphBulkRequest { foreach ($Request in $Requests) { @{ id = $Request.id; status = 404; body = @{ error = @{ message = 'Not found' } } } } }
    }

    It 'resolves cached names, ids and UPNs without calling Graph' {
        $Groups = Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind Group -Reference 'device joiners', $script:GroupId
        @($Groups.Matches['device joiners'].id) | Should -Be @($script:GroupId)
        @($Groups.Matches[$script:GroupId].id) | Should -Be @($script:GroupId)
        $Users = Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind User -Reference 'ITADMIN@contoso.com', 'IT Admin'
        @($Users.Matches['ITADMIN@contoso.com'].id) | Should -Be @('55555555-5555-5555-5555-555555555555')
        @($Users.Matches['IT Admin'].id) | Should -Be @('55555555-5555-5555-5555-555555555555')
        Should -Invoke New-GraphBulkRequest -Times 0
    }

    It 'reads no cache and calls nothing when there is nothing to resolve' {
        $Result = Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind Group -Reference '', '  '
        $Result.Matches.Count | Should -Be 0
        Should -Invoke Get-CIPPBaselineCacheRows -Times 0
        Should -Invoke New-GraphBulkRequest -Times 0
    }

    It 'looks every miss up live in one batch, and finds a group created since the cache was collected' {
        $NewId = '66666666-6666-6666-6666-666666666666'
        Mock New-GraphBulkRequest {
            foreach ($Request in $Requests) {
                if ($Request.url -like '*New%20Joiners*') { @{ id = $Request.id; status = 200; body = [PSCustomObject]@{ value = @([PSCustomObject]@{ id = $NewId; displayName = 'New Joiners' }) } } }
                else { @{ id = $Request.id; status = 200; body = [PSCustomObject]@{ value = @() } } }
            }
        }
        $Result = Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind Group -Reference 'New Joiners', 'Nobody', 'Device Joiners'
        @($Result.Matches['New Joiners'].id) | Should -Be @($NewId)
        $Result.ById[$NewId].displayName | Should -Be 'New Joiners'
        $Result.Matches['Nobody'].Count | Should -Be 0
        $Result.Failed.Count | Should -Be 0
        Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter { @($Requests).Count -eq 2 }
    }

    It "escapes a name's quotes and looks an id up directly" {
        $Missing = '77777777-7777-7777-7777-777777777777'
        $null = Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind Group -Reference "O'Brien Team", $Missing
        Should -Invoke New-GraphBulkRequest -ParameterFilter {
            $Requests[0].url -like 'groups?$filter=displayName%20eq%20%27O%27%27Brien%20Team%27*' -and $Requests[1].url -like "groups/$Missing`?`$select=id,displayName"
        }
    }

    It 'looks a missing user up by UPN' {
        Mock New-GraphBulkRequest { @{ id = $Requests[0].id; status = 200; body = [PSCustomObject]@{ id = '88888888-8888-8888-8888-888888888888'; userPrincipalName = 'new@contoso.com'; displayName = 'New' } } }
        $Result = Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind User -Reference 'new@contoso.com'
        @($Result.Matches['new@contoso.com'].id) | Should -Be @('88888888-8888-8888-8888-888888888888')
        Should -Invoke New-GraphBulkRequest -ParameterFilter { $Requests[0].url -like 'users/new%40contoso.com?$select=id,displayName,userPrincipalName' }
    }

    It 'lists the names nothing matched, and words them for the run log' {
        $Result = Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind Group -Reference 'Device Joiners', 'Nobody', 'Gone'
        $Result.Missing | Should -Be @('Nobody', 'Gone')
        $Result.Reason | Should -Be "no group named 'Nobody' exists in this tenant; no group named 'Gone' exists in this tenant"
        $Result = Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind User -Reference 'gone@contoso.com'
        $Result.Reason | Should -Be "no user 'gone@contoso.com' exists in this tenant"
        (Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind Group -Reference 'Device Joiners').Reason | Should -Be ''
    }

    It 'never lists a wildcard pattern as missing' {
        $Result = Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind Group -Reference 'Nobody*', 'Nobody' -NameMatch Wildcard
        $Result.Missing | Should -Be @('Nobody')
    }

    It 'puts a failed lookup ahead of anything missing, because then nothing is known to be missing' {
        Mock New-GraphBulkRequest { @{ id = $Requests[0].id; status = 403; body = @{ error = @{ message = 'Insufficient privileges' } } }; @{ id = $Requests[1].id; status = 404 } }
        $Result = Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind Group -Reference 'Locked', 'Nobody'
        $Result.Missing | Should -Be @('Nobody')
        $Result.Reason | Should -Be "looking up the group 'Locked' failed: Insufficient privileges"
    }

    It 'reports a failed lookup as failed, not as missing' {
        Mock New-GraphBulkRequest { @{ id = $Requests[0].id; status = 403; body = @{ error = @{ message = 'Insufficient privileges' } } } }
        $Result = Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind Group -Reference 'Nobody'
        $Result.Failed['Nobody'] | Should -Be 'Insufficient privileges'
        Mock New-GraphBulkRequest { throw 'Graph is down' }
        $Result = Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind Group -Reference 'Nobody', 'Other'
        $Result.Failed['Nobody'] | Should -Be 'Graph is down'
        $Result.Failed['Other'] | Should -Be 'Graph is down'
    }

    It 'matches every name starting with a prefix, from Graph rather than a cache that may be a day old' {
        Mock New-GraphBulkRequest { @{ id = $Requests[0].id; status = 200; body = [PSCustomObject]@{ value = @([PSCustomObject]@{ id = 'a'; displayName = 'Sales' }, [PSCustomObject]@{ id = 'b'; displayName = 'Sales EMEA' }, [PSCustomObject]@{ id = 'c'; displayName = 'Sales New' }) } } }
        $Result = Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind Group -Reference 'Sales' -NameMatch Prefix
        @($Result.Matches['Sales'].displayName) | Should -Be @('Sales', 'Sales EMEA', 'Sales New')
        Should -Invoke New-GraphBulkRequest -ParameterFilter { $Requests[0].url -like 'groups?$filter=startswith%28displayName%2C%27Sales%27%29*' }
    }

    It 'with PreferExact, takes a cached exact name without calling Graph and prefers an exact name found live' {
        $Result = Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind Group -Reference 'Sales' -NameMatch Prefix -PreferExact
        @($Result.Matches['Sales'].displayName) | Should -Be @('Sales')
        Should -Invoke New-GraphBulkRequest -Times 0

        # The cache holds only 'Pilot-Old'; the exact 'Pilot' was created since
        Mock Get-CIPPBaselineCacheRows { @([PSCustomObject]@{ id = 'old'; displayName = 'Pilot-Old' }) }
        Mock New-GraphBulkRequest { @{ id = $Requests[0].id; status = 200; body = [PSCustomObject]@{ value = @([PSCustomObject]@{ id = 'old'; displayName = 'Pilot-Old' }, [PSCustomObject]@{ id = 'new'; displayName = 'Pilot' }) } } }
        $Result = Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind Group -Reference 'Pilot' -NameMatch Prefix -PreferExact
        @($Result.Matches['Pilot'].id) | Should -Be @('new')
    }

    It 'matches wildcards live by the text before the wildcard, with brackets taken literally' {
        Mock New-GraphBulkRequest {
            foreach ($Request in $Requests) {
                @{ id = $Request.id; status = 200; body = [PSCustomObject]@{ value = @([PSCustomObject]@{ id = 'c'; displayName = 'Pilot - IT' }, [PSCustomObject]@{ id = 'd'; displayName = 'Pilots' }) } }
            }
        }
        $Result = Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind Group -Reference 'Pilot -*', 'Team [Ops]' -NameMatch Wildcard
        @($Result.Matches['Pilot -*'].id) | Should -Be @('c')
        @($Result.Matches['Team [Ops]'].displayName) | Should -Be @('Team [Ops]')
        Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter { @($Requests).Count -eq 1 -and $Requests[0].url -like 'groups?$filter=startswith%28displayName%2C%27Pilot%20-%27%29*' }
    }

    It 'matches a pattern with no text before its wildcard against the cache only' {
        $Result = Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind Group -Reference '*EMEA', '*Nowhere' -NameMatch Wildcard
        @($Result.Matches['*EMEA'].displayName) | Should -Be @('Sales EMEA')
        $Result.Matches['*Nowhere'].Count | Should -Be 0
        $Result.Missing.Count | Should -Be 0
        Should -Invoke New-GraphBulkRequest -Times 0
    }

    It 'with CacheOnly, neither looks a miss up nor collects a cache' {
        Mock Get-CIPPDbItem { [PSCustomObject]@{ Timestamp = [DateTimeOffset]::UtcNow.AddHours(-47) } }
        Mock New-CIPPDbRequest { $script:Groups }
        $Result = Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind Group -Reference 'Sales', 'Nobody' -CacheOnly
        @($Result.Matches['Sales'].id) | Should -Be @('22222222-2222-2222-2222-222222222222')
        $Result.Reason | Should -Be "no group named 'Nobody' in CIPP's synced groups; if it is new, run Sync Groups Report"
        Mock Get-CIPPDbItem { }
        (Resolve-CIPPBaselineDirectoryReference -TenantFilter $script:Tenant -Kind Group -Reference 'Sales' -CacheOnly).Reason |
            Should -Be "CIPP's synced groups are missing or more than 48 hours old; run Sync Groups Report"
        Should -Invoke New-GraphBulkRequest -Times 0 -Exactly
        Should -Invoke Get-CIPPBaselineCacheRows -Times 0 -Exactly
    }
}
