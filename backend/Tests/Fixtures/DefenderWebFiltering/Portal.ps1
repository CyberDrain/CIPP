#requires -Version 7.0
# A stand-in for the regional Defender portal and CIPP's report table, used by the Defender web content
# filtering tests. The real New-GraphGetRequest and New-GraphPOSTRequest run on top of it, so answers reach
# the code with the same unrolling and errors as in production. The portal behaves as a live probe showed:
# PUT only moves categories, a name that exists is refused, deleting a missing name answers Forbidden.
# wire.json holds bodies taken from that probe.

$script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
Add-Type -Path (Join-Path $script:RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue
$script:Wire = Get-Content (Join-Path $PSScriptRoot 'wire.json') -Raw | ConvertFrom-Json
$env:CIPPRootPath = $script:RepoRoot

function Get-AuthorisedRequest { param($Uri, $TenantID) $true }
function Get-GraphToken { param($tenantid, $scope, $AsApp, $SkipCache, [switch]$UseCertificate) @{ Authorization = 'Bearer test'; 'X-Scope' = $scope } }
function Get-CippUserAgent { param([switch]$SharePoint) 'CIPP-test' }
# Stands in for the variable replacement the write helper runs on every body
function Get-CIPPTextReplacement { param($TenantFilter, $Text, [switch]$EscapeForJson) "$Text".Replace('%tenantid%', 'REPLACED') }
function Invoke-CIPPRestMethod {
    param($Uri, $Method, $Body, $Headers, $ContentType, [switch]$SkipHttpErrorCheck, $ResponseHeadersVariable, $StatusCodeVariable)
}
function Write-LogMessage { param($headers, $API, $tenant, $message, $sev, $LogData) }
function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields) }
function Get-CIPPDbItem { param($TenantFilter, $Type, $Partition, [switch]$CountsOnly) }
function Add-CIPPDbItem { param($TenantFilter, $Type, [Alias('Data')]$InputObject, [switch]$AddCount, [switch]$ClearOnEmpty) }
function Get-CIPPTenantCapabilities { param($TenantFilter) [pscustomobject]@{ MDE_SMB = $true } }
function Get-Tenants { param($TenantFilter, [switch]$IncludeErrors) }

$Core = Join-Path $script:RepoRoot 'Modules/CIPPCore/Public'
. (Join-Path $Core 'GraphHelper/Assert-CIPPMicrosoftHost.ps1')
. (Join-Path $Core 'GraphHelper/New-GraphGetRequest.ps1')
. (Join-Path $Core 'GraphHelper/New-GraphPOSTRequest.ps1')
foreach ($Name in 'Get-NormalizedError', 'Get-CippException', 'Get-CIPPDefenderPortalHost', 'Get-CIPPDefenderWebCategory', 'Get-CIPPDefenderWebFilteringPolicy', 'Get-CippErrorStatusCode') {
    . (Get-ChildItem -Path (Join-Path $script:RepoRoot 'Modules') -Recurse -Filter "$Name.ps1" -File | Select-Object -First 1 -ExpandProperty FullName)
}

# The portal answers for these hosts; every other host answers the generic 500
function Reset-FakePortal {
    param([string[]]$Hosts = @('mde-rsp-apiportal-prd-eus3.securitycenter.windows.com'), [string]$Country = 'US')
    $script:Portal = @{ Hosts = $Hosts; Policies = [System.Collections.Generic.List[object]]::new(); NextId = 200; Country = $Country; Requests = [System.Collections.Generic.List[object]]::new(); Refuse = @{}; Page = $null; Lag = 0; Clock = 0; Changes = [System.Collections.Generic.List[object]]::new() }
    $script:Rows = @{}
}

# Microsoft lists a change a moment after it answered 200: with Lag set, GET shows the list as it was until that many slept seconds have passed
function Get-FakeListJson { "[$(($script:Portal.Policies | ForEach-Object { ConvertTo-Json -InputObject $_ -Compress -Depth 5 }) -join ',')]" }
function Invoke-FakeSleep ([double]$Seconds) { $script:Portal.Clock += $Seconds }

function Add-FakePolicy {
    param([string]$Wire, [hashtable]$Set = @{})
    foreach ($Policy in ($script:Wire.$Wire | ConvertFrom-Json)) {
        foreach ($Key in $Set.Keys) { $Policy.$Key = $Set[$Key] }
        $script:Portal.Policies.Add($Policy)
    }
}

function New-FakeHttpError ([int]$Status, [string]$Content, [string]$Uri) {
    $Record = [System.Management.Automation.ErrorRecord]::new([System.Net.Http.HttpRequestException]::new("Response status code does not indicate success: $Status"), 'WebCmdletWebResponseException', 'InvalidOperation', $Uri)
    if ($Content) { $Record.ErrorDetails = [System.Management.Automation.ErrorDetails]::new($Content) }
    $Record
}

