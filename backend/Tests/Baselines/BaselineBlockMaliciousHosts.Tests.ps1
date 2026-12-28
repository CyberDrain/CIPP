# BlockMaliciousHosts: the named locations built from Config/MaliciousHostLists, how a tenant is graded and what is written.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $env:CIPPRootPath = $script:RepoRoot
    $Baselines = Join-Path $script:RepoRoot 'Modules/CIPPBaselines/Public'

    function Get-CIPPBaselineCacheRows { param($TenantFilter, $Type, $CollectorType, $Fields) }
    function Get-CIPPCABreakGlassCandidate { param($Policies) }
    function Test-CIPPBaselineCacheCollected { param($TenantFilter, $Type) $true }
    function Write-LogMessage { param($API, $tenant, $message, $Sev) }
    function New-GraphGetRequest { param($uri, $tenantid, $AsApp) }
    function New-GraphPostRequest { param($uri, $tenantid, $type, $body, $AsApp) }
    function New-CIPPCAPolicy { param($RawJSON, $TenantFilter, $State, $Overwrite, $ReplacePattern, $APIName) }
    function Set-CIPPDBCacheConditionalAccessPolicies { param($TenantFilter) }
    function New-GraphBulkRequest { param($tenantid, $Requests) }

    . (Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/Functions/Get-CIPPCAPolicyByName.ps1')
    . (Join-Path $Baselines 'Helpers/Get-CIPPBaselineCommand.ps1')
    . (Join-Path $Baselines 'Helpers/Get-CIPPBaselineMaliciousHostLocations.ps1')
    . (Join-Path $Baselines 'Helpers/Resolve-CIPPBaselineDirectoryReference.ps1')
    . (Join-Path $Baselines 'PrepareHooks/Get-CIPPBaselineBlockMaliciousHostsState.ps1')
    . (Join-Path $Baselines 'Executors/Invoke-CIPPBaselineBlockMaliciousHosts.ps1')

    $script:Tenant = 'contoso.onmicrosoft.com'
    $script:ListPath = Join-Path $script:RepoRoot 'Config/MaliciousHostLists'
    $script:Manifest = Get-Content (Join-Path $script:ListPath 'manifest.json') -Raw | ConvertFrom-Json
    $script:PolicyName = 'CIPP: Block known malicious hosts'

    # The tenant's named locations as Graph returns them once the given lists are deployed.
    function script:Get-DeployedLocations {
        param([string[]]$Lists, [string[]]$ExcludeIPs = @())
        $n = 0
        foreach ($Location in (Get-CIPPBaselineMaliciousHostLocations -Lists $Lists -ExcludeIPs $ExcludeIPs).Locations) {
            $n++
            [PSCustomObject]@{ id = "loc-$n"; displayName = $Location.Name; ipRanges = @($Location.Ranges | ForEach-Object { [PSCustomObject]@{ cidrAddress = $_ } }) }
        }
    }
    function script:New-Policy {
        param($Include, $Exclude = @(), $State = 'enabled')
        [PSCustomObject]@{ displayName = $script:PolicyName; state = $State; grantControls = [PSCustomObject]@{ builtInControls = @('block') }; conditions = [PSCustomObject]@{ users = [PSCustomObject]@{ excludeUsers = @('u-bg') }; locations = [PSCustomObject]@{ includeLocations = @($Include); excludeLocations = @($Exclude) } } }
    }
    function script:New-Item2 { param($Variables) [PSCustomObject]@{ Variables = [PSCustomObject]$Variables } }
}

Describe 'The bundled block lists' {
    It 'match the manifest and hold only ranges Entra accepts' {
        foreach ($List in $script:Manifest.lists.PSObject.Properties) {
            $File = Join-Path $script:ListPath "$($List.Name).txt"
            (Get-FileHash $File -Algorithm SHA256).Hash | Should -Be $List.Value.sha256 -Because $List.Name
            $Ranges = [System.IO.File]::ReadAllLines($File)
            $Ranges.Count | Should -Be $List.Value.count -Because $List.Name
            @($Ranges | Where-Object { $_ -notmatch '^(\d{1,3}\.){3}\d{1,3}/(9|[12]\d|3[0-2])$' -and $_ -notmatch '^[0-9a-f:]+/\d{1,3}$' }).Count | Should -Be 0 -Because $List.Name
        }
    }

    It 'offers every bundled list in the definition and selects all of them by default' {
        $Variable = (Get-Content (Join-Path $script:RepoRoot 'Config/BaselineStandards/Entra (AAD) Standards/BlockMaliciousHosts.json') -Raw | ConvertFrom-Json).variables.blockLists
        $Keys = @($script:Manifest.lists.PSObject.Properties.Name | Sort-Object)
        @($Variable.options.value | Sort-Object) | Should -Be $Keys
        @($Variable.default | Sort-Object) | Should -Be $Keys
    }
}

