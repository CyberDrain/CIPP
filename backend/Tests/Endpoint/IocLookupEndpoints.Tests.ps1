[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'New-Request only builds an in-memory request object for the tests.')]
param()

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext { [int]$StatusCode; [object]$Body; [string]$ContentType; [object]$Headers }
    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    function Get-CIPPTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter, $Property) }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Remove-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Get-Tenants { param($TenantFilter, [switch]$IncludeErrors) }
    function Get-CippReportTenantName { param($TenantFilter, $BrandingPresetId) 'Contoso Ltd' }
    function Get-CippReportDateFormat { 'D MMMM YYYY' }
    function Build-CippIocLookupReportTree { param($Data) }
    function ConvertTo-CippReportPdf { param($Blocks, $Variables, $TenantName, $TenantFilter, $ReportName) }
    function ConvertTo-CippReportFileName { param($Name, $Extension) "$Name.$Extension" }
    function Get-CIPPTenantLookup { param($Tenants) $Map = @{}; foreach ($Tenant in $Tenants) { $Map[[string]$Tenant.customerId] = $Tenant; $Map[[string]$Tenant.defaultDomainName] = $Tenant }; $Map }
    function Start-CIPPOrchestrator { param($InputObject) }
    function Write-LogMessage { param($message, $API, $headers, $tenant, $sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = $Exception.Exception.Message } }
    foreach ($Name in 'Invoke-ExecIocLookup', 'Invoke-ListIocLookups', 'Invoke-ExecGetIocLookupReportPdf', 'Get-CippIocIndicatorSummary') {
        . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter "$Name.ps1" | Select-Object -First 1).FullName
    }

    function New-Request {
        param($Query = @{}, $Body = $null)
        [pscustomobject]@{ Params = [pscustomobject]@{ CIPPEndpoint = 'IocLookup' }; Headers = $null; Query = [pscustomobject]$Query; Body = $Body }
    }
    $script:Id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
}

