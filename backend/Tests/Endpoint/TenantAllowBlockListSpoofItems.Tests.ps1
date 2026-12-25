BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue
    class HttpResponseContext { [int]$StatusCode; [object]$Body }
    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams) }
    function Get-Tenants { }
    function Get-CIPPDbItem { param($TenantFilter, $Type, [switch]$ByTenant, [switch]$CountsOnly) }
    function Get-CIPPReportPage { param($TenantFilter, [string[]]$Type, $PageSize, $ContinuationToken, $Report) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = $Exception.Exception.Message } }
    function Get-NormalizedError { param($Message) $Message }
    foreach ($Name in 'Get-CippBulkStatusCode', 'Get-CippErrorStatusCode', 'Add-CIPPDbItem', 'Set-CIPPDBCacheExoTenantAllowBlockListSpoofItems',
        'Invoke-ListTenantAllowBlockListSpoofItems', 'Invoke-AddTenantAllowBlockListSpoofItem',
        'Invoke-EditTenantAllowBlockListSpoofItem', 'Invoke-RemoveTenantAllowBlockListSpoofItem') {
        . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter "$Name.ps1" -File | Select-Object -First 1 -ExpandProperty FullName)
    }

    function New-Pair($Id, $User = 'news.example', $Infrastructure = 'mailer.example', $SpoofType = 'External', $Action = 'Allow') {
        [pscustomobject]@{ Identity = $Id; SpoofedUser = $User; SendingInfrastructure = $Infrastructure; SpoofType = $SpoofType; Action = $Action }
    }
    function New-CacheRows($Pairs) {
        [pscustomobject]@{ RowKey = 'ExoTenantAllowBlockListSpoofItems-Count' }
        foreach ($Pair in $Pairs) {
            [pscustomobject]@{ RowKey = "ExoTenantAllowBlockListSpoofItems-$($Pair.Identity)"; Data = ($Pair | ConvertTo-Json -Compress); Timestamp = '2026-12-01T00:00:00Z' }
        }
    }
    function New-Request($Endpoint, $Body, $Query = @{}) {
        [pscustomobject]@{ Params = @{ CIPPEndpoint = $Endpoint }; Headers = @{}; Body = [pscustomobject]$Body; Query = [pscustomobject]$Query }
    }
    function Invoke-List($Query) {
        Invoke-ListTenantAllowBlockListSpoofItems -Request (New-Request 'ListTenantAllowBlockListSpoofItems' @{} $Query) -TriggerMetadata $null
    }
    function Invoke-Add($Body) {
        $Merged = @{ tenantID = 'a.com'; SpoofedUser = 'news.example'; SendingInfrastructure = 'mailer.example'; SpoofType = 'External'; Action = 'Allow' }
        foreach ($Key in $Body.Keys) { $Merged[$Key] = $Body[$Key] }
        Invoke-AddTenantAllowBlockListSpoofItem -Request (New-Request 'AddTenantAllowBlockListSpoofItem' $Merged) -TriggerMetadata $null
    }
}

Describe 'Set-CIPPDBCacheExoTenantAllowBlockListSpoofItems' {
    It 'clears the previous rows after Exchange returns an empty list' {
        Mock Write-LogMessage { }
        Mock New-ExoRequest { @() }
        Mock Add-CIPPDbItem { }
        Set-CIPPDBCacheExoTenantAllowBlockListSpoofItems -TenantFilter 'a.com'
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter {
            $TenantFilter -eq 'a.com' -and $Type -eq 'ExoTenantAllowBlockListSpoofItems' -and
            $AddCount -and $ClearOnEmpty -and @($InputObject).Count -eq 0
        }
    }

    It 'keeps the previous rows when the Exchange read fails' {
        Mock Write-LogMessage { }
        Mock New-ExoRequest { throw 'Exchange unavailable' }
        Mock Add-CIPPDbItem { }
        Set-CIPPDBCacheExoTenantAllowBlockListSpoofItems -TenantFilter 'a.com'
        Should -Invoke Add-CIPPDbItem -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
    }

    It 'caches the spoofed sender with the rest of the pair' {
        Mock Write-LogMessage { }
        Mock New-ExoRequest { New-Pair 'id1' '*' '203.0.113.0/24' }
        Mock Add-CIPPDbItem { $script:Cached = $InputObject }
        Set-CIPPDBCacheExoTenantAllowBlockListSpoofItems -TenantFilter 'a.com'
        $script:Cached[0].SpoofedUser | Should -Be '*'
        $script:Cached[0].SendingInfrastructure | Should -Be '203.0.113.0/24'
        $script:Cached[0].Identity | Should -Be 'id1'
    }
}