Describe 'Get-CIPPBaselineMaliciousHostLocations' {
    It 'splits a list into locations of at most 2000 ranges without losing a range' {
        $Locations = (Get-CIPPBaselineMaliciousHostLocations -Lists 'aws').Locations
        $Locations.Count | Should -Be ([Math]::Ceiling($script:Manifest.lists.aws.count / 2000))
        @($Locations | Where-Object { $_.Ranges.Count -gt 2000 }).Count | Should -Be 0
        ($Locations | ForEach-Object { $_.Ranges.Count } | Measure-Object -Sum).Sum | Should -Be $script:Manifest.lists.aws.count
        $Locations[0].Name | Should -Be 'CIPP Malicious hosts - Amazon Web Services (AWS) 1'
    }

    It 'refuses a list that does not ship with CIPP' {
        { Get-CIPPBaselineMaliciousHostLocations -Lists 'nope' } | Should -Throw '*not one of the block lists*'
    }

    It 'adds the excluded location only when IPs are entered and completes a bare IP' {
        @((Get-CIPPBaselineMaliciousHostLocations -Lists 'hetzner').Locations | Where-Object Exclude).Count | Should -Be 0
        $Exclude = (Get-CIPPBaselineMaliciousHostLocations -Lists 'hetzner' -ExcludeIPs '203.0.113.7', '198.51.100.0/24', '2001:db8::1').Locations | Where-Object Exclude
        $Exclude.Name | Should -Be 'Excluded from malicious policy'
        $Exclude.Ranges | Should -Be @('203.0.113.7/32', '198.51.100.0/24', '2001:db8::1/128')
    }

    It 'sees a location with one different range as out of date and a deselected list as leftover' {
        $Live = @(Get-DeployedLocations -Lists 'hetzner', 'ovh')
        $Live[0].ipRanges[0].cidrAddress = '192.0.2.0/24'
        $State = Get-CIPPBaselineMaliciousHostLocations -Lists 'hetzner' -TenantLocations $Live
        $State.Locations[0].Id | Should -Be 'loc-1'
        $State.Locations[0].UpToDate | Should -BeFalse
        $State.Leftover.displayName | Should -Be 'CIPP Malicious hosts - OVH 1'
    }
}

