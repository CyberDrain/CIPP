BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-SherwebAuthentication { @{} }
    function Get-NormalizedError { param($Message) $Message }
    function Write-LogMessage { param($API, $tenant, $message, $Sev) }
    function Register-CIPPExtensionScheduledTasks { $script:Registered++ }
    function Add-CIPPAzDataTableEntity { param($Entity, [switch]$Force) $script:Added.Add($Entity) }
    function Start-Sleep { param($Milliseconds) }
    function Get-ExtensionMapping { param($Extension) @([pscustomobject]@{ RowKey = 't-mapped'; IntegrationId = 'c-mapped' }) }
    function Get-Tenants {
        param([switch]$IncludeErrors)
        @(
            [pscustomobject]@{ customerId = 't-mapped'; displayName = 'Mapped'; defaultDomainName = 'mapped.test' }
            [pscustomobject]@{ customerId = 't-name'; displayName = 'Contoso'; defaultDomainName = 'contoso.test' }
            [pscustomobject]@{ customerId = 't-dup'; displayName = 'Duplicate'; defaultDomainName = 'dup.test' }
            [pscustomobject]@{ customerId = 't-id'; displayName = 'Fabrikam'; defaultDomainName = 'fabrikam.test' }
            [pscustomobject]@{ customerId = 't-twin'; displayName = 'Twin'; defaultDomainName = 'twin.test' }
            [pscustomobject]@{ customerId = 't-none'; displayName = 'Nobody'; defaultDomainName = 'nobody.test' }
        )
    }
    # Sherweb customer id -> tenant ID held in its platform details
    $script:TenantIdByCustomer = @{ 'c-dupB' = 't-dup'; 'c-id' = 't-id'; 'c-twinA' = 't-twin'; 'c-twinB' = 't-twin'; 'c-other' = 't-unknown' }
    function Invoke-RestMethod {
        param($Uri, $Method, $Headers)
        if ($Uri -match '/customers$') {
            return [pscustomobject]@{ items = @(
                    foreach ($Customer in @(
                            @('c-mapped', 'Mapped'), @('c-name', 'Contoso'), @('c-dupA', 'Duplicate'), @('c-dupB', 'Duplicate'), @('c-id', 'Renamed Ltd'),
                            @('c-twinA', 'Twin A'), @('c-twinB', 'Twin B'), @('c-other', 'Other'), @('c-err', 'Broken'), @('c-empty', 'No Platforms'))) {
                        [pscustomobject]@{ id = $Customer[0]; displayName = $Customer[1] }
                    }) }
        }
        $CustomerId = [regex]::Match($Uri, '/customers/([^/]+)/').Groups[1].Value
        $script:LookedUp.Add($CustomerId)
        if ($CustomerId -eq 'c-err') { throw 'Too many requests' }
        if ($Uri -match 'platforms-configurations') {
            return [pscustomobject]@{ configuredPlatforms = @(if ($CustomerId -ne 'c-empty') { [pscustomobject]@{ id = 'p1' } }) }
        }
        [pscustomobject]@{ platformDetails = [pscustomobject]@{ details = [pscustomobject]@{ TenantId = $script:TenantIdByCustomer[$CustomerId] } } }
    }

    . (Join-Path $RepoRoot 'Modules/CippExtensions/Public/Sherweb/Invoke-SherwebAutoMap.ps1')
}

Describe 'Invoke-SherwebAutoMap' {
    BeforeEach {
        $script:Added = [System.Collections.Generic.List[object]]::new()
        $script:LookedUp = [System.Collections.Generic.List[string]]::new()
        $script:Registered = 0
    }

    Context 'full run' {
        BeforeEach {
            $script:Result = Invoke-SherwebAutoMap -CIPPMapping @{}
            $script:ByTenant = @{}
            foreach ($Row in $script:Added) { $script:ByTenant[$Row.RowKey] = $Row }
        }

        It 'maps an exact customer name without a tenant ID lookup' {
            $script:ByTenant['t-name'].IntegrationId | Should -Be 'c-name'
            $script:LookedUp | Should -Not -Contain 'c-name'
        }

        It 'maps a differently named customer by tenant ID' {
            $script:ByTenant['t-id'].IntegrationId | Should -Be 'c-id'
            $script:ByTenant['t-id'].IntegrationName | Should -Be 'Renamed Ltd'
            $script:ByTenant['t-id'].PartitionKey | Should -Be 'SherwebMapping'
        }

        It 'resolves a shared customer name by tenant ID' {
            $script:ByTenant['t-dup'].IntegrationId | Should -Be 'c-dupB'
        }

        It 'skips a tenant ID held by two customers' {
            $script:ByTenant.ContainsKey('t-twin') | Should -BeFalse
            $script:Result | Should -Match 'Twin \(tenant ID on 2 customers\)'
        }

        It 'never touches existing mappings or their customers' {
            $script:ByTenant.ContainsKey('t-mapped') | Should -BeFalse
            $script:LookedUp | Should -Not -Contain 'c-mapped'
        }

        It 'reports the totals and failed lookups' {
            $script:Added.Count | Should -Be 3
            $script:Registered | Should -Be 1
            $script:Result | Should -Match '3 new tenant mapping\(s\) added, 4 tenant\(s\) mapped in total, 1 unmatched'
            $script:Result | Should -Match 'platform details of 1 Sherweb customer'
        }
    }

    Context 'name only' {
        It 'maps exact names and makes no tenant ID lookups' {
            $Result = Invoke-SherwebAutoMap -CIPPMapping @{} -NameOnly
            $script:Added.RowKey | Should -Be @('t-name')
            $script:LookedUp.Count | Should -Be 0
            $Result | Should -Match 'Duplicate \(name shared'
        }
    }
}