Describe 'Invoke-ListTenantAllowBlockListSpoofItems' {
    BeforeEach {
        Mock New-ExoRequest { New-Pair 'id1'; [pscustomobject]@{ Success = $true } }
        Mock Get-CIPPDbItem { New-CacheRows (New-Pair 'id2' 'cached.example') }
        Mock Get-CIPPReportPage { [pscustomobject]@{ Results = @(& $Report 'a.com'); Metadata = @{} } }
    }

    It 'reads a single tenant live and returns the pairs only' {
        $Response = Invoke-List @{ tenantFilter = 'a.com' }
        $Response.StatusCode | Should -Be 200
        @($Response.Body).Count | Should -Be 1
        $Response.Body[0].SpoofedUser | Should -Be 'news.example'
        $Response.Body[0].Tenant | Should -Be 'a.com'
        Should -Invoke Get-CIPPDbItem -Times 0 -Exactly
    }

    It 'reads the cache with the same fields when UseReportDB is set' {
        $Response = Invoke-List @{ tenantFilter = 'a.com'; UseReportDB = 'true' }
        $Response.StatusCode | Should -Be 200
        $Response.Body[0].SpoofedUser | Should -Be 'cached.example'
        $Response.Body[0].Tenant | Should -Be 'a.com'
        $Response.Body[0].CacheTimestamp | Should -Not -BeNullOrEmpty
        Should -Invoke New-ExoRequest -Times 0 -Exactly
    }

    It 'returns an empty list for a collected tenant with no pairs<Mode>' -ForEach @(
        @{ Mode = ''; Extra = @{} }
        @{ Mode = ' (paged)'; Extra = @{ manualPagination = 'true' } }
    ) {
        Mock Get-CIPPDbItem { New-CacheRows @() }
        $Response = Invoke-List (@{ tenantFilter = 'a.com'; UseReportDB = 'true' } + $Extra)
        $Response.StatusCode | Should -Be 200
        $Rows = if ($Extra.Count) { $Response.Body.Results } else { $Response.Body }
        @($Rows).Count | Should -Be 0
    }

    It 'returns 404 for a tenant that was never collected<Mode>' -ForEach @(
        @{ Mode = ''; Extra = @{} }
        @{ Mode = ' (paged)'; Extra = @{ manualPagination = 'true' } }
    ) {
        Mock Get-CIPPDbItem { }
        $Response = Invoke-List (@{ tenantFilter = 'a.com'; UseReportDB = 'true' } + $Extra)
        $Response.StatusCode | Should -Be 404
        $Response.Body.Results | Should -BeLike '*Sync the report data first*'
    }

    It 'reads All Tenants from the cache and stamps each row with its tenant' {
        Mock Get-CIPPDbItem {
            $ByTenant = [ordered]@{}
            foreach ($Tenant in 'a.com', 'b.com') { $ByTenant[$Tenant] = @(New-CacheRows (New-Pair "id-$Tenant") | Where-Object Data) }
            $ByTenant
        }
        $Response = Invoke-List @{ tenantFilter = 'AllTenants' }
        $Response.StatusCode | Should -Be 200
        @($Response.Body).Tenant | Should -Be @('a.com', 'b.com')
        Should -Invoke New-ExoRequest -Times 0 -Exactly
    }

    It 'pages the spoof pair cache' {
        $Response = Invoke-List @{ tenantFilter = 'AllTenants'; manualPagination = 'true'; PageSize = '500'; nextLink = 'token' }
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results[0].SpoofedUser | Should -Be 'cached.example'
        Should -Invoke Get-CIPPReportPage -Times 1 -Exactly -ParameterFilter {
            ($Type -join ',') -eq 'ExoTenantAllowBlockListSpoofItems' -and $PageSize -eq 500 -and $ContinuationToken -eq 'token'
        }
    }
}