Describe 'Invoke-ExecIocLookup' {
    BeforeEach {
        $script:Saved = [System.Collections.Generic.List[object]]::new()
        $script:Started = $null
        $script:Stored = { }
        Mock Get-Tenants {
            [pscustomobject]@{ customerId = 'g1'; defaultDomainName = 'contoso.com' }
            [pscustomobject]@{ customerId = 'g2'; defaultDomainName = 'fabrikam.com' }
        }
        Mock Get-CIPPAzDataTableEntity { & $script:Stored $TableName $Filter }
        Mock Add-CIPPAzDataTableEntity { foreach ($Row in @($Entity)) { $script:Saved.Add($Row) } }
        Mock Remove-CIPPAzDataTableEntity { }
        Mock Start-CIPPOrchestrator { $script:Started = $InputObject }
        Mock Write-LogMessage { }
        $script:Start = {
            param($Indicators, $Tenants = @([pscustomobject]@{ value = 'AllTenants' }), $Days = 7)
            Invoke-ExecIocLookup -Request (New-Request -Body ([pscustomobject]@{ Action = 'Start'; Name = 'Thread 20 Dec'; Indicators = $Indicators; Tenants = $Tenants; Days = $Days })) -TriggerMetadata $null
        }
    }

    It 'tells an address, a range, an application id and a user agent apart, and reads addresses written so they cannot be clicked' {
        $Response = & $script:Start @('47.74.8.171', ' 192.34.22[.]4 ', '102.206.48.0/22', '04B07795-8DDB-461A-BBEE-02F9E1BF7B46', 'Python-urllib/3.6', '2A04:4E41:3407:528::A65F:7528', '47.74.8.171', [pscustomobject]@{ value = '118.179.136.122' })

        $Response.StatusCode | Should -Be 200
        $Lookup = $script:Saved.Where({ $_.PartitionKey -eq 'Lookup' })[0]
        $Indicators = @($Lookup.Indicators | ConvertFrom-Json)
        @($Indicators | ForEach-Object { "$($_.Type) $($_.Value)" }) | Should -Be @(
            'IP 47.74.8.171', 'IP 192.34.22.4', 'Range 102.206.48.0/22', 'AppId 04b07795-8ddb-461a-bbee-02f9e1bf7b46', 'UserAgent Python-urllib/3.6', 'IP 2a04:4e41:3407:528::a65f:7528', 'IP 118.179.136.122'
        )
        $Lookup.Name | Should -Be 'Thread 20 Dec'
        $Lookup.Days | Should -Be 7
    }

    It 'reads <Entry> as <Expected>' -ForEach @(
        @{ Entry = '- 192.34.22[.]4'; Expected = '192.34.22.4' }
        @{ Entry = '* **47.74.8.171**,'; Expected = '47.74.8.171' }
        @{ Entry = '3. `102.206.48.0/22`'; Expected = '102.206.48.0/22' }
        @{ Entry = 'User-Agent: "Python-urllib/3.6"'; Expected = 'Python-urllib/3.6' }
        @{ Entry = "$([char]0x2022) App ID: 04B07795-8DDB-461A-BBEE-02F9E1BF7B46."; Expected = '04b07795-8ddb-461a-bbee-02f9e1bf7b46' }
        @{ Entry = 'python_requests/2.31'; Expected = 'python_requests/2.31' }
        @{ Entry = '- AppName: Foxit'; Expected = 'Foxit' }
        @{ Entry = 'UserName: zz'; Expected = 'zz' }
    ) {
        $null = & $script:Start @($Entry)

        @(($script:Saved.Where({ $_.PartitionKey -eq 'Lookup' })[0].Indicators | ConvertFrom-Json).Value) | Should -Be @($Expected)
    }

    It 'leaves out <Entry> and says so' -ForEach @(
        @{ Entry = '10.0.0.0/8' }
        @{ Entry = '102.206.48.7/22' }
        @{ Entry = 'ab' }
        @{ Entry = 'AppName: F' }
        @{ Entry = 'UserName: z' }
    ) {
        $Response = & $script:Start @('47.74.8.171', $Entry)

        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -BeLike "*Left out: $Entry*"
        @($script:Saved.Where({ $_.PartitionKey -eq 'Lookup' })[0].Indicators | ConvertFrom-Json).Count | Should -Be 1
    }

    It 'queues one search per tenant for All Tenants, keyed by the tenant id' {
        $null = & $script:Start @('47.74.8.171')

        @($script:Saved.Where({ $_.RowKey -like 'T|*' }).RowKey) | Should -Be @('T|g1', 'T|g2')
        @($script:Saved.Where({ $_.RowKey -like 'T|*' }).Status | Select-Object -Unique) | Should -Be @('Queued')
        @($script:Started.Batch.FunctionName | Select-Object -Unique) | Should -Be @('IocLookupTenant')
        @($script:Started.Batch.TenantFilter) | Should -Be @('contoso.com', 'fabrikam.com')
        @($script:Started.Batch.customerId) | Should -Be @('g1', 'g2')
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' -and $tenant -eq 'Global' }
    }

    It 'searches only the chosen tenants the caller may see, picked by id or domain' {
        $null = & $script:Start @('47.74.8.171') @([pscustomobject]@{ value = 'g2' }, 'contoso.com', 'someone-elses.com')

        @($script:Started.Batch.customerId | Sort-Object) | Should -Be @('g1', 'g2')
    }

    It 'refuses <Name> with 400 and starts nothing' -ForEach @(
        @{ Name = 'no indicators'; Indicators = @(' ', ''); Tenants = @('AllTenants') }
        @{ Name = 'only unusable indicators'; Indicators = @('10.0.0.0/8'); Tenants = @('AllTenants') }
        @{ Name = 'no tenants'; Indicators = @('47.74.8.171'); Tenants = @() }
        @{ Name = 'a tenant the caller cannot see'; Indicators = @('47.74.8.171'); Tenants = @('someone-elses.com') }
        @{ Name = 'more than 500 indicators'; Indicators = @(1..501 | ForEach-Object { "198.51.$([int][math]::Floor($_ / 250)).$($_ % 250)" }); Tenants = @('AllTenants') }
    ) {
        $Response = & $script:Start $Indicators $Tenants

        $Response.StatusCode | Should -Be 400
        Should -Invoke Start-CIPPOrchestrator -Times 0 -Exactly
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' }
    }

    It 'searches 7 days when the period is missing or out of range' -ForEach 0, 45 {
        $null = & $script:Start @('47.74.8.171') @('AllTenants') $_

        $script:Saved.Where({ $_.PartitionKey -eq 'Lookup' })[0].Days | Should -Be 7
    }

    It 'searches again with the indicators, tenants and period of an earlier lookup, as a new lookup' {
        $script:Stored = {
            param($TableName, $Filter)
            if ($TableName -eq 'IocLookups') { [pscustomobject]@{ RowKey = $script:Id; Name = 'MSPbots'; Days = 14; Indicators = '[{"Type":"IP","Value":"192.34.22.4"},{"Type":"UserAgent","Value":"Python-urllib/3.6"}]' } }
            else { [pscustomobject]@{ RowKey = 'T|g2'; Tenant = 'g2' }; [pscustomobject]@{ RowKey = 'T|gone'; Tenant = 'gone' } }
        }
        $Response = Invoke-ExecIocLookup -Request (New-Request -Body ([pscustomobject]@{ Action = 'Rerun'; Id = $script:Id })) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 200
        $Lookup = $script:Saved.Where({ $_.PartitionKey -eq 'Lookup' })[0]
        $Lookup.RowKey | Should -Not -Be $script:Id
        $Lookup.Name | Should -Be 'MSPbots'
        $Lookup.Days | Should -Be 14
        @(($Lookup.Indicators | ConvertFrom-Json).Value) | Should -Be @('192.34.22.4', 'Python-urllib/3.6')
        @($script:Started.Batch.customerId) | Should -Be @('g2')
    }

    It 'answers 404 for a lookup that is gone, when searching again or deleting' -ForEach 'Rerun', 'Delete' {
        $Response = Invoke-ExecIocLookup -Request (New-Request -Body ([pscustomobject]@{ Action = $_; Id = $script:Id })) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 404
        Should -Invoke Start-CIPPOrchestrator -Times 0 -Exactly
    }

    It 'deletes a lookup with its matches and logs it' {
        $script:Stored = {
            param($TableName, $Filter)
            if ($TableName -eq 'IocLookups') { [pscustomobject]@{ PartitionKey = 'Lookup'; RowKey = $script:Id; Name = 'MSPbots' } }
            else { [pscustomobject]@{ PartitionKey = $script:Id; RowKey = 'T|g1' }; [pscustomobject]@{ PartitionKey = $script:Id; RowKey = 'M|g1|00000' } }
        }
        $Response = Invoke-ExecIocLookup -Request (New-Request -Body ([pscustomobject]@{ Action = 'Delete'; Id = $script:Id })) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 200
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $TableName -eq 'IocLookupResults' -and @($Entity).Count -eq 2 }
        Should -Invoke Remove-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $TableName -eq 'IocLookups' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' }
    }

    It 'refuses an unknown action and an id that is not one' {
        (Invoke-ExecIocLookup -Request (New-Request -Body ([pscustomobject]@{ Action = 'Explode' })) -TriggerMetadata $null).StatusCode | Should -Be 400
        (Invoke-ExecIocLookup -Request (New-Request -Body ([pscustomobject]@{ Action = 'Delete'; Id = "x' or 1 eq 1" })) -TriggerMetadata $null).StatusCode | Should -Be 400
    }

    It 'returns 500 and logs an error when storage fails' {
        Mock Add-CIPPAzDataTableEntity { throw 'table unavailable' }
        $Response = & $script:Start @('47.74.8.171')

        $Response.StatusCode | Should -Be 500
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
    }
}

