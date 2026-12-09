function Invoke-ExecIntuneConflictCheck {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Endpoint.MEM.Read
    .SYNOPSIS
        Check Intune templates for setting conflicts before deploying them
    .DESCRIPTION
        Compares the settings of one or more settings catalog templates with every settings catalog and endpoint security policy in a tenant, and with the other selected templates. Changes nothing. Reads the tenant's policies live from Graph. Returns one row per setting that a template and another policy both configure. Status is Conflict when a single-value setting differs, Review when a list setting or an item of a repeatable group such as a firewall rule differs, because those may merge or conflict on the device, or when a value cannot be compared (secrets and missing values), and Duplicate when both set the same value. Templates are compared as they would be deployed to the tenant, with variables and reusable settings resolved. Assignments are not evaluated: OtherAssignment and OtherExclude show where the other policy is assigned, so two policies that never reach the same device are still reported. WillBeOverwritten is true when the other policy is the tenant policy that deploying the template replaces: the most recently changed policy with the name the template deploys under. Metadata.OverwriteTargets lists those policies even when no setting overlaps. Works for a single tenant only: AllTenants returns 400. A template that is not a settings catalog template returns 400 and an unknown template 404. Linux policies are not checked.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Body.tenantFilter
    # GUIDs of the settings catalog templates to check
    $TemplateIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($Item in @($Request.Body.templates)) {
        $TemplateId = [string]($Item.value ?? $Item)
        if (-not [string]::IsNullOrWhiteSpace($TemplateId)) { $null = $TemplateIds.Add($TemplateId) }
    }

    if (-not $TenantFilter -or $TenantFilter -eq 'AllTenants') {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'The conflict check works on one tenant at a time. Select a single tenant.' }
            })
    }
    if ($TemplateIds.Count -eq 0) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'Select at least one template to check.' }
            })
    }

    $StatusOrder = @{ Conflict = 0; Review = 1; Duplicate = 2 }

    try {
        $DefinitionIndex = Get-CIPPIntuneDefinitionIndex
        $Table = Get-CippTable -tablename 'templates'

        # Templates first, then tenant policies: a template is compared with every source after it
        $Sources = [System.Collections.Generic.List[object]]::new()
        foreach ($TemplateId in $TemplateIds) {
            $Row = $null
            $Filter = "PartitionKey eq 'IntuneTemplate' and RowKey eq '$(ConvertTo-CIPPODataFilterValue -Value $TemplateId -Type String)'"
            # No -Property: a large template's JSON is stored split over several columns, which a projection drops
            foreach ($Entity in @(Get-CIPPAzDataTableEntity @Table -Filter $Filter)) { $Row = $Entity; break }
            if ($null -eq $Row) { throw [System.Management.Automation.ItemNotFoundException]::new("Template '$TemplateId' not found.") }

            $Template = [CIPP.CippJson]::ConvertFromJson($Row.JSON)
            $TemplateName = [string]$Template.Displayname
            # Compare what deployment sends: reusable setting references and %variables% resolved for this tenant
            $RawJson = $Template.RAWJson
            try {
                $ReusableSync = Sync-CIPPReusablePolicySettings -TemplateInfo $Template -Tenant $TenantFilter -ReadOnly -ErrorAction Stop
                if ($ReusableSync.RawJSON) { $RawJson = $ReusableSync.RawJSON }
            } catch {
                Write-LogMessage -API 'IntuneConflictCheck' -tenant $TenantFilter -headers $Request.Headers -message "Could not resolve the reusable settings of template '$TemplateName', comparing its stored references: $($_.Exception.Message)" -sev Warning -LogData (Get-CippException -Exception $_)
            }
            $RawPolicy = $null
            if ($RawJson) {
                $RawPolicy = [CIPP.CippJson]::ConvertFromJson((Get-CIPPTextReplacement -Text $RawJson -TenantFilter $TenantFilter -EscapeForJson))
                # Some older templates hold the policy wrapped in a second template envelope
                while ($RawPolicy.RAWJson -is [string]) { $RawPolicy = [CIPP.CippJson]::ConvertFromJson($RawPolicy.RAWJson) }
            }
            if ((Get-CIPPIntuneTemplateType -Type $Template.Type -RawJson $RawPolicy) -ne 'Catalog') {
                throw [System.ArgumentException]::new("Template '$TemplateName' is not a settings catalog template. Only settings catalog and endpoint security templates can be checked.")
            }
            if (@($RawPolicy.settings).Where({ $_.settingInstance }).Count -eq 0) {
                throw [System.ArgumentException]::new("Template '$TemplateName' holds no settings and cannot be checked. Delete it from the template list and create it again.")
            }
            $Sources.Add(@{
                    IsTemplate = $true
                    Id         = [string]$Row.RowKey
                    Name       = $TemplateName
                    DeployName = [string](Get-CIPPIntunePolicyName -TemplateType 'Catalog' -RawJSON $RawPolicy -DisplayName $TemplateName)
                    Policy     = $RawPolicy
                })
        }

        $BulkResults = @(New-GraphBulkRequest -tenantid $TenantFilter -Requests @(
                @{ id = 'Groups'; method = 'GET'; url = '/groups?$top=999&$select=id,displayName' }
                @{ id = 'Policies'; method = 'GET'; url = '/deviceManagement/configurationPolicies?$expand=assignments,settings&$top=1000' }
            ))
        # A missing, failed or half-paged read would report a tenant as free of conflicts
        $Reads = @{}
        foreach ($ReadName in 'Policies', 'Groups') {
            $Read = $null
            foreach ($Result in $BulkResults) { if ($Result.id -eq $ReadName) { $Read = $Result; break } }
            if ($null -eq $Read -or $null -eq $Read.status -or $Read.status -lt 200 -or $Read.status -ge 300 -or $Read.PagingIncomplete) {
                $Reason = $Read.body.error.message ?? $Read.PagingError ?? 'no response from Microsoft Graph'
                throw "Could not read the tenant's Intune $($ReadName.ToLowerInvariant()): $Reason"
            }
            $Reads[$ReadName] = $Read
        }
        $GroupLookup = @{}
        foreach ($Group in @($Reads.Groups.body.value)) { if ($Group.id) { $GroupLookup[$Group.id] = $Group.displayName } }

        $PolicyCount = 0
        foreach ($Policy in @($Reads.Policies.body.value)) {
            if ($null -eq $Policy) { continue }
            $ListItem = ConvertTo-CIPPIntunePolicyListItem -Policy $Policy -URLName 'ConfigurationPolicies' -DefaultPolicyTypeName 'Device Configuration' -GroupLookup $GroupLookup
            if ($null -eq $ListItem) { continue }
            $PolicyCount++
            $Sources.Add(@{
                    IsTemplate = $false
                    Id         = [string]$ListItem.id
                    Name       = [string]$ListItem.displayName
                    Modified   = $ListItem.lastModifiedDateTime
                    Policy     = $ListItem
                    Assignment = [string]$ListItem.PolicyAssignment
                    Exclude    = [string]$ListItem.PolicyExclude
                })
        }

        # Deployment replaces the most recently changed policy with the template's name
        $OverwriteTargets = [System.Collections.Generic.List[object]]::new()
        foreach ($Source in $Sources) {
            if (-not $Source.IsTemplate) { break }
            $Target = $null
            foreach ($Other in $Sources) {
                if ($Other.IsTemplate -or $Other.Name -ne $Source.DeployName) { continue }
                if ($null -eq $Target -or $Other.Modified -gt $Target.Modified) { $Target = $Other }
            }
            if ($null -eq $Target) { continue }
            $Source.OverwritesId = $Target.Id
            $OverwriteTargets.Add([PSCustomObject]@{ Template = $Source.Name; Policy = $Target.Name; PolicyId = $Target.Id })
        }

        foreach ($Source in $Sources) {
            $Settings = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($Setting in @(ConvertTo-CIPPIntunePolicySetting -Policy $Source.Policy -URLName 'ConfigurationPolicies' -PolicyTypeName 'Device Configuration' -DefinitionIndex $DefinitionIndex -IncludeCompareData)) {
                # A group only holds child settings, which are compared on their own
                if ($Setting.ValueKind -eq 'Group') { continue }
                $Entry = $null
                if (-not $Settings.TryGetValue($Setting.SettingId, [ref]$Entry)) {
                    $Entry = @{
                        Name       = $Setting.SettingName
                        Category   = $Setting.Category
                        Display    = [System.Collections.Generic.List[string]]::new()
                        Values     = [System.Collections.Generic.List[string]]::new()
                        ItemKeys   = [System.Collections.Generic.List[string]]::new()
                        IsList     = $Setting.ValueKind -eq 'List'
                        Comparable = $true
                    }
                    $Settings[$Setting.SettingId] = $Entry
                } else {
                    $Entry.IsList = $true
                }
                if (-not $Setting.Comparable) { $Entry.Comparable = $false }
                $Entry.Display.Add($Setting.Value)
                $Entry.Values.AddRange($Setting.CompareValues)
                if ($null -ne $Setting.ItemKey) {
                    $Entry.IsList = $true
                    $Entry.ItemKeys.Add($Setting.ItemKey)
                }
            }
            $Source.Settings = $Settings
            $Source.Policy = $null
        }

        $Rows = [System.Collections.Generic.List[object]]::new()
        for ($Index = 0; $Index -lt $Sources.Count; $Index++) {
            $Template = $Sources[$Index]
            if (-not $Template.IsTemplate) { break }
            for ($OtherIndex = $Index + 1; $OtherIndex -lt $Sources.Count; $OtherIndex++) {
                $Other = $Sources[$OtherIndex]
                # Setting ids are data: enumerate and look up with methods, a key named 'keys' or 'count' shadows the property
                foreach ($Pair in $Template.Settings.GetEnumerator()) {
                    $SettingId = $Pair.Key
                    $Entry = $Pair.Value
                    $OtherEntry = $null
                    if (-not $Other.Settings.TryGetValue($SettingId, [ref]$OtherEntry)) { continue }

                    # Inside a repeatable group the whole item has to match, not this setting on its own;
                    # everywhere else the raw values do, in any order
                    $UseItems = $Entry.ItemKeys.Count -gt 0 -or $OtherEntry.ItemKeys.Count -gt 0
                    $Mine = ($UseItems ? $Entry.ItemKeys : $Entry.Values).ToArray()
                    $Theirs = ($UseItems ? $OtherEntry.ItemKeys : $OtherEntry.Values).ToArray()
                    [Array]::Sort($Mine, [System.StringComparer]::Ordinal)
                    [Array]::Sort($Theirs, [System.StringComparer]::Ordinal)
                    $Same = [System.Linq.Enumerable]::SequenceEqual($Mine, $Theirs, [System.StringComparer]::Ordinal)

                    $Status = if (-not ($Entry.Comparable -and $OtherEntry.Comparable)) {
                        'Review'
                    } elseif ($Same) {
                        'Duplicate'
                    } elseif ($Entry.IsList -or $OtherEntry.IsList) {
                        'Review'
                    } else {
                        'Conflict'
                    }

                    $Rows.Add([PSCustomObject]@{
                            Status            = $Status
                            SettingName       = $Entry.Name
                            Category          = $Entry.Category
                            SettingId         = $SettingId
                            Template          = $Template.Name
                            TemplateValue     = $Entry.Display -join ', '
                            OtherPolicy       = $Other.Name
                            OtherPolicyType   = if ($Other.IsTemplate) { 'Selected template' } else { 'Tenant policy' }
                            OtherValue        = $OtherEntry.Display -join ', '
                            OtherAssignment   = $Other.Assignment
                            OtherExclude      = $Other.Exclude
                            WillBeOverwritten = (-not $Other.IsTemplate) -and $Other.Id -eq $Template.OverwritesId
                            OtherPolicyId     = $Other.Id
                            SortOrder         = $StatusOrder[$Status]
                        })
                }
            }
        }

        $Body = @{
            Results  = @($Rows | Sort-Object -Property SortOrder, SettingName, Template, OtherPolicy | Select-Object -ExcludeProperty SortOrder)
            Metadata = @{
                TemplatesChecked = $TemplateIds.Count
                PoliciesChecked  = $PolicyCount
                OverwriteTargets = @($OverwriteTargets)
            }
        }
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        Write-LogMessage -API 'IntuneConflictCheck' -tenant $TenantFilter -headers $Request.Headers -message "Failed to check Intune templates for conflicts: $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        $Body = @{ Results = Get-NormalizedError -Message $_.Exception.Message }
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