Describe 'Invoke-AddTenantAllowBlockListSpoofItem' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock New-ExoRequest { }
        Mock Get-Tenants { [pscustomobject]@{ defaultDomainName = 'a.com' }, [pscustomobject]@{ defaultDomainName = 'b.com' } }
    }

    It 'refuses <Case> before calling Exchange' -ForEach @(
        @{ Case = 'a request without a tenant'; Body = @{ tenantID = $null }; Text = '*tenant*' }
        @{ Case = 'a blank spoofed sender'; Body = @{ SpoofedUser = '  ' }; Text = '*spoofed sender*' }
        @{ Case = 'a missing sending infrastructure'; Body = @{ SendingInfrastructure = $null }; Text = '*sending infrastructure*' }
        @{ Case = 'a wildcard on both sides'; Body = @{ SpoofedUser = '*'; SendingInfrastructure = '*' }; Text = '*not for both*' }
        @{ Case = 'an IP address without /24'; Body = @{ SendingInfrastructure = '203.0.113.5' }; Text = '*/24*' }
        @{ Case = 'an IP address with another mask'; Body = @{ SendingInfrastructure = '203.0.113.5/32' }; Text = '*/24*' }
        @{ Case = 'an unknown spoof type'; Body = @{ SpoofType = 'Both' }; Text = '*internal or external*' }
        @{ Case = 'an unknown action'; Body = @{ Action = 'Audit' }; Text = '*allowed or blocked*' }
    ) {
        $Response = Invoke-Add $Body
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -BeLike $Text
        Should -Invoke New-ExoRequest -Times 0 -Exactly
    }

    It 'accepts <Infrastructure> as the sending infrastructure' -ForEach @(
        @{ Infrastructure = '203.0.113.0/24' }
        @{ Infrastructure = '*' }
        @{ Infrastructure = 'mail.partner.example' }
    ) {
        (Invoke-Add @{ SendingInfrastructure = $Infrastructure }).StatusCode | Should -Be 200
    }

    It 'adds the pair with every part to each selected tenant' {
        $Response = Invoke-Add @{ tenantID = @(@{ value = 'a.com'; label = 'A' }, @{ value = 'b.com'; label = 'B' }); SpoofedUser = ' news.example '; Action = 'Block' }
        $Response.StatusCode | Should -Be 200
        @($Response.Body.Results.state) | Should -Be @('success', 'success')
        foreach ($Domain in 'a.com', 'b.com') {
            Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter {
                $cmdlet -eq 'New-TenantAllowBlockListSpoofItems' -and $tenantid -eq $Domain -and
                $cmdParams.Identity -eq 'default' -and $cmdParams.Action -eq 'Block' -and $cmdParams.SpoofedUser -eq 'news.example' -and
                $cmdParams.SendingInfrastructure -eq 'mailer.example' -and $cmdParams.SpoofType -eq 'External'
            }
        }
    }

    It 'adds to every tenant for All Tenants' {
        @((Invoke-Add @{ tenantID = @(@{ value = 'AllTenants' }) }).Body.Results).Count | Should -Be 2
        Should -Invoke New-ExoRequest -Times 2 -Exactly -ParameterFilter { $cmdlet -eq 'New-TenantAllowBlockListSpoofItems' }
    }

    It 'leaves a pair the tenant already has as <ListedAs>, reporting <State>' -ForEach @(
        @{ ListedAs = 'Allow'; State = 'success' }
        @{ ListedAs = 'Block'; State = 'warning' }
    ) {
        Mock New-ExoRequest { New-Pair 'id1' 'NEWS.example' -Action $ListedAs } -ParameterFilter { $cmdlet -eq 'Get-TenantAllowBlockListSpoofItems' }
        $Response = Invoke-Add @{}
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results[0].state | Should -Be $State
        Should -Invoke New-ExoRequest -Times 0 -Exactly -ParameterFilter { $cmdlet -eq 'New-TenantAllowBlockListSpoofItems' }
    }

    It 'adds the internal pair when only the external one exists' {
        Mock New-ExoRequest { New-Pair 'id1' } -ParameterFilter { $cmdlet -eq 'Get-TenantAllowBlockListSpoofItems' }
        $null = Invoke-Add @{ SpoofType = 'Internal' }
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'New-TenantAllowBlockListSpoofItems' -and $cmdParams.SpoofType -eq 'Internal' }
    }

    It 'reports a partial failure as 207 and keeps going' {
        Mock New-ExoRequest { throw 'Exchange said no' } -ParameterFilter { $cmdlet -eq 'New-TenantAllowBlockListSpoofItems' -and $tenantid -eq 'a.com' }
        $Response = Invoke-Add @{ tenantID = @('a.com', 'b.com') }
        $Response.StatusCode | Should -Be 207
        @($Response.Body.Results.state) | Should -Be @('error', 'success')
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' -and $tenant -eq 'a.com' }
    }
}