Describe 'Invoke-ListIocLookups' {
    BeforeEach {
        Mock Get-Tenants { [pscustomobject]@{ customerId = 'g1'; defaultDomainName = 'contoso.com' }; [pscustomobject]@{ customerId = 'g2'; defaultDomainName = 'fabrikam.com' } }
        $script:TenantRows = @(
            [pscustomobject]@{ RowKey = 'T|g1'; Tenant = 'g1'; Status = 'Done'; Matches = 3; Notes = ''; FinishedAt = '2026-12-28T09:05:00Z'; Level = 'Activity found'; Finding = '1 account had activity.'; AccountsReached = 1; Checks = '[{"Check":"SignIns","Status":"Done","Note":""}]' }
            [pscustomobject]@{ RowKey = 'T|g2'; Tenant = 'g2'; Status = 'Running'; Matches = 0 }
            [pscustomobject]@{ RowKey = 'T|other'; Tenant = 'other'; Status = 'Done'; Matches = 40 }
        )
        Mock Get-CIPPAzDataTableEntity {
            if ($TableName -eq 'IocLookups') { return [pscustomobject]@{ RowKey = $script:Id; Name = 'MSPbots'; Days = 7; Indicators = '[{"Type":"IP","Value":"192.34.22.4"},{"Type":"UserAgent","Value":"Python-urllib/3.6"}]'; StartDate = '2026-12-21T09:00:00Z'; EndDate = '2026-12-28T09:00:00Z'; CreatedAt = '2026-12-28T09:00:00Z'; RequestedBy = 'tech@msp.com' } }
            if ($Filter -like "*RowKey ge 'T|'*") { return $script:TenantRows }
            [pscustomobject]@{ RowKey = 'M|g1|00000'; Tenant = 'g1'; Time = '2026-12-25T03:46:00Z'; Indicator = '192.34.22.4'; Source = 'App sign-in'; Account = 'MSPbots'; Address = '192.34.22.4'; Result = 'Succeeded' }
            [pscustomobject]@{ RowKey = 'M|other|00000'; Tenant = 'other'; Time = '2026-12-25T03:46:00Z'; Indicator = '192.34.22.4'; Account = 'not yours' }
        }
    }

    It 'lists each lookup with its progress and matches, counting only tenants the caller may see' {
        $Response = Invoke-ListIocLookups -Request (New-Request) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 200
        $Lookup = @($Response.Body)[0]
        $Lookup.Id | Should -Be $script:Id
        $Lookup.Status | Should -Be 'Searching, 1 of 2 tenants done'
        $Lookup.Matches | Should -Be 3
        $Lookup.Outcome | Should -Be 'Found in 1 tenant'
        $Lookup.TenantsAffected | Should -Be 1
        $Lookup.TenantsSearched | Should -Be 2
        $Lookup.IndicatorCount | Should -Be 2
        $Lookup.LookedFor | Should -Be '1 IP address, 1 user agent'
        $Lookup.Indicators | Should -Be @('192.34.22.4', 'Python-urllib/3.6')
        $Lookup.StartedDateTime | Should -Be '2026-12-28T09:00:00Z'
    }

    It 'reports <Expected> when the tenants ended <States>' -ForEach @(
        @{ States = 'Done, Done'; Expected = 'Finished' }
        @{ States = 'Done, Failed'; Expected = 'Finished, 1 of 2 tenants failed' }
    ) {
        $Each = $States -split ', '
        $script:TenantRows = @([pscustomobject]@{ Tenant = 'g1'; Status = $Each[0]; Matches = 0 }, [pscustomobject]@{ Tenant = 'g2'; Status = $Each[1]; Matches = 0 })

        @((Invoke-ListIocLookups -Request (New-Request) -TriggerMetadata $null).Body)[0].Status | Should -Be $Expected
    }

    It 'lists the matches of a lookup by tenant name, without those of other tenants' {
        $Response = Invoke-ListIocLookups -Request (New-Request -Query @{ Id = $script:Id }) -TriggerMetadata $null

        @($Response.Body).Count | Should -Be 1
        @($Response.Body)[0].Tenant | Should -Be 'contoso.com'
        @($Response.Body)[0].Account | Should -Be 'MSPbots'
        @($Response.Body)[0].EventDateTime | Should -Be '2026-12-25T03:46:00Z'
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Filter -eq "PartitionKey eq '$($script:Id)' and RowKey ge 'M|' and RowKey lt 'M|~'" }
    }

    It 'says nothing was found when no tenant has a match, and that it is still looking while tenants are queued' {
        $script:TenantRows = @([pscustomobject]@{ RowKey = 'T|g1'; Tenant = 'g1'; Status = 'Done'; Matches = 0 }, [pscustomobject]@{ RowKey = 'T|g2'; Tenant = 'g2'; Status = 'Done'; Matches = 0 })
        @((Invoke-ListIocLookups -Request (New-Request) -TriggerMetadata $null).Body)[0].Outcome | Should -Be 'Nothing found'
        $script:TenantRows[1].Status = 'Queued'
        @((Invoke-ListIocLookups -Request (New-Request) -TriggerMetadata $null).Body)[0].Outcome | Should -Be 'Nothing found so far'
    }

    It 'lists the tenants searched with their status and notes' {
        $Response = Invoke-ListIocLookups -Request (New-Request -Query @{ Id = $script:Id; View = 'Tenants' }) -TriggerMetadata $null

        @($Response.Body.Tenant) | Should -Be @('contoso.com', 'fabrikam.com')
        @($Response.Body.Status) | Should -Be @('Done', 'Running')
        @($Response.Body)[0].FinishedDateTime | Should -Be '2026-12-28T09:05:00Z'
        @($Response.Body)[0].Finding | Should -Be '1 account had activity.'
        @($Response.Body)[0].AccountsReached | Should -Be 1
        @($Response.Body)[0].Checks[0].Check | Should -Be 'SignIns'
        @(@($Response.Body)[1].Checks).Count | Should -Be 0
    }

    It 'refuses an id that is not one, and returns 500 when storage fails' {
        (Invoke-ListIocLookups -Request (New-Request -Query @{ Id = "x' or 1 eq 1" }) -TriggerMetadata $null).StatusCode | Should -Be 400
        Mock Get-CIPPAzDataTableEntity { throw 'table unavailable' }
        (Invoke-ListIocLookups -Request (New-Request) -TriggerMetadata $null).StatusCode | Should -Be 500
    }
}

