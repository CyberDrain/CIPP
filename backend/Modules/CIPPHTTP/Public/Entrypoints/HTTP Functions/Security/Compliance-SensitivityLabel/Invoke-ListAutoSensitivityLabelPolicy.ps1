Function Invoke-ListAutoSensitivityLabelPolicy {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Security.SensitivityLabel.Read
    .DESCRIPTION
        Lists the Purview auto-labeling policies of a tenant: the label each one applies, whether it is on, in simulation or off, the simulation result, the locations it covers, whether it replaces labels people chose, and its rules with their conditions in plain words. Tenants without an auto-labeling licence get a plain message.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $TenantFilter = $Request.Query.tenantFilter

    $ModeWords = @{
        'TestWithoutNotifications' = 'Simulation'
        'Enable'                   = 'On'
        'Disable'                  = 'Off'
        'PendingDeletion'          = 'Being deleted'
    }
    $SimulationWords = @{
        'Completed'           = 'Simulation finished'
        'NotCompleted'        = 'Simulation running or not started'
        'JobSubmissionFailed' = 'Simulation could not start'
    }
    $WorkloadWords = @{
        'Exchange'            = 'Exchange'
        'SharePoint'          = 'SharePoint'
        'OneDriveForBusiness' = 'OneDrive'
    }
    $Locations = @(
        @{ Field = 'Exchange'; Plural = 'mailboxes'; Single = 'mailbox' }
        @{ Field = 'SharePoint'; Plural = 'sites'; Single = 'site' }
        @{ Field = 'OneDrive'; Plural = 'accounts'; Single = 'account' }
    )
    $GroupWords = @{ 'And' = 'All of these:'; 'Or' = 'Any of these:'; 'Not' = 'Except:' }

    try {
        $Capabilities = Get-CIPPTenantCapabilities -TenantFilter $TenantFilter -ErrorAction Stop
        if (-not $Capabilities.MIP_S_CLP2) {
            return ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::BadRequest
                    Body       = @('Auto-labeling is not available for this tenant. It needs Microsoft 365 E5, Microsoft 365 E5 Compliance, Microsoft 365 E5 Information Protection and Governance, Office 365 E5 or the Microsoft Purview Suite.')
                })
        }

        $Labels = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-Label' -Compliance -ErrorAction Stop
        $Policies = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-AutoSensitivityLabelPolicy' -cmdParams @{ IncludeTestModeResults = $true } -Compliance -ErrorAction Stop
        $AllRules = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-AutoSensitivityLabelRule' -Compliance -ErrorAction Stop

        $LabelsByKey = @{}
        foreach ($Label in $Labels) {
            foreach ($Key in @($Label.Guid, $Label.ImmutableId, $Label.Name)) {
                if ($Key -and -not $LabelsByKey.ContainsKey("$Key")) { $LabelsByKey["$Key"] = $Label }
            }
        }

        $RulesByPolicy = @{}
        foreach ($Rule in $AllRules) {
            foreach ($Key in @($Rule.Policy, $Rule.ParentPolicyName)) {
                if (-not $Key) { continue }
                if (-not $RulesByPolicy.ContainsKey("$Key")) { $RulesByPolicy["$Key"] = [System.Collections.Generic.List[object]]::new() }
                $RulesByPolicy["$Key"].Add($Rule)
            }
        }

        $GraphRequest = foreach ($Policy in $Policies) {
            $LabelPath = $Policy.LabelDisplayName ?? $Policy.ApplySensitivityLabel
            $Label = $LabelsByKey["$($Policy.ApplySensitivityLabel)"]
            if ($Label) {
                $LabelPath = $Label.DisplayName
                $Parent = if ($Label.ParentId) { $LabelsByKey["$($Label.ParentId)"] }
                if ($Parent) { $LabelPath = '{0} / {1}' -f $Parent.DisplayName, $Label.DisplayName }
            }

            $Row = [ordered]@{
                Name                         = $Policy.Name
                Comment                      = $Policy.Comment
                Status                       = $ModeWords["$($Policy.Mode)"] ?? $Policy.Mode
                Mode                         = $Policy.Mode
                Label                        = $LabelPath
                Priority                     = $Policy.Priority
                SimulationStatus             = $SimulationWords["$($Policy.TestModeStatus)"] ?? $Policy.TestModeStatus
                SimulationCompleted          = $Policy.TestModeStatus -eq 'Completed'
                LastSimulationCompletionDate = $Policy.LastSimulationCompletionDate
                ItemsMatchedInSimulation     = if ($Policy.TestModeStatus -eq 'Completed') { $Policy.ItemsMatchedDuringTestMode }
            }

            $SenderFilters = [System.Collections.Generic.List[string]]::new()
            $OneDriveFiltered = $false
            foreach ($Filter in @(
                    @{ Field = 'ExchangeSender'; Words = 'Only mail from' }
                    @{ Field = 'ExchangeSenderMemberOf'; Words = 'Only mail from members of' }
                    @{ Field = 'ExchangeSenderException'; Words = 'Not mail from' }
                    @{ Field = 'ExchangeSenderMemberOfException'; Words = 'Not mail from members of' }
                    @{ Field = 'OneDriveSharedBy'; Words = 'Only items shared by' }
                    @{ Field = 'OneDriveSharedByMemberOf'; Words = 'Only items shared by members of' }
                    @{ Field = 'ExceptIfOneDriveSharedBy'; Words = 'Not items shared by' }
                    @{ Field = 'ExceptIfOneDriveSharedByMemberOf'; Words = 'Not items shared by members of' }
                )) {
                $Entries = @($Policy."$($Filter.Field)").Where({ $_ })
                if ($Entries.Count -eq 0) { continue }
                $SenderFilters.Add(('{0}: {1}' -f $Filter.Words, ($Entries -join ', ')))
                if ($Filter.Field -like '*OneDrive*') { $OneDriveFiltered = $true }
            }

            $AdaptiveScopes = [System.Collections.Generic.List[string]]::new()
            foreach ($Location in $Locations) {
                $Included = @($Policy."$($Location.Field)Location").Where({ $_ })
                $Excluded = @($Policy."$($Location.Field)LocationException").Where({ $_ })
                $Row[$Location.Field] = if ($Included -contains 'All' -and $Excluded.Count -gt 0) {
                    'All except {0}' -f $Excluded.Count
                } elseif ($Included -contains 'All') {
                    'All'
                } elseif ($Included.Count -eq 1) {
                    "1 $($Location.Single)"
                } elseif ($Included.Count -gt 1) {
                    '{0} {1}' -f $Included.Count, $Location.Plural
                } else {
                    'Not included'
                }
                if ($Location.Field -eq 'OneDrive' -and $OneDriveFiltered -and $Row['OneDrive'] -ne 'Not included') { $Row['OneDrive'] += ' (only items shared by certain people)' }
                foreach ($Scope in @($Policy."$($Location.Field)AdaptiveScopes").Where({ $_ })) { $AdaptiveScopes.Add("$($Location.Field): $($Scope.Name ?? $Scope)") }
            }
            $Row['AdaptiveScopes'] = @($AdaptiveScopes)

            $Row['SenderFilters'] = @($SenderFilters)
            $AdministrativeUnits = [System.Collections.Generic.List[string]]::new()
            $Constraints = if ($Policy.PolicyConstraints -is [string]) { try { $Policy.PolicyConstraints | ConvertFrom-Json -ErrorAction Stop } catch { $null } } else { $Policy.PolicyConstraints }
            foreach ($Source in @($Policy.PolicyRBACScopes), @($Constraints.AdministrativeUnit)) {
                foreach ($Entry in $Source) {
                    if ($Entry -and -not $AdministrativeUnits.Contains("$Entry")) { $AdministrativeUnits.Add("$Entry") }
                }
            }
            $Row['AdministrativeUnits'] = @($AdministrativeUnits)

            $OverwriteWorkloads = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($Entry in @($Policy.ApplySensitivityLabelOverwriteWorkloads)) {
                foreach ($Workload in "$Entry".Split(',')) { if ($Workload.Trim()) { $null = $OverwriteWorkloads.Add($Workload.Trim()) } }
            }
            $Row['ReplacesExistingLabels'] = if ($OverwriteWorkloads.Contains('Exchange') -and $OverwriteWorkloads.Contains('SharePoint') -and $OverwriteWorkloads.Contains('OneDriveForBusiness')) {
                'Replaces lower-priority labels everywhere, including ones people chose'
            } elseif ("$($Policy.OverwriteLabel)" -eq 'True' -and $OverwriteWorkloads.Contains('Exchange')) {
                'Replaces lower-priority labels on email, including ones people chose'
            } else {
                'Replaces only lower-priority labels applied automatically'
            }

            $Rules = [System.Collections.Generic.List[object]]::new()
            $RulesInWords = [System.Collections.Generic.List[string]]::new()
            $RuleWorkloads = [System.Collections.Generic.List[string]]::new()
            foreach ($Rule in ($RulesByPolicy["$($Policy.Guid)"] ?? $RulesByPolicy["$($Policy.Name)"])) {
                $Conditions = [System.Collections.Generic.List[string]]::new()
                if ($Rule.AdvancedRule) {
                    $Parsed = [CIPP.CippJson]::ConvertFromJson([string]$Rule.AdvancedRule)
                    $Stack = [System.Collections.Generic.Stack[object]]::new()
                    if ($Parsed.Condition) { $Stack.Push(@{ Node = $Parsed.Condition; Depth = 0 }) }
                    while ($Stack.Count -gt 0) {
                        $Item = $Stack.Pop()
                        $Node = $Item.Node
                        $Indent = '  ' * $Item.Depth
                        if ($null -ne $Node.PSObject.Properties['SubConditions']) {
                            $Children = @($Node.SubConditions).Where({ $_ })
                            $Depth = $Item.Depth
                            if ($Node.Operator -eq 'Not' -or $Children.Count -gt 1) {
                                $Conditions.Add($Indent + ($GroupWords["$($Node.Operator)"] ?? "$($Node.Operator):"))
                                $Depth++
                            }
                            for ($i = $Children.Count - 1; $i -ge 0; $i--) { $Stack.Push(@{ Node = $Children[$i]; Depth = $Depth }) }
                        } elseif ($Node.ConditionName -eq 'ContentContainsSensitiveInformation') {
                            $Sets = [System.Collections.Generic.List[object]]::new()
                            $FlatTypes = [System.Collections.Generic.List[object]]::new()
                            $AcrossGroups = 'Or'
                            foreach ($Entry in @($Node.Value).Where({ $_ })) {
                                if ($null -ne $Entry.PSObject.Properties['Groups']) {
                                    $AcrossGroups = $Entry.Operator ?? 'And'
                                    foreach ($Group in @($Entry.Groups)) { $Sets.Add(@{ Operator = $Group.Operator ?? 'Or'; Types = @($Group.Sensitivetypes) }) }
                                } else {
                                    $FlatTypes.Add($Entry)
                                }
                            }
                            if ($FlatTypes.Count -gt 0) { $Sets.Add(@{ Operator = 'Or'; Types = @($FlatTypes) }) }
                            $SetDepth = $Item.Depth
                            if ($Sets.Count -gt 1) {
                                $Conditions.Add($Indent + $GroupWords[$AcrossGroups])
                                $SetDepth++
                            }
                            foreach ($Set in $Sets) {
                                $Texts = foreach ($Type in $Set.Types) {
                                    $Details = [System.Collections.Generic.List[string]]::new()
                                    if ($Type.Classifiertype -eq 'MLModel') {
                                        $Details.Add('trainable classifier')
                                    } else {
                                        if ($Type.Confidencelevel) { $Details.Add("$($Type.Confidencelevel) confidence") }
                                        $Low = if ($null -ne $Type.Mincount) { $Type.Mincount -as [int] } else { 1 }
                                        $High = if ($null -ne $Type.Maxcount) { $Type.Maxcount -as [int] } else { -1 }
                                        if ($High -ge 0 -and $Low -eq $High) {
                                            $Details.Add("exactly $High instance$(if ($High -eq 1) { '' } else { 's' })")
                                        } elseif ($High -ge 0) {
                                            $Details.Add("$Low to $High instances")
                                        } elseif ($Low -gt 1) {
                                            $Details.Add("$Low or more instances")
                                        }
                                    }
                                    $TypeName = $Type.Name ?? $Type.Id
                                    if ($Details.Count -gt 0) { '{0} ({1})' -f $TypeName, ($Details -join ', ') } else { $TypeName }
                                }
                                $Prefix = if (@($Texts).Count -eq 1) { 'Contains' } elseif ($Set.Operator -eq 'And') { 'Contains all of' } else { 'Contains any of' }
                                $Conditions.Add(('{0}{1}: {2}' -f ('  ' * $SetDepth), $Prefix, (@($Texts) -join ', ')))
                            }
                        } else {
                            $Values = foreach ($Value in @($Node.Value)) {
                                if ($Value -is [string] -or $Value -is [ValueType]) { "$Value" } else { ConvertTo-Json -InputObject $Value -Compress -Depth 5 }
                            }
                            $Conditions.Add(('{0}{1}: {2}' -f $Indent, $Node.ConditionName, ($Values -join ', ')))
                        }
                    }
                }
                $Workload = $WorkloadWords["$($Rule.LogicalWorkload)"] ?? $Rule.LogicalWorkload
                $Enabled = -not $Rule.Disabled
                $Rules.Add([PSCustomObject]@{
                        Name       = $Rule.Name
                        Workload   = $Workload
                        Enabled    = $Enabled
                        Conditions = @($Conditions)
                    })
                $RulesInWords.Add(('{0} ({1}{2})' -f $Rule.Name, $Workload, $(if ($Enabled) { '' } else { ', turned off' })))
                foreach ($Line in $Conditions) { $RulesInWords.Add("  $Line") }
                if (-not $RuleWorkloads.Contains($Workload)) { $RuleWorkloads.Add($Workload) }
            }
            $Row['RuleCount'] = $Rules.Count
            $Row['RulesSummary'] = if ($Rules.Count -eq 0) { 'No rules' } else { '{0} rule{1} ({2})' -f $Rules.Count, $(if ($Rules.Count -eq 1) { '' } else { 's' }), ($RuleWorkloads -join ', ') }
            $Row['Rules'] = @($Rules)
            $Row['RulesInWords'] = @($RulesInWords)
            $Row['WhenChangedUTC'] = $Policy.WhenChangedUTC
            $Row['Guid'] = $Policy.Guid
            [PSCustomObject]$Row
        }
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-NormalizedError -Message $_.Exception.Message
        $StatusCode = [HttpStatusCode]::InternalServerError
        $GraphRequest = $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @($GraphRequest)
        })
}
