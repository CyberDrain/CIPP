function Invoke-CustomDataSync {
    param(
        $TenantFilter
    )

    $Table = Get-CIPPTable -TableName CustomDataMappings
    $CustomData = Get-CIPPAzDataTableEntity @Table

    $Mappings = $CustomData | ForEach-Object {
        $Mapping = $_.JSON | ConvertFrom-Json
        $Mapping
    }

    Write-Information "Found $($Mappings.Count) Custom Data mappings"
    $Mappings = @($Mappings | Where-Object { ($_.sourceType.value -eq 'reportingDb' -or $_.sourceType.value -eq 'extensionSync') } | Where-Object {
            # Expand tenant groups so group-scoped mappings match their member tenants
            $TenantValues = @(if ('Group' -in @($_.tenantFilter.type)) { (Expand-CIPPTenantGroups -TenantFilter $_.tenantFilter).value } else { $_.tenantFilter.value })
            $TenantFilter -in $TenantValues -or 'AllTenants' -in $TenantValues
        })

    if ($Mappings.Count -eq 0) {
        Write-Warning "No Custom Data mappings found for tenant $TenantFilter"
        return
    }

    $UserSelect = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Property in 'id', 'userPrincipalName', 'displayName', 'mailNickname') { [void]$UserSelect.Add($Property) }

    $SyncConfigs = @(foreach ($Mapping in $Mappings) {
            $CustomDataAttribute = $Mapping.customDataAttribute.value
            # Schema extension attributes are written as <extension>.<property>; Graph returns the whole extension object
            $SelectName = ($CustomDataAttribute -split '\.')[0]
            if ($Mapping.directoryObjectType.value -ne 'user' -or $SelectName -notmatch '^[A-Za-z][A-Za-z0-9_]*$') {
                Write-Warning "Skipping Custom Data mapping for $($Mapping.extensionSyncDataset.value): unsupported object type or invalid attribute '$CustomDataAttribute'"
                continue
            }
            [void]$UserSelect.Add($SelectName)
            [PSCustomObject]@{
                Dataset               = $Mapping.extensionSyncDataset.value
                DatasetConfig         = $Mapping.extensionSyncDataset.addedFields
                ExtensionSyncProperty = $Mapping.extensionSyncProperty.value
                CustomDataAttribute   = $CustomDataAttribute
            }
        })

    if ($SyncConfigs.Count -eq 0) {
        Write-Warning "No usable Custom Data mappings found for tenant $TenantFilter"
        return
    }

    Write-Information "Getting cached data for tenant $TenantFilter"
    $Cache = Get-CippExtensionReportingData -TenantFilter $TenantFilter -IncludeMailboxes

    Write-Information "Getting users and their current custom data for tenant $TenantFilter"
    $Uri = 'https://graph.microsoft.com/v1.0/users?$select={0}&$top=999' -f ($UserSelect -join ',')
    try {
        $DirectoryObjects = @(New-GraphGetRequest -uri $Uri -tenantid $TenantFilter)
    } catch {
        Write-LogMessage -API 'CustomDataSync' -tenant $TenantFilter -message "Custom data sync could not read users and their custom data attributes. Check that every mapped attribute still exists: $($_.Exception.Message)" -Sev 'Error' -LogData (Get-CippException -Exception $_)
        throw
    }

    $IndexByProperty = @{}
    foreach ($SyncConfig in $SyncConfigs) {
        foreach ($Prop in @($SyncConfig.DatasetConfig.destinationMatchProperty)) {
            if (-not $Prop -or $IndexByProperty.ContainsKey($Prop)) { continue }
            $Index = @{}
            foreach ($DirectoryObject in $DirectoryObjects) {
                $Key = $DirectoryObject.$Prop
                if ($Key -and -not $Index.ContainsKey($Key)) { $Index[$Key] = $DirectoryObject }
            }
            $IndexByProperty[$Prop] = $Index
        }
    }

    $PatchObjects = @{}
    $ObjectsById = @{}
    $Unmatched = 0

    foreach ($SyncConfig in $SyncConfigs) {
        Write-Information "Processing Custom Data mapping for $($SyncConfig.Dataset)"
        $Rows = $Cache.$($SyncConfig.Dataset)
        if (!$Rows) {
            Write-Warning "No data found for dataset $($SyncConfig.Dataset)"
            continue
        }
        $DatasetConfig = $SyncConfig.DatasetConfig
        $SourceMatchProperty = $DatasetConfig.sourceMatchProperty
        $MatchProperties = @($DatasetConfig.destinationMatchProperty).Where({ $_ })
        $CustomDataAttribute = $SyncConfig.CustomDataAttribute
        $AttributeParts = @($CustomDataAttribute -split '\.')
        $ExtensionSyncProperty = $SyncConfig.ExtensionSyncProperty
        $SelectProperties = if ($DatasetConfig.select) { @($DatasetConfig.select -split ',') }

        foreach ($Row in $Rows) {
            $MatchValue = $Row.$SourceMatchProperty
            $DirectoryObject = $null
            if ($MatchValue) {
                foreach ($Prop in $MatchProperties) {
                    $DirectoryObject = $IndexByProperty[$Prop][$MatchValue]
                    if ($DirectoryObject) { break }
                }
            }
            if (!$DirectoryObject) {
                $Unmatched++
                continue
            }

            $Id = $DirectoryObject.id
            if (!$PatchObjects.ContainsKey($Id)) {
                $PatchObjects[$Id] = @{}
                $ObjectsById[$Id] = $DirectoryObject
            }
            $PatchObject = $PatchObjects[$Id]

            if ($DatasetConfig.type -eq 'object') {
                if ($AttributeParts.Count -gt 1) {
                    if (!$PatchObject.ContainsKey($AttributeParts[0])) {
                        $PatchObject[$AttributeParts[0]] = @{}
                    }
                    if (!$PatchObject[$AttributeParts[0]].ContainsKey($AttributeParts[1])) {
                        $PatchObject[$AttributeParts[0]][$AttributeParts[1]] = $Row.$ExtensionSyncProperty
                    }
                } else {
                    $PatchObject[$CustomDataAttribute] = $Row.$ExtensionSyncProperty
                }
            } elseif ($DatasetConfig.type -eq 'array') {
                if ($SelectProperties) {
                    $Projected = [ordered]@{}
                    foreach ($Property in $SelectProperties) { $Projected[$Property] = $Row.$Property }
                    $Row = [PSCustomObject]$Projected
                }
                if (!$PatchObject.ContainsKey($CustomDataAttribute)) {
                    $PatchObject[$CustomDataAttribute] = [System.Collections.Generic.List[string]]::new()
                }
                $Data = if ($DatasetConfig.storeAs -eq 'json') {
                    ConvertTo-Json -InputObject $Row -Depth 5 -Compress
                } else {
                    $Row
                }
                $PatchObject[$CustomDataAttribute].Add($Data)
            }
        }
    }

    if ($Unmatched -gt 0) {
        Write-Information "$Unmatched cached row(s) did not match a user in $TenantFilter"
    }

    $BulkRequests = [System.Collections.Generic.List[object]]::new()
    $UpToDate = 0
    $Parsed = [datetime]::MinValue

    foreach ($Id in $PatchObjects.Keys) {
        $Desired = $PatchObjects[$Id]
        $Current = $ObjectsById[$Id]
        $Changes = @{}

        foreach ($Attribute in $Desired.Keys) {
            $Value = $Desired[$Attribute]
            # A schema extension is compared per property; if one differs the whole extension object is resent
            $Pairs = [System.Collections.Generic.List[object[]]]::new()
            if ($Value -is [hashtable]) {
                foreach ($Property in $Value.Keys) { $Pairs.Add(@($Value[$Property], $Current.$Attribute.$Property)) }
            } else {
                $Pairs.Add(@($Value, $Current.$Attribute))
            }

            foreach ($Pair in $Pairs) {
                $Texts = foreach ($Side in $Pair) {
                    if ($Side -is [System.Collections.IEnumerable] -and $Side -isnot [string]) {
                        $Items = [string[]]@(foreach ($Item in $Side) { [string]$Item })
                        [System.Array]::Sort($Items, [System.StringComparer]::Ordinal)
                        [string]::Join("`n", $Items)
                    } elseif ($Side -is [datetime]) {
                        $(if ($Side.Kind -eq [System.DateTimeKind]::Unspecified) { [datetime]::SpecifyKind($Side, 'Utc') } else { $Side.ToUniversalTime() }).ToString('o')
                    } elseif ($Side -is [datetimeoffset]) {
                        $Side.UtcDateTime.ToString('o')
                    } elseif ($Side -is [bool]) {
                        if ($Side) { 'true' } else { 'false' }
                    } elseif ($Side -is [string] -and $Side -match '^\d{4}-\d{2}-\d{2}' -and [datetime]::TryParse($Side, [cultureinfo]::InvariantCulture, 'AssumeUniversal, AdjustToUniversal', [ref]$Parsed)) {
                        $Parsed.ToString('o')
                    } else {
                        [System.Convert]::ToString($Side, [cultureinfo]::InvariantCulture)
                    }
                }
                if ($Texts[0] -cne $Texts[1]) {
                    $Changes[$Attribute] = $Value
                    break
                }
            }
        }

        if ($Changes.PSBase.Count -eq 0) {
            $UpToDate++
            continue
        }
        $BulkRequests.Add([PSCustomObject]@{
                id      = $Id
                url     = "users/$Id"
                method  = 'PATCH'
                body    = $Changes
                headers = @{
                    'Content-Type' = 'application/json'
                }
            })
    }

    if ($BulkRequests.Count -eq 0) {
        Write-Information "Custom data sync: all $UpToDate matched user(s) in $TenantFilter are already up to date"
        return
    }

    Write-Information "Sending $($BulkRequests.Count) requests to Graph API ($UpToDate user(s) already up to date)"
    try {
        $Responses = @(New-GraphBulkRequest -tenantid $TenantFilter -Requests @($BulkRequests))
        $FailedResponses = @($Responses.Where({ $_.status -ne 204 -and $_.status -ne 200 }))
        $Updated = $BulkRequests.Count - $FailedResponses.Count
        if ($FailedResponses.Count -gt 0) {
            Write-LogMessage -API 'CustomDataSync' -tenant $TenantFilter -message "Custom data sync updated $Updated of $($BulkRequests.Count) changed user(s); $($FailedResponses.Count) failed. $UpToDate user(s) were already up to date" -Sev 'Warning' -LogData @($FailedResponses[0..([Math]::Min(4, $FailedResponses.Count - 1))])
        } else {
            Write-LogMessage -API 'CustomDataSync' -tenant $TenantFilter -message "Custom data sync updated $Updated user(s); $UpToDate user(s) were already up to date" -Sev 'Info'
        }
    } catch {
        Write-LogMessage -API 'CustomDataSync' -tenant $TenantFilter -message "Custom data sync failed: $($_.Exception.Message)" -Sev 'Error' -LogData (Get-CippException -Exception $_)
        throw
    }
}
