BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext { [int]$StatusCode; [object]$Body }
    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams) }
    function Get-Tenants { }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = $Exception.Exception.Message } }
    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Get-CippBulkStatusCode.ps1' -File | Select-Object -First 1 -ExpandProperty FullName)
    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-AddTenantAllowBlockList.ps1' -File | Select-Object -First 1 -ExpandProperty FullName)

    function Invoke-Endpoint($Body) {
        $Defaults = @{ tenantID = 'a.com'; entries = 'one.com, two.com'; listType = 'Sender'; listMethod = 'Block'; notes = 'n' }
        foreach ($Key in $Body.Keys) { $Defaults[$Key] = $Body[$Key] }
        Invoke-AddTenantAllowBlockList -Request ([pscustomobject]@{ Params = @{ CIPPEndpoint = 'AddTenantAllowBlockList' }; Headers = @{}; Body = [pscustomobject]$Defaults }) -TriggerMetadata $null
    }
}

Describe 'Invoke-AddTenantAllowBlockList' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock New-ExoRequest { }
        Mock New-ExoRequest { @() } -ParameterFilter { $cmdlet -eq 'Get-TenantAllowBlockListItems' }
    }

    It 'refuses <Case>' -ForEach @(
        @{ Case = 'a list method that is not Allow or Block'; Body = @{ listMethod = 'Entries' } }
        @{ Case = 'a request without entries'; Body = @{ entries = ' , ; ' } }
    ) {
        (Invoke-Endpoint $Body).StatusCode | Should -Be 400
        Should -Invoke New-ExoRequest -Times 0 -Exactly
    }

    It 'adds every entry when the tenant has none of them' {
        $Response = Invoke-Endpoint @{ entries = 'one.com; two.com, ONE.com'; NoExpiration = $true }
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results[0].state | Should -Be 'success'
        $Response.Body.Keys | Should -Be @('Results')
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter {
            $cmdlet -eq 'New-TenantAllowBlockListItems' -and $tenantid -eq 'a.com' -and
            ($cmdParams.Entries -join '|') -eq 'one.com|two.com' -and
            $cmdParams.ListType -eq 'Sender' -and $cmdParams.Block -eq $true -and $cmdParams.NoExpiration -eq $true
        }
    }

    It 'keeps each entry of an array whole and passes the allow expiry on' {
        $null = Invoke-Endpoint @{ entries = @('contoso.com/a,b', ' two.com '); listType = 'Url'; listMethod = 'Allow'; RemoveAfter = $true }
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter {
            $cmdlet -eq 'New-TenantAllowBlockListItems' -and ($cmdParams.Entries -join '|') -eq 'contoso.com/a,b|two.com' -and
            $cmdParams.Allow -eq $true -and $cmdParams.RemoveAfter -eq 45 -and -not $cmdParams.ContainsKey('Block')
        }
    }

    It 'accepts tenants as selector objects' {
        $Response = Invoke-Endpoint @{ tenantID = @(@{ value = 'a.com'; label = 'A' }, @{ value = 'b.com'; label = 'B' }) }
        @($Response.Body.Results).Count | Should -Be 2
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'New-TenantAllowBlockListItems' -and $tenantid -eq 'b.com' }
    }

    It 'sends only the entries the tenant does not have yet' {
        Mock New-ExoRequest { [pscustomobject]@{ Value = 'ONE.com'; Action = 'Block' } } -ParameterFilter { $cmdlet -eq 'Get-TenantAllowBlockListItems' }
        $Response = Invoke-Endpoint @{}
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results[0].state | Should -Be 'success'
        $Response.Body.Results[0].resultText | Should -BeLike 'Added two.com*Already on*one.com*'
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'New-TenantAllowBlockListItems' -and ($cmdParams.Entries -join '|') -eq 'two.com' }
    }

    It 'sends nothing and still succeeds when every entry is already there' {
        Mock New-ExoRequest { [pscustomobject]@{ Value = 'one.com'; Action = 'Block' }, [pscustomobject]@{ Value = 'two.com'; Action = 'Block' } } -ParameterFilter { $cmdlet -eq 'Get-TenantAllowBlockListItems' }
        $Response = Invoke-Endpoint @{}
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results[0].state | Should -Be 'success'
        Should -Invoke New-ExoRequest -Times 0 -Exactly -ParameterFilter { $cmdlet -eq 'New-TenantAllowBlockListItems' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $tenant -eq 'a.com' -and $sev -eq 'Info' }
    }

    It 'leaves an entry with the opposite action alone and reports it as a warning' {
        Mock New-ExoRequest { [pscustomobject]@{ Value = 'one.com'; Action = 'Allow' } } -ParameterFilter { $cmdlet -eq 'Get-TenantAllowBlockListItems' }
        $Response = Invoke-Endpoint @{}
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results[0].state | Should -Be 'warning'
        $Response.Body.Results[0].resultText | Should -BeLike '*Not added for a.com*one.com*'
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'New-TenantAllowBlockListItems' -and ($cmdParams.Entries -join '|') -eq 'two.com' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' }
    }

    It 'filters each tenant against its own list' {
        Mock New-ExoRequest { [pscustomobject]@{ Value = 'one.com'; Action = 'Block' } } -ParameterFilter { $cmdlet -eq 'Get-TenantAllowBlockListItems' -and $tenantid -eq 'a.com' }
        $Response = Invoke-Endpoint @{ tenantID = @('a.com', 'b.com') }
        $Response.StatusCode | Should -Be 200
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'New-TenantAllowBlockListItems' -and $tenantid -eq 'a.com' -and ($cmdParams.Entries -join '|') -eq 'two.com' }
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'New-TenantAllowBlockListItems' -and $tenantid -eq 'b.com' -and ($cmdParams.Entries -join '|') -eq 'one.com|two.com' }
    }

    It 'fails a tenant whose list cannot be read, without adding anything there, and carries on' {
        Mock New-ExoRequest { throw 'Exchange said no' } -ParameterFilter { $cmdlet -eq 'Get-TenantAllowBlockListItems' -and $tenantid -eq 'a.com' }
        $Response = Invoke-Endpoint @{ tenantID = @('a.com', 'b.com') }
        $Response.StatusCode | Should -Be 207
        @($Response.Body.Results).state | Should -Be @('error', 'success')
        $Response.Body.Results[0].resultText | Should -BeLike '*a.com*Exchange said no*'
        Should -Invoke New-ExoRequest -Times 0 -Exactly -ParameterFilter { $cmdlet -eq 'New-TenantAllowBlockListItems' -and $tenantid -eq 'a.com' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $tenant -eq 'a.com' -and $sev -eq 'Error' }
    }

    It 'returns 500 when every tenant fails' {
        Mock New-ExoRequest { throw 'Exchange said no' } -ParameterFilter { $cmdlet -eq 'New-TenantAllowBlockListItems' }
        (Invoke-Endpoint @{}).StatusCode | Should -Be 500
    }

    It 'expands All Tenants' {
        Mock Get-Tenants { @([pscustomobject]@{ defaultDomainName = 'a.com' }, [pscustomobject]@{ defaultDomainName = 'b.com' }) }
        $Response = Invoke-Endpoint @{ tenantID = @{ value = 'AllTenants' } }
        @($Response.Body.Results).Count | Should -Be 2
    }
}