Describe 'Get-CIPPBaselineBlockMaliciousHostsState' {
    BeforeEach {
        $script:Locations = @(Get-DeployedLocations -Lists 'hetzner', 'ovh' -ExcludeIPs '203.0.113.7')
        $script:Policies = @(New-Policy -Include 'loc-1', 'loc-2' -Exclude 'loc-3')
        Mock Get-CIPPBaselineCacheRows {
            if ($Type -eq 'NamedLocations') { $script:Locations }
            elseif ($Type -eq 'Users') { [PSCustomObject]@{ id = 'u-bg'; userPrincipalName = 'breakglass@contoso.com'; displayName = 'Break Glass' } }
            else { $script:Policies }
        }
        $script:Item = New-Item2 @{ blockLists = @(@{ label = 'Hetzner'; value = 'hetzner' }, 'ovh'); excludeIPs = @('203.0.113.7') }
        Mock New-GraphBulkRequest {
            foreach ($Request in $Requests) {
                if ($Request.url -like 'users/new%40contoso.com*') { @{ id = $Request.id; status = 200; body = @{ id = 'u-new'; userPrincipalName = 'new@contoso.com' } } }
                else { @{ id = $Request.id; status = 404; body = @{} } }
            }
        }
    }

    It 'grades a fully deployed tenant as matching' {
        $P = Get-CIPPBaselineBlockMaliciousHostsState -Item $script:Item -TenantFilter $script:Tenant
        foreach ($Key in $P.Expected.PSObject.Properties.Name) { $P.Current.$Key | Should -Be $P.Expected.$Key -Because $Key }
        $P.Expected.PSObject.Properties.Name | Should -Contain 'excludedLocation'
    }

    It 'reports a tenant with nothing deployed' {
        $script:Locations = @(); $script:Policies = @(New-Policy -Include 'x'); $script:Policies[0].displayName = 'Other'
        $P = Get-CIPPBaselineBlockMaliciousHostsState -Item $script:Item -TenantFilter $script:Tenant
        $P.Current.namedLocations | Should -BeLike '0 of 2 up to date*'
        $P.Current.excludedLocation | Should -Be 'Not created'
        $P.Current.policy | Should -Be 'Not deployed'
    }

    It 'reports the policy as different when <Case>' -ForEach @(
        @{ Case = 'it is report-only'; Policy = { New-Policy -Include 'loc-1', 'loc-2' -Exclude 'loc-3' -State 'enabledForReportingButNotEnforced' } }
        @{ Case = 'a location is missing from it'; Policy = { New-Policy -Include 'loc-1' -Exclude 'loc-3' } }
        @{ Case = 'it still blocks a deselected list'; Policy = { New-Policy -Include 'loc-1', 'loc-2', 'loc-9' -Exclude 'loc-3' } }
        @{ Case = 'the excluded location is not excluded'; Policy = { New-Policy -Include 'loc-1', 'loc-2' } }
    ) {
        $script:Policies = @(& $Policy)
        $P = Get-CIPPBaselineBlockMaliciousHostsState -Item $script:Item -TenantFilter $script:Tenant
        $P.Current.policy | Should -Be 'Deployed with different settings or locations'
    }

    It 'reports the policy as different when excluded IPs are removed but still excluded in the tenant' {
        $P = Get-CIPPBaselineBlockMaliciousHostsState -Item (New-Item2 @{ blockLists = @('hetzner', 'ovh') }) -TenantFilter $script:Tenant
        $P.Expected.PSObject.Properties.Name | Should -Not -Contain 'excludedLocation'
        $P.Current.policy | Should -Be 'Deployed with different settings or locations'
    }

    It 'grades the break-glass accounts only when some are entered' {
        $Item = New-Item2 @{ blockLists = @('hetzner', 'ovh'); excludeIPs = @('203.0.113.7'); excludeUsers = @('breakglass@contoso.com', 'gone@contoso.com') }
        $P = Get-CIPPBaselineBlockMaliciousHostsState -Item $Item -TenantFilter $script:Tenant
        $P.Expected.breakGlassAccounts | Should -Be '2 of 2 excluded'
        $P.Current.breakGlassAccounts | Should -Be '1 of 2 excluded'
        (Get-CIPPBaselineBlockMaliciousHostsState -Item $script:Item -TenantFilter $script:Tenant).Expected.PSObject.Properties.Name | Should -Not -Contain 'breakGlassAccounts'
    }

    It 'finds a break-glass account created since the users cache was collected' {
        $script:Policies[0].conditions.users.excludeUsers = @('u-bg', 'u-new')
        $Item = New-Item2 @{ blockLists = @('hetzner', 'ovh'); excludeIPs = @('203.0.113.7'); excludeUsers = @('Break Glass', 'new@contoso.com') }
        $P = Get-CIPPBaselineBlockMaliciousHostsState -Item $Item -TenantFilter $script:Tenant
        $P.Current.breakGlassAccounts | Should -Be '2 of 2 excluded'
        Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter { @($Requests).Count -eq 1 }
    }

    It 'does not grade the break-glass accounts when looking one up fails' {
        Mock New-GraphBulkRequest { throw 'Graph unavailable' }
        $P = Get-CIPPBaselineBlockMaliciousHostsState -Item (New-Item2 @{ blockLists = @('hetzner'); excludeUsers = @('new@contoso.com') }) -TenantFilter $script:Tenant
        $P.Current | Should -BeNullOrEmpty
        $P.NoDataReason | Should -BeLike "*new@contoso.com*Graph unavailable*"
    }

    It 'does not grade when no list is selected or the cache was never collected' {
        (Get-CIPPBaselineBlockMaliciousHostsState -Item (New-Item2 @{ blockLists = @() }) -TenantFilter $script:Tenant).ConfigError | Should -BeTrue
        $script:Policies = @()
        Mock Test-CIPPBaselineCacheCollected { $false }
        $P = Get-CIPPBaselineBlockMaliciousHostsState -Item $script:Item -TenantFilter $script:Tenant
        $P.Current | Should -BeNullOrEmpty
        $P.ConfigError | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-CIPPBaselineBlockMaliciousHosts' {
    BeforeEach {
        Mock Start-Sleep {}
        Mock Write-LogMessage {}
        Mock Set-CIPPDBCacheConditionalAccessPolicies {}
        Mock New-CIPPCAPolicy {}
        # The tenant: POST and PATCH land here and the next read returns them.
        $script:Live = [System.Collections.Generic.List[object]]::new()
        Mock New-GraphGetRequest {
            if ($uri -like '*/namedLocations*') { $script:Live.ToArray() }
            elseif ($uri -like '*/users*') { [PSCustomObject]@{ id = 'u-bg'; userPrincipalName = 'breakglass@contoso.com'; displayName = 'Break Glass' } }
        }
        Mock Get-CIPPCABreakGlassCandidate { [PSCustomObject]@{ id = 'u-detected'; type = 'user' } }
        Mock New-GraphPostRequest {
            $B = $body | ConvertFrom-Json
            if ($type -eq 'POST') {
                $New = [PSCustomObject]@{ id = "new-$($B.displayName)"; displayName = $B.displayName; ipRanges = $B.ipRanges }
                $script:Live.Add($New)
                $New
            } elseif ($type -eq 'PATCH') {
                ($script:Live | Where-Object { $uri -like "*/$($_.id)" }).ipRanges = $B.ipRanges
            }
        }
        $script:Remediate = [PSCustomObject]@{ blockLists = @('hetzner', 'ovh'); excludeIPs = @('203.0.113.7'); excludeUsers = @('breakglass@contoso.com') }
    }

    It 'creates every location and deploys an enabled block policy over them on an empty tenant' {
        Invoke-CIPPBaselineBlockMaliciousHosts -Remediate $script:Remediate -TenantFilter $script:Tenant
        Should -Invoke New-GraphPostRequest -Times 3 -Exactly -ParameterFilter { $type -eq 'POST' -and $AsApp -eq $true }
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            $B = $body | ConvertFrom-Json
            $B.displayName -eq 'CIPP Malicious hosts - Hetzner 1' -and $B.'@odata.type' -eq '#microsoft.graph.ipNamedLocation' -and $B.isTrusted -eq $false -and
            $B.ipRanges.Count -eq $script:Manifest.lists.hetzner.count -and $B.ipRanges[0].'@odata.type' -eq '#microsoft.graph.iPv4CidrRange'
        }
        Should -Invoke New-CIPPCAPolicy -Times 1 -Exactly -ParameterFilter {
            $P = $RawJSON | ConvertFrom-Json
            $State -eq 'enabled' -and $Overwrite -eq $true -and $P.displayName -eq $script:PolicyName -and $P.state -eq 'enabled' -and
            $P.grantControls.builtInControls -contains 'block' -and $P.conditions.users.includeUsers -contains 'All' -and
            ($P.conditions.locations.includeLocations -join '|') -eq 'new-CIPP Malicious hosts - Hetzner 1|new-CIPP Malicious hosts - OVH 1' -and
            ($P.conditions.locations.excludeLocations -join '|') -eq 'new-Excluded from malicious policy' -and
            ($P.conditions.users.excludeUsers -join '|') -eq 'u-bg|u-detected'
        }
        Should -Invoke Set-CIPPDBCacheConditionalAccessPolicies -Times 1 -Exactly
    }

    It 'patches only the location that changed and removes the locations of a deselected list' {
        $script:Live.AddRange(@(Get-DeployedLocations -Lists 'hetzner', 'ovh', 'vultr'))
        $script:Live[1].ipRanges = @($script:Live[1].ipRanges | Select-Object -Skip 1)
        Invoke-CIPPBaselineBlockMaliciousHosts -Remediate ([PSCustomObject]@{ blockLists = @('hetzner', 'ovh') }) -TenantFilter $script:Tenant
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'PATCH' -and $uri -like '*/namedLocations/loc-2' }
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'PATCH' }
        Should -Invoke New-GraphPostRequest -Times 0 -Exactly -ParameterFilter { $type -eq 'POST' }
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'DELETE' -and $uri -like '*/namedLocations/loc-3' }
        Should -Invoke New-CIPPCAPolicy -Times 1 -Exactly -ParameterFilter {
            $P = $RawJSON | ConvertFrom-Json
            ($P.conditions.locations.includeLocations -join '|') -eq 'loc-1|loc-2' -and @($P.conditions.locations.excludeLocations).Count -eq 0
        }
    }

    It 'stops before the policy when a location cannot be written' {
        Mock New-GraphPostRequest { throw 'Graph said no' }
        { Invoke-CIPPBaselineBlockMaliciousHosts -Remediate $script:Remediate -TenantFilter $script:Tenant } | Should -Throw '*Graph said no*'
        Should -Invoke New-CIPPCAPolicy -Times 0 -Exactly
    }

    It 'does not touch the policy when a written location never becomes readable' {
        Mock New-GraphPostRequest { [PSCustomObject]@{ id = 'x' } }
        { Invoke-CIPPBaselineBlockMaliciousHosts -Remediate $script:Remediate -TenantFilter $script:Tenant } | Should -Throw '*not readable in the tenant yet*'
        Should -Invoke New-GraphGetRequest -Times 7 -Exactly -ParameterFilter { $uri -like '*/namedLocations*' }
        Should -Invoke New-CIPPCAPolicy -Times 0 -Exactly
    }

    It 'does not send a policy when a created location came back without an id' {
        Mock New-GraphGetRequest { @($script:Live | Where-Object { $uri -like '*/namedLocations*' } | ForEach-Object { [PSCustomObject]@{ id = $null; displayName = $_.displayName; ipRanges = $_.ipRanges } }) }
        { Invoke-CIPPBaselineBlockMaliciousHosts -Remediate $script:Remediate -TenantFilter $script:Tenant } | Should -Throw '*has no id*'
        Should -Invoke New-CIPPCAPolicy -Times 0 -Exactly
    }

    It 'tries the policy again when Conditional Access does not see the locations yet' {
        $script:Calls = 0
        Mock New-CIPPCAPolicy { $script:Calls++; if ($script:Calls -lt 3) { throw '1040: NamedLocation with id x does not exist in the directory.' } }
        Invoke-CIPPBaselineBlockMaliciousHosts -Remediate $script:Remediate -TenantFilter $script:Tenant
        Should -Invoke New-CIPPCAPolicy -Times 3 -Exactly
        Mock New-CIPPCAPolicy { throw 'Insufficient privileges' }
        { Invoke-CIPPBaselineBlockMaliciousHosts -Remediate $script:Remediate -TenantFilter $script:Tenant } | Should -Throw '*Insufficient privileges*'
        Should -Invoke New-CIPPCAPolicy -Times 4 -Exactly
    }

    It 'refuses to send a policy with nobody excluded, which Entra rejects as blocking everyone' {
        Mock Get-CIPPCABreakGlassCandidate {}
        { Invoke-CIPPBaselineBlockMaliciousHosts -Remediate ([PSCustomObject]@{ blockLists = @('hetzner'); excludeUsers = @('nobody@contoso.com') }) -TenantFilter $script:Tenant } | Should -Throw '*nobody excluded*'
        Should -Invoke New-CIPPCAPolicy -Times 0 -Exactly
    }

    It 'excludes a detected break-glass group, and skips detection when it is switched off' {
        Mock Get-CIPPCABreakGlassCandidate { [PSCustomObject]@{ id = 'g-bg'; type = 'group' } }
        Invoke-CIPPBaselineBlockMaliciousHosts -Remediate ([PSCustomObject]@{ blockLists = @('hetzner') }) -TenantFilter $script:Tenant
        Should -Invoke New-CIPPCAPolicy -Times 1 -Exactly -ParameterFilter { $P = $RawJSON | ConvertFrom-Json; ($P.conditions.users.excludeGroups -join '|') -eq 'g-bg' -and @($P.conditions.users.excludeUsers).Count -eq 0 }
        Invoke-CIPPBaselineBlockMaliciousHosts -Remediate ([PSCustomObject]@{ blockLists = @('hetzner'); excludeUsers = @('Break Glass'); useDetectedBreakGlass = $false }) -TenantFilter $script:Tenant
        Should -Invoke Get-CIPPCABreakGlassCandidate -Times 1 -Exactly
        Should -Invoke New-CIPPCAPolicy -Times 1 -Exactly -ParameterFilter { $P = $RawJSON | ConvertFrom-Json; ($P.conditions.users.excludeUsers -join '|') -eq 'u-bg' -and @($P.conditions.users.excludeGroups).Count -eq 0 }
    }

    It 'keeps going when a leftover location cannot be removed' {
        $script:Live.AddRange(@(Get-DeployedLocations -Lists 'hetzner', 'vultr'))
        Mock New-GraphPostRequest { throw 'in use' } -ParameterFilter { $type -eq 'DELETE' }
        { Invoke-CIPPBaselineBlockMaliciousHosts -Remediate ([PSCustomObject]@{ blockLists = @('hetzner') }) -TenantFilter $script:Tenant } | Should -Not -Throw
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Warning' }
    }
}
