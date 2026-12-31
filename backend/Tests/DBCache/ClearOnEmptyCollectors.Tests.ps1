# When the last item of a type is removed in the tenant, the sync has to remove its cached row too. A read
# that failed must leave the cache alone. The real Graph getter and cache writer run here; only HTTP is faked.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    foreach ($Name in 'ConvertTo-CIPPODataFilterValue', 'ConvertTo-CIPPTableKey', 'Add-CIPPDbItem', 'GraphHelper/New-GraphGetRequest') {
        . (Join-Path $RepoRoot "Modules/CIPPCore/Public/$Name.ps1")
    }
    foreach ($Type in 'RoleEligibilitySchedules', 'Teams', 'Devices', 'Apps', 'AutopilotDeploymentProfiles', 'TeamsVoice', 'HVEAccounts', 'IntuneReusableSettings', 'IntuneAssignmentFilters', 'ManagedDevices', 'Guests', 'Groups', 'MFAState', 'TeamsActivity', 'Mailboxes') {
        . (Join-Path $RepoRoot "Modules/CIPPDB/Public/DBCache/Set-CIPPDBCache$Type.ps1")
    }

    function Assert-CIPPMicrosoftHost { param($Uri) }
    function Get-AuthorisedRequest { param($Uri, $TenantID) $script:Authorised }
    function Get-AuthorisedRequestError { param($TenantID, $Context) 'Not authorised for this tenant' }
    function Get-GraphToken { param($tenantid, $scope, $AsApp, $SkipCache, [switch]$UseCertificate) @{} }
    function Get-CippUserAgent { param([switch]$SharePoint) 'test' }
    function Get-CippException { param($Exception) }
    function Get-Tenants { param($TenantFilter, [switch]$IncludeErrors) [pscustomobject]@{ customerId = 'tid'; defaultDomainName = 'contoso.com' } }
    function Get-CippTeamsLocationLookup { param($TenantFilter) @{} }
    function Test-CIPPStandardLicense { $true }
    function Write-LogMessage { param([Parameter(ValueFromRemainingArguments)]$Rest) }
    function Invoke-CIPPRestMethod { param($Uri, $Method, $Headers, $ContentType, $ResponseHeadersVariable) }
    function New-TeamsRequestV2 { param($TenantFilter, $Path, $QueryParameters, $AdditionalHeaders) }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $Select, $useSystemMailbox, [switch]$StreamPages) }
    function New-GraphBulkRequest { param($Requests, $tenantid, $MaxConcurrency) }
    function Test-CIPPCloudPCDevice { param($Device) $false }
    function Get-ExoOnlineStringBytes { param($SizeString) 0 }
    function Get-CIPPAutoExpandingArchiveState { param($MailboxAutoExpandingArchiveEnabled, $OrgAutoExpandingArchiveEnabled) @{} }
    # Stands in for the real one, which reads the tenant's users with a plain New-GraphGetRequest
    function Get-CIPPMFAState { param($TenantFilter) New-GraphGetRequest -uri 'https://graph.microsoft.com/v1.0/users' -tenantid $TenantFilter }
    function New-ExoBulkRequest { param($tenantid, $cmdletArray) }

    # The reporting table, reduced to the rows of one tenant.
    function Get-CippTable { param($tablename) @{} }
    function Get-CIPPAzDataTableEntity {
        param($Filter, $Property)
        if ($Filter -match "RowKey eq '([^']+)'") { return $script:Rows[$Matches[1]] }
        if ($Filter -match "Timestamp lt datetime'([^']+)'") {
            $Before = [DateTimeOffset]::Parse($Matches[1], [cultureinfo]::InvariantCulture)
            return @($script:Rows.Values).Where({ $_.Timestamp -and $_.Timestamp -lt $Before })
        }
        @($script:Rows.Values)
    }
    function Add-CIPPAzDataTableEntity {
        param($Entity, [switch]$Force)
        foreach ($Row in $Entity) { if ($Row.PartitionKey -ne 'CippCounts') { $script:Rows[$Row.RowKey] = [pscustomobject]$Row } }
    }
    function Remove-AzDataTableEntity { param($Entity, [switch]$Force) foreach ($Row in $Entity) { $script:Rows.Remove($Row.RowKey) } }
}