function Invoke-FakePortal {
    param($Uri, $Method, $Body)
    $Parsed = [uri]"$Uri"
    $script:Portal.Requests.Add([pscustomobject]@{ Method = "$Method"; Host = $Parsed.Host; Path = $Parsed.AbsolutePath; Body = "$Body" })

    if ($Parsed.Host -eq 'graph.microsoft.com') {
        return [CIPP.CippJson]::ConvertFromJson("{`"value`":[{`"countryLetterCode`":`"$($script:Portal.Country)`"}]}").value
    }
    if ($script:Portal.Hosts -notcontains $Parsed.Host) { throw (New-FakeHttpError 500 $script:Wire.wrong_host $Uri) }
    if ("$Method" -ne 'GET') { $script:Portal.Changes.Add(@{ At = $script:Portal.Clock; Before = Get-FakeListJson }) }
    if ($script:Portal.Refuse.ContainsKey("$Method")) { throw (New-FakeHttpError $script:Portal.Refuse["$Method"].Status $script:Portal.Refuse["$Method"].Content $Uri) }

    switch ("$Method") {
        'GET' {
            if ($null -ne $script:Portal.Page) { return $script:Portal.Page }
            $Hidden = $script:Portal.Changes.Where({ $_.At -gt $script:Portal.Clock - $script:Portal.Lag }, 'First')
            return [CIPP.CippJson]::ConvertFromJson(($Hidden.Count ? $Hidden[0].Before : (Get-FakeListJson)))
        }
        'POST' {
            $Sent = "$Body" | ConvertFrom-Json
            # As measured live: a name stays taken until its delete shows in the list
            $Shown = $script:Portal.Changes.Where({ $_.At -gt $script:Portal.Clock - $script:Portal.Lag }, 'First')
            if ((ConvertFrom-Json ($Shown.Count ? $Shown[0].Before : (Get-FakeListJson))).Where({ $_.PolicyName -ceq $Sent.PolicyName }).Count) { throw (New-FakeHttpError 400 $script:Wire.post_exists $Uri) }
            $Ids = @(@($Sent.BlockedCategoryIds) + @($Sent.AuditCategoryIds) | Where-Object { $null -ne $_ } | Select-Object -Unique)
            if ($Ids.Count -eq 0) { return }
            $Mappings = [ordered]@{}
            foreach ($Id in $Ids) { $Mappings["$Id"] = $script:Portal.NextId++ }
            $script:Portal.Policies.Add([pscustomobject]@{
                    PolicyName = $Sent.PolicyName; BlockedCategoryIds = @($Sent.BlockedCategoryIds | Where-Object { $null -ne $_ }); AuditCategoryIds = @($Sent.AuditCategoryIds | Where-Object { $null -ne $_ }); RbacGroupIds = @()
                    IndicatorValueIdMappings = [pscustomobject]$Mappings; CreatedBy = 'cippservice@contoso.onmicrosoft.com'; LastUpdateTime = '2026-12-26T06:00:00.0000000Z'
                })
            return
        }
        'PUT' {
            $Sent = "$Body" | ConvertFrom-Json
            $Stored = $script:Portal.Policies.Where({ $_.PolicyName -ceq $Sent.PolicyName }, 'First')[0]
            if (-not $Stored) { throw (New-FakeHttpError 404 'NotFound' $Uri) }
            if (-not $Sent.IndicatorValueIdMappings) { throw (New-FakeHttpError 400 '{"Message":"Empty policy."}' $Uri) }
            $Held = @(@($Stored.BlockedCategoryIds) + @($Stored.AuditCategoryIds) | Where-Object { $null -ne $_ } | Select-Object -Unique)
            $Stored.BlockedCategoryIds = @($Held | Where-Object { $_ -in $Sent.BlockedCategoryIds })
            $Stored.AuditCategoryIds = @($Held | Where-Object { $_ -notin $Sent.BlockedCategoryIds })
            return
        }
        'DELETE' {
            if (-not "$Body".StartsWith('[')) { throw (New-FakeHttpError 400 'BadRequest: the body requires a JSON array' $Uri) }
            $Sent = @("$Body" | ConvertFrom-Json)
            foreach ($Policy in $Sent) {
                if (-not $script:Portal.Policies.Where({ $_.PolicyName -ceq $Policy.PolicyName }).Count) { throw (New-FakeHttpError 403 $script:Wire.delete_missing $Uri) }
            }
            foreach ($Policy in $Sent) { $script:Portal.Policies.RemoveAll([Predicate[object]] { param($Item) $Item.PolicyName -ceq $Policy.PolicyName }.GetNewClosure()) | Out-Null }
            return
        }
    }
}

function Get-FakeRow ([string]$Tenant) {
    # Parsed as New-CIPPDbRequest parses a stored row
    if ($script:Rows.ContainsKey($Tenant)) { [CIPP.CippJson]::ConvertFromJson($script:Rows[$Tenant].Data, $null) }
}

function Set-FakeRow ([string]$Tenant, $Row, [datetimeoffset]$Timestamp = [datetimeoffset]::UtcNow) {
    $script:Rows[$Tenant] = [pscustomobject]@{ PartitionKey = $Tenant; RowKey = 'DefenderWebFiltering-DefenderWebFiltering'; Data = [CIPP.CippJson]::ToJson($Row, 20); Timestamp = $Timestamp }
}