Describe 'Invoke-ExecGetIocLookupReportPdf' {
    BeforeEach {
        $script:Tree = $null
        Mock Get-Tenants { if ($TenantFilter -eq 'contoso.com') { [pscustomobject]@{ customerId = 'g1'; defaultDomainName = 'contoso.com' } } }
        Mock Get-CIPPAzDataTableEntity {
            if ($TableName -eq 'IocLookups') { return [pscustomobject]@{ RowKey = $script:Id; Name = 'MSPbots'; Indicators = '[{"Type":"IP","Value":"192.34.22.4"}]'; StartDate = '2026-12-21T09:00:00Z'; EndDate = '2026-12-28T09:00:00Z' } }
            if ($Filter -like "*RowKey eq 'T|g1'*") { return [pscustomobject]@{ Tenant = 'g1'; Level = 'Activity found'; AccountsReached = 1; Checks = '[{"Check":"SignIns","Status":"Done"}]' } }
            [pscustomobject]@{ Time = '2026-12-24T03:46:00Z'; Operation = 'Signed in' }
            [pscustomobject]@{ Time = '2026-12-26T03:46:00Z'; Operation = 'New-InboxRule' }
        }
        Mock Build-CippIocLookupReportTree { $script:Tree = $Data; @{ Blocks = @(1); Variables = @{} } }
        Mock ConvertTo-CippReportPdf { [byte[]](37, 80, 68, 70) }
        Mock Write-LogMessage { }
    }

    It 'renders one tenant of a lookup, newest event first, reading only that tenant' {
        $Response = Invoke-ExecGetIocLookupReportPdf -Request (New-Request -Query @{ Id = $script:Id; tenantFilter = 'contoso.com' }) -TriggerMetadata $null

        $Response.StatusCode | Should -Be 200
        $script:Tree.TenantName | Should -Be 'Contoso Ltd'
        $script:Tree.Lookup.LookedFor | Should -Be '1 IP address'
        $script:Tree.State.Level | Should -Be 'Activity found'
        $script:Tree.State.Checks[0].Check | Should -Be 'SignIns'
        @($script:Tree.Events.Operation) | Should -Be @('New-InboxRule', 'Signed in')
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $Filter -eq "PartitionKey eq '$($script:Id)' and RowKey ge 'M|g1|' and RowKey lt 'M|g1|~'" }
    }

    It 'answers 404 for a tenant the caller cannot see or that was not searched' {
        (Invoke-ExecGetIocLookupReportPdf -Request (New-Request -Query @{ Id = $script:Id; tenantFilter = 'other.com' }) -TriggerMetadata $null).StatusCode | Should -Be 404
        Should -Invoke ConvertTo-CippReportPdf -Times 0 -Exactly
    }

    It 'refuses <Name>' -ForEach @(
        @{ Name = 'All Tenants'; Query = @{ Id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'; tenantFilter = 'AllTenants' } }
        @{ Name = 'an id that is not one'; Query = @{ Id = "x' or 1 eq 1"; tenantFilter = 'contoso.com' } }
    ) {
        (Invoke-ExecGetIocLookupReportPdf -Request (New-Request -Query $Query) -TriggerMetadata $null).StatusCode | Should -Be 400
    }

    It 'returns 500 and logs when rendering fails' {
        Mock ConvertTo-CippReportPdf { throw 'render failed' }
        (Invoke-ExecGetIocLookupReportPdf -Request (New-Request -Query @{ Id = $script:Id; tenantFilter = 'contoso.com' }) -TriggerMetadata ([pscustomobject]@{ FunctionName = 'x' })).StatusCode | Should -Be 500
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' }
    }
}