Describe 'Set-CIPPDBCache<_> when the tenant has none left' -ForEach @(
    'RoleEligibilitySchedules', 'Teams', 'Devices', 'Apps', 'AutopilotDeploymentProfiles', 'TeamsVoice', 'HVEAccounts', 'IntuneReusableSettings', 'IntuneAssignmentFilters', 'ManagedDevices', 'Guests', 'Groups', 'MFAState'
) {
    BeforeEach {
        $script:Type = $_
        $script:Authorised = $true
        $script:Rows = @{
            "$_-old"   = [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = "$_-old"; RunId = 'earlier'; Timestamp = [DateTimeOffset]::UtcNow.AddDays(-1) }
            "$_-Count" = [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = "$_-Count"; DataCount = 1 }
        }
        Mock Start-Sleep {}
        Mock Invoke-CIPPRestMethod { [pscustomobject]@{ value = @() } }
        Mock New-TeamsRequestV2 { [pscustomobject]@{ TelephoneNumbers = @() } }
        Mock New-ExoRequest {}
    }

    It 'removes the cached row and counts zero after a successful empty read' {
        & "Set-CIPPDBCache$script:Type" -TenantFilter 'contoso.com'

        @($script:Rows.Keys) | Should -Be @("$script:Type-Count")
        $script:Rows["$script:Type-Count"].DataCount | Should -Be 0
    }

    It 'leaves the cache alone when Microsoft refuses the read' {
        Mock Invoke-CIPPRestMethod { throw '403 Forbidden' }
        Mock New-TeamsRequestV2 { throw '403 Forbidden' }
        Mock New-ExoRequest { throw '403 Forbidden' }

        & "Set-CIPPDBCache$script:Type" -TenantFilter 'contoso.com'

        $script:Rows["$script:Type-old"] | Should -Not -BeNullOrEmpty
        $script:Rows["$script:Type-Count"].DataCount | Should -Be 1
    }

    It 'leaves the cache alone when CIPP may not read the tenant' {
        $script:Authorised = $false
        Mock New-ExoRequest { throw 'Not authorised for this tenant' }

        & "Set-CIPPDBCache$script:Type" -TenantFilter 'contoso.com'

        $script:Rows["$script:Type-old"] | Should -Not -BeNullOrEmpty
        $script:Rows["$script:Type-Count"].DataCount | Should -Be 1
    }

    It 'removes only old rows, not those an overlapping sync just wrote, when the tenant still has some' {
        $script:Rows["$script:Type-other"] = [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = "$script:Type-other"; RunId = 'overlapping'; Timestamp = [DateTimeOffset]::UtcNow }
        Mock Invoke-CIPPRestMethod { [pscustomobject]@{ value = @([pscustomobject]@{ id = 'new' }) } }
        Mock New-TeamsRequestV2 { [pscustomobject]@{ TelephoneNumbers = @([pscustomobject]@{ id = 'new'; TelephoneNumber = '+1' }) } }
        Mock New-ExoRequest { [pscustomobject]@{ ExternalDirectoryObjectId = 'new'; PrimarySmtpAddress = 'new@contoso.com'; EmailAddresses = @('smtp:new@old.com') } }

        & "Set-CIPPDBCache$script:Type" -TenantFilter 'contoso.com'

        @($script:Rows.Keys | Sort-Object) | Should -Be @("$script:Type-Count", "$script:Type-new", "$script:Type-other")
        $script:Rows["$script:Type-Count"].DataCount | Should -Be 1
    }
}

Describe 'A Teams answer without a number list' {
    It 'leaves the cache alone (<Name>)' -ForEach @(
        @{ Name = 'empty body'; Answer = $null }
        @{ Name = 'no property'; Answer = [pscustomobject]@{ other = 1 } }
        @{ Name = 'null list'; Answer = [pscustomobject]@{ TelephoneNumbers = $null } }
    ) {
        $script:Authorised = $true
        $script:Rows = @{ 'TeamsVoice-old' = [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = 'TeamsVoice-old'; RunId = 'earlier' } }
        Mock Invoke-CIPPRestMethod { [pscustomobject]@{ value = @() } }
        Mock New-TeamsRequestV2 { $Answer }

        Set-CIPPDBCacheTeamsVoice -TenantFilter 'contoso.com'

        @($script:Rows.Keys) | Should -Be @('TeamsVoice-old')
    }
}

Describe 'A streamed read that fails after the first page' {
    It 'removes nothing from <Type> after a page of <Count>' -ForEach @(
        foreach ($Type in 'RoleEligibilitySchedules', 'Teams', 'Devices', 'Apps', 'ManagedDevices', 'Groups') { @{ Type = $Type; Count = 0 }; @{ Type = $Type; Count = 150 } }
    ) {
        $script:Authorised = $true
        $script:FirstPage = @(for ($i = 0; $i -lt $Count; $i++) { [pscustomobject]@{ id = "new$i" } })
        $script:Rows = @{ "$Type-old" = [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = "$Type-old"; RunId = 'earlier' } }
        Mock Start-Sleep {}
        Mock Invoke-CIPPRestMethod {
            if ($Uri -like '*page2*') { throw '500 Internal Server Error' }
            [pscustomobject]@{ value = @($script:FirstPage); '@odata.nextLink' = 'https://graph.microsoft.com/beta/page2' }
        }

        & "Set-CIPPDBCache$Type" -TenantFilter 'contoso.com'

        Should -Invoke Invoke-CIPPRestMethod -ParameterFilter { $Uri -like '*page2*' }
        $script:Rows.ContainsKey("$Type-old") | Should -BeTrue
        $script:Rows.ContainsKey("$Type-Count") | Should -BeFalse
    }
}

