function Invoke-ListConditionalAccessPolicies {
    <#
    .FUNCTIONALITY
        Entrypoint,TenantGroup
    .ROLE
        Tenant.ConditionalAccess.Read
    .DESCRIPTION
        Lists Conditional Access policies for a tenant with resolved display names for users, groups, applications, and locations. When manualPagination is set on an AllTenants read, one page is returned per request with a continuation token in Metadata.nextLink.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    # Interact with query parameters or the body of the request.
    $TenantFilter = $Request.Query.tenantFilter
    try {
        $GraphRequest = if ($TenantFilter -ne 'AllTenants') {
            # Single tenant functionality
            $Requests = @(
                @{
                    id     = 'policies'
                    url    = 'identity/conditionalAccess/policies?$orderby=displayName'
                    method = 'GET'
                }
                @{
                    id     = 'namedLocations'
                    url    = 'identity/conditionalAccess/namedLocations'
                    method = 'GET'
                }
                @{
                    id     = 'applications'
                    url    = 'applications?$top=999&$select=appId,displayName'
                    method = 'GET'
                }
                @{
                    id     = 'roleDefinitions'
                    url    = 'roleManagement/directory/roleDefinitions?$select=id,displayName'
                    method = 'GET'
                }
                @{
                    id     = 'servicePrincipals'
                    url    = 'servicePrincipals?$top=999&$select=appId,displayName'
                    method = 'GET'
                }
            )

            $BulkResults = New-GraphBulkRequest -Requests $Requests -tenantid $TenantFilter -asapp $true -ErrorAction Stop

            $PoliciesResult = $BulkResults | Where-Object { $_.id -eq 'policies' }
            if ($PoliciesResult.status -ge 400) {
                throw ($PoliciesResult.body.error.message ?? "Graph returned status $($PoliciesResult.status) listing Conditional Access policies")
            }
            $ConditionalAccessPolicyOutput = $PoliciesResult.body.value

            # Names by id, built once; the first match wins, as with the per-id scans these replace
            $LocationNames = @{}
            foreach ($Item in ($BulkResults | Where-Object { $_.id -eq 'namedLocations' }).body.value) { if ($Item.id -and -not $LocationNames.ContainsKey([string]$Item.id)) { $LocationNames[[string]$Item.id] = $Item.displayName } }
            $RoleNames = @{}
            foreach ($Item in ($BulkResults | Where-Object { $_.id -eq 'roleDefinitions' }).body.value) { if ($Item.id -and -not $RoleNames.ContainsKey([string]$Item.id)) { $RoleNames[[string]$Item.id] = $Item.displayName } }
            $ServicePrincipalNames = @{}
            foreach ($Item in ($BulkResults | Where-Object { $_.id -eq 'servicePrincipals' }).body.value) { if ($Item.appId -and -not $ServicePrincipalNames.ContainsKey([string]$Item.appId)) { $ServicePrincipalNames[[string]$Item.appId] = $Item.displayName } }
            $ApplicationNames = @{}
            foreach ($Item in ($BulkResults | Where-Object { $_.id -eq 'applications' }).body.value) { if ($Item.appId -and -not $ApplicationNames.ContainsKey([string]$Item.appId)) { $ApplicationNames[[string]$Item.appId] = $Item.displayName } }

            # Only the users and groups the policies name, instead of every user and group in the tenant
            $ReferencedIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($cap in $ConditionalAccessPolicyOutput) {
                foreach ($Id in @($cap.conditions.users.includeUsers; $cap.conditions.users.excludeUsers; $cap.conditions.users.includeGroups; $cap.conditions.users.excludeGroups)) {
                    if ($Id -as [guid]) { $null = $ReferencedIds.Add([string]$Id) }
                }
            }
            $UserNames = @{}
            $GroupNames = @{}
            if ($ReferencedIds.Count -gt 0) {
                try {
                    $Ids = [string[]]@($ReferencedIds)
                    # getByIds takes at most 1000 ids per call
                    for ($Start = 0; $Start -lt $Ids.Count; $Start += 1000) {
                        $LookupBody = ConvertTo-Json -Compress -InputObject @{ ids = @($Ids[$Start..([Math]::Min($Start + 999, $Ids.Count - 1))]); types = @('user', 'group') }
                        $Resolved = New-GraphPOSTRequest -uri 'https://graph.microsoft.com/v1.0/directoryObjects/getByIds?$select=id,displayName' -tenantid $TenantFilter -AsApp $true -body $LookupBody
                        foreach ($Object in @($Resolved.value)) {
                            if ($Object.'@odata.type' -eq '#microsoft.graph.group') { $GroupNames[[string]$Object.id] = $Object.displayName } else { $UserNames[[string]$Object.id] = $Object.displayName }
                        }
                    }
                } catch {
                    Write-Information "Could not resolve Conditional Access user and group names for $TenantFilter`: $($_.Exception.Message)"
                }
            }

            foreach ($cap in $ConditionalAccessPolicyOutput) {
                [PSCustomObject]@{
                    id                                          = $cap.id
                    displayName                                 = $cap.displayName
                    customer                                    = $cap.Customer
                    Tenant                                      = $TenantFilter
                    createdDateTime                             = $(if (![string]::IsNullOrEmpty($cap.createdDateTime)) { [datetime]$cap.createdDateTime } else { '' })
                    modifiedDateTime                            = $(if (![string]::IsNullOrEmpty($cap.modifiedDateTime)) { [datetime]$cap.modifiedDateTime }else { '' })
                    state                                       = $cap.state
                    clientAppTypes                              = ($cap.conditions.clientAppTypes) -join ','
                    includePlatforms                            = ($cap.conditions.platforms.includePlatforms) -join ','
                    excludePlatforms                            = ($cap.conditions.platforms.excludePlatforms) -join ','
                    includeLocations                            = ($cap.conditions.locations.includeLocations | ForEach-Object { if ($_ -eq 'All') { 'All' } elseif ($LocationNames["$_"]) { $LocationNames["$_"] } else { $_ } }) -join ','
                    excludeLocations                            = ($cap.conditions.locations.excludeLocations | ForEach-Object { if ($_ -eq 'All') { 'All' } elseif ($LocationNames["$_"]) { $LocationNames["$_"] } else { $_ } }) -join ','
                    includeApplications                         = ($cap.conditions.applications.includeApplications | ForEach-Object { if ($_ -eq 'All') { 'All' } elseif ($ServicePrincipalNames["$_"]) { $ServicePrincipalNames["$_"] } elseif ($ApplicationNames["$_"]) { $ApplicationNames["$_"] } else { '' } }) -join ','
                    excludeApplications                         = ($cap.conditions.applications.excludeApplications | ForEach-Object { if ($_ -eq 'All') { 'All' } elseif ($ServicePrincipalNames["$_"]) { $ServicePrincipalNames["$_"] } elseif ($ApplicationNames["$_"]) { $ApplicationNames["$_"] } else { '' } }) -join ','
                    includeUserActions                          = ($cap.conditions.applications.includeUserActions | Out-String)
                    includeAuthenticationContextClassReferences = ($cap.conditions.applications.includeAuthenticationContextClassReferences | Out-String)
                    includeUsers                                = ($cap.conditions.users.includeUsers | ForEach-Object { if ($_ -eq 'All') { 'All' } elseif ($UserNames["$_"]) { $UserNames["$_"] } else { $_ } }) | Out-String
                    excludeUsers                                = ($cap.conditions.users.excludeUsers | ForEach-Object { if ($_ -eq 'All') { 'All' } elseif ($UserNames["$_"]) { $UserNames["$_"] } else { $_ } }) | Out-String
                    includeGroups                               = ($cap.conditions.users.includeGroups | ForEach-Object { if ($_ -eq 'All') { 'All' } elseif ($GroupNames["$_"]) { $GroupNames["$_"] } else { 'No Data' } }) | Out-String
                    excludeGroups                               = ($cap.conditions.users.excludeGroups | ForEach-Object { if ($_ -eq 'All') { 'All' } elseif ($GroupNames["$_"]) { $GroupNames["$_"] } else { 'No Data' } }) | Out-String
                    includeRoles                                = ($cap.conditions.users.includeRoles | ForEach-Object { if ($_ -eq 'All') { 'All' } elseif ($RoleNames["$_"]) { $RoleNames["$_"] } else { $_ } }) | Out-String
                    excludeRoles                                = ($cap.conditions.users.excludeRoles | ForEach-Object { if ($_ -eq 'All') { 'All' } elseif ($RoleNames["$_"]) { $RoleNames["$_"] } else { $_ } }) | Out-String
                    grantControlsOperator                       = ($cap.grantControls.operator) -join ','
                    builtInControls                             = ($cap.grantControls.builtInControls) -join ','
                    customAuthenticationFactors                 = ($cap.grantControls.customAuthenticationFactors) -join ','
                    termsOfUse                                  = ($cap.grantControls.termsOfUse) -join ','
                    rawjson                                     = ($cap | ConvertTo-Json -Depth 100)
                }
            }
        } else {
            # AllTenants functionality
            $Table = Get-CIPPTable -TableName cacheCAPolicies
            $PartitionKey = 'CAPolicy'
            # Return one page per request with a continuation token in Metadata.nextLink; AllTenants reads only.
            $ManualPagination = $Request.Query.manualPagination -and [System.Convert]::ToBoolean($Request.Query.manualPagination)
            if ($ManualPagination) {
                # Rows per page, clamped between 250 and 10000. Defaults to 5000.
                $PageSize = 5000
                if ($Request.Query.PageSize -as [int]) {
                    $PageSize = [Math]::Min([Math]::Max([int]$Request.Query.PageSize, 250), 10000)
                }
                $FreshClause = "Timestamp ge datetime'{0}'" -f (Get-Date).AddMinutes(-60).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffK')
                # Continuation token from the previous page's Metadata.nextLink; opaque to callers.
                $Page = Get-CIPPPagedTableRows -Table $Table -PartitionKeys @($PartitionKey) -PageSize $PageSize -ContinuationToken $Request.Query.nextLink -ExtraFilterClauses @($FreshClause)
                $Rows = @($Page.Rows)
            } else {
                $Filter = "PartitionKey eq '$PartitionKey'"
                $Rows = Get-CIPPAzDataTableEntity @Table -filter $Filter | Where-Object -Property Timestamp -GT (Get-Date).AddMinutes(-60)
            }
            $QueueReference = '{0}-{1}' -f $TenantFilter, $PartitionKey
            $RunningQueue = Get-CIPPQueueData -Reference $QueueReference | Where-Object { $_.Status -notmatch 'Completed' -and $_.Status -notmatch 'Failed' }
            # If a queue is running, we will not start a new one
            if ($RunningQueue) {
                $Metadata = [PSCustomObject]@{
                    QueueMessage = 'Still loading data for all tenants. Please check back in a few more minutes'
                    QueueId      = $RunningQueue.RowKey
                }
            } elseif (!$Rows -and !$RunningQueue -and !$Request.Query.nextLink) {
                # If no rows are found and no queue is running, we will start a new one
                $TenantList = Get-Tenants -IncludeErrors
                $Queue = New-CippQueueEntry -Name 'Conditional Access Policies - All Tenants' -Link '/tenant/conditional/list-policies?customerId=AllTenants' -Reference $QueueReference -TotalTasks ($TenantList | Measure-Object).Count
                $Metadata = [PSCustomObject]@{
                    QueueMessage = 'Loading data for all tenants. Please check back in a few minutes'
                    QueueId      = $Queue.RowKey
                }
                $InputObject = [PSCustomObject]@{
                    OrchestratorName = 'CAPoliciesOrchestrator'
                    QueueFunction    = @{
                        FunctionName = 'GetTenants'
                        QueueId      = $Queue.RowKey
                        TenantParams = @{
                            IncludeErrors = $true
                        }
                        DurableName  = 'ListConditionalAccessPoliciesAllTenants'
                    }
                    SkipLog          = $true
                }
                Start-CIPPOrchestrator -InputObject $InputObject | Out-Null
            } else {
                $Metadata = [PSCustomObject]@{
                    QueueId = $RunningQueue.RowKey ?? $null
                }
                if ($ManualPagination -and $Page.NextToken) {
                    $Metadata | Add-Member -NotePropertyName 'nextLink' -NotePropertyValue $Page.NextToken
                }
                # Each cached Policy blob is already the final shape; stitch the allowed rows
                # into Results verbatim instead of parsing and letting Craft re-serialize.
                $AllowedRows = @($Rows | Select-CippAllowedTenantData -TenantProperty 'Tenant')
                $JsonParts = [System.Collections.Generic.List[string]]::new($AllowedRows.Count)
                foreach ($Row in $AllowedRows) {
                    $Blob = [string]$Row.Policy
                    if ([string]::IsNullOrWhiteSpace($Blob)) { continue }
                    $Blob = $Blob.Trim()
                    if ($Blob[0] -eq '{' -or $Blob[0] -eq '[') { $JsonParts.Add($Blob) }
                }
                $ResultsJson = '[' + ($JsonParts -join ',') + ']'
                $MetadataJson = ConvertTo-Json -InputObject $Metadata -Depth 5 -Compress
                return ([HttpResponseContext]@{
                        StatusCode  = [HttpStatusCode]::OK
                        ContentType = 'application/json'
                        Body        = '{"Results":' + $ResultsJson + ',"Metadata":' + $MetadataJson + '}'
                    })
            }
        }
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-NormalizedError -Message $_.Exception.Message
        $StatusCode = [HttpStatusCode]::InternalServerError
        $Body = $ErrorMessage
    }

    if (!$Body) {
        $StatusCode = [HttpStatusCode]::OK
        $Body = [PSCustomObject]@{
            Results  = @($GraphRequest | Where-Object -Property id -NE $null)
            Metadata = $Metadata
        }
    }
    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