Describe 'Invoke-<Verb>TenantAllowBlockListSpoofItem' -ForEach @(
    @{ Verb = 'Edit'; Cmdlet = 'Set-TenantAllowBlockListSpoofItems'; Body = @{ Action = 'Block' } }
    @{ Verb = 'Remove'; Cmdlet = 'Remove-TenantAllowBlockListSpoofItems'; Body = @{} }
) {
    BeforeAll {
        function Invoke-Change($Overrides) {
            $Merged = @{ tenantFilter = 'a.com'; Identity = 'id1'; SpoofedUser = 'news.example'; SendingInfrastructure = 'mailer.example' }
            foreach ($Key in $Body.Keys) { $Merged[$Key] = $Body[$Key] }
            foreach ($Key in $Overrides.Keys) { $Merged[$Key] = $Overrides[$Key] }
            & "Invoke-$($Verb)TenantAllowBlockListSpoofItem" -Request (New-Request "$($Verb)TenantAllowBlockListSpoofItem" $Merged) -TriggerMetadata $null
        }
    }
    BeforeEach {
        Mock Write-LogMessage { }
        Mock New-ExoRequest { }
    }

    It 'sends the pair identity to Exchange and names the pair in the result' {
        $Response = Invoke-Change @{}
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -BeLike '*news.example sent by mailer.example*'
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter {
            $cmdlet -eq $Cmdlet -and $tenantid -eq 'a.com' -and $cmdParams.Identity -eq 'default' -and
            ($cmdParams.Ids -join ',') -eq 'id1' -and $cmdParams.Action -eq $Body.Action
        }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' }
    }

    It 'refuses a request without the pair identity' {
        (Invoke-Change @{ Identity = $null }).StatusCode | Should -Be 400
        Should -Invoke New-ExoRequest -Times 0 -Exactly
    }

    It 'returns 500 when Exchange refuses' {
        Mock New-ExoRequest { throw 'Exchange said no' }
        $Response = Invoke-Change @{}
        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike 'Failed to*Exchange said no'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
    }
}

Describe 'Invoke-EditTenantAllowBlockListSpoofItem' {
    It 'refuses an action that is not Allow or Block' {
        Mock New-ExoRequest { }
        $Response = Invoke-EditTenantAllowBlockListSpoofItem -Request (New-Request 'EditTenantAllowBlockListSpoofItem' @{ tenantFilter = 'a.com'; Identity = 'id1'; Action = 'Audit' }) -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        Should -Invoke New-ExoRequest -Times 0 -Exactly
    }
}