Describe 'Set-CIPPDBCache<Type> when the tenant has none left' -ForEach @(
    @{ Type = 'TeamsActivity'; Key = 'TeamsActivityTeamsUserActivityUser' }
    @{ Type = 'Mailboxes'; Key = 'Mailboxes' }
) {
    BeforeEach {
        $script:Authorised = $true
        $script:Rows = @{
            "$Key-old"   = [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = "$Key-old"; RunId = 'earlier'; Timestamp = [DateTimeOffset]::UtcNow.AddDays(-1) }
            "$Key-Count" = [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = "$Key-Count"; DataCount = 1 }
        }
        $script:Csv = 'User Principal Name,Last Activity Date'
        $script:Mailbox = $null
        Mock Start-Sleep {}
        # The Teams activity report is a CSV; the mailbox usage report is JSON
        Mock Invoke-CIPPRestMethod { if ($Uri -like '*TeamsUserActivity*') { $script:Csv } else { [pscustomobject]@{ value = @() } } }
        Mock New-ExoRequest { if ($StreamPages) { [pscustomobject]@{ Value = @(if ($cmdlet -eq 'Get-Mailbox' -and $script:Mailbox) { $script:Mailbox }) } } }
        $script:Sync = {
            $Extra = if ($Type -eq 'Mailboxes') { @{ Types = 'None' } } else { @{} }
            & "Set-CIPPDBCache$Type" -TenantFilter 'contoso.com' @Extra
        }
    }

    It 'removes the cached row and counts zero after a successful empty read' {
        & $script:Sync

        @($script:Rows.Keys) | Should -Be @("$Key-Count")
        $script:Rows["$Key-Count"].DataCount | Should -Be 0
    }

    It 'leaves the cache alone when Microsoft refuses the read' {
        Mock Invoke-CIPPRestMethod { throw '403 Forbidden' }
        Mock New-ExoRequest { throw '403 Forbidden' }

        & $script:Sync

        $script:Rows["$Key-old"] | Should -Not -BeNullOrEmpty
        $script:Rows["$Key-Count"].DataCount | Should -Be 1
    }

    It 'removes only old rows, not those an overlapping sync just wrote, when the tenant still has some' {
        $script:Rows["$Key-other"] = [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = "$Key-other"; RunId = 'overlapping'; Timestamp = [DateTimeOffset]::UtcNow }
        $script:Csv = "User Principal Name,Last Activity Date`nnew,2026-12-30"
        $script:Mailbox = [pscustomobject]@{ Id = 'new'; ExternalDirectoryObjectId = 'new'; UserPrincipalName = 'new@contoso.com' }

        & $script:Sync

        @($script:Rows.Keys | Sort-Object) | Should -Be @("$Key-Count", "$Key-new", "$Key-other")
        $script:Rows["$Key-Count"].DataCount | Should -Be 1
    }
}

Describe 'HVE account billing policy' {
    It 'takes each account''s policy from its own answer' {
        $script:Rows = @{}
        Mock New-ExoRequest { foreach ($Name in 'a', 'b', 'c') { [pscustomobject]@{ DisplayName = $Name; PrimarySmtpAddress = "$Name@contoso.com"; ExternalDirectoryObjectId = $Name; EmailAddresses = @("SMTP:$Name@contoso.com", "smtp:$Name@old.com") } } }
        # New-ExoBulkRequest returns the cmdlet's own rows, stamped with the OperationGuid, in no fixed order
        Mock New-ExoBulkRequest {
            foreach ($Cmdlet in $cmdletArray[2, 1, 0]) {
                $Identity = $Cmdlet.CmdletInput.Parameters.Identity
                switch ($Identity) {
                    'a@contoso.com' { [pscustomobject]@{ AccountName = $Identity; BillingPolicyId = 'p-1'; BillingPolicyName = 'Marketing'; OperationGuid = $Cmdlet.OperationGuid } }
                    'b@contoso.com' { [pscustomobject]@{ AccountName = $Identity; BillingPolicyId = ''; BillingPolicyName = $null; BillingPolicyStatus = 'NoProperBillingPolicyStored'; OperationGuid = $Cmdlet.OperationGuid } }
                    default { [pscustomobject]@{ error = 'Mailbox not found'; target = ''; OperationGuid = $Cmdlet.OperationGuid } }
                }
            }
        }

        Set-CIPPDBCacheHVEAccounts -TenantFilter 'contoso.com'

        $Cached = @{}
        foreach ($Name in 'a', 'b', 'c') { $Cached[$Name] = $script:Rows["HVEAccounts-$Name"].Data | ConvertFrom-Json }
        $Cached.a.BillingPolicyName | Should -Be 'Marketing'
        $Cached.a.BillingPolicyId | Should -Be 'p-1'
        $Cached.b.BillingPolicyName | Should -Be 'None'
        $Cached.c.BillingPolicyName | Should -Be 'None'
    }
}
