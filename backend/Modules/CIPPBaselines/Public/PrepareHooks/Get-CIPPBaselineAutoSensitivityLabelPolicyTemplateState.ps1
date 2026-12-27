function Get-CIPPBaselineAutoSensitivityLabelPolicyTemplateState {
    <#
    .SYNOPSIS
        Prepare hook for AutoSensitivityLabelPolicyTemplate: grades this instance's auto-labeling policy against its template from the cache.
    .DESCRIPTION
        One instance grades ONE template, resolved from the AutoSensitivityLabelPolicyTemplate partition. The template's label name is filled
        with the tenant's own variables (a variable without a value stays in the name, so the label reads as missing), then Compare-CIPPAutoSensitivityLabelPolicy grades the cached ExoLabels, ExoAutoLabelPolicies and
        ExoAutoLabelRules rows and works out the ordered writes; nothing here reads Microsoft. The policy is only treated as absent when the
        policy cache records an explicit zero count, a type that was never collected is No Data, a cached rule row without a Name (a warning
        Microsoft returned instead of rules) is left to the compare, which ignores it, and two templates in this tenant's baselines describing one policy write nothing.
        The policy mode option (leave, simulation, on) is handed to the compare. The graded list carries the name, state, differing fields and,
        when nothing can be written, the reason. The compare's result rides on Current as remediation for the executor when it holds a write.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $Reference = $Item.Variables.autoSensitivityLabelPolicyTemplate
    $Reference = "$($Reference.value ?? $Reference)"
    if ([string]::IsNullOrWhiteSpace($Reference)) { return @{ Current = $null; ConfigError = $true } }

    $ModeOption = $Item.Variables.policyMode
    $ModeOption = "$($ModeOption.value ?? $ModeOption)".ToLowerInvariant()
    $PolicyMode = switch ($ModeOption) {
        { $_ -in @('', 'leave') } { 'Leave' }
        'simulation' { 'Simulation' }
        'on' { 'On' }
        default { return @{ Current = $null; ConfigError = $true; NoDataReason = "the policy mode '$ModeOption' is not one of: leave as it is, keep in simulation, expect it on. Pick the policy mode again in the baseline." } }
    }

    $Table = Get-CippTable -tablename 'templates'
    $Template = $null
    $Twins = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $Rows = @(Get-CIPPAzDataTableEntity @Table -ErrorAction Stop -Filter "PartitionKey eq 'AutoSensitivityLabelPolicyTemplate'" -Property PartitionKey, RowKey, JSON)
    foreach ($Row in $Rows) {
        if ($Row.RowKey -eq $Reference) { $Template = $(try { $Row.JSON | ConvertFrom-Json -ErrorAction Stop } catch { $null }) }
    }
    if ($Template -isnot [System.Management.Automation.PSCustomObject] -or [string]::IsNullOrWhiteSpace($Template.Name)) {
        return @{ Current = $null; ConfigError = $true; NoDataReason = 'the selected auto-labeling policy template no longer exists in CIPP or cannot be read. Pick the template again in the baseline.' }
    }
    $Name = "$($Template.Name)"
    foreach ($Row in $Rows) {
        if ($Row.RowKey -eq $Reference -or -not $Row.JSON) { continue }
        $Other = $(try { $Row.JSON | ConvertFrom-Json -ErrorAction Stop } catch { $null })
        if ($Other.Name -eq $Name) { $null = $Twins.Add($Row.RowKey) }
    }
    if ($Twins.Count -gt 0) {
        foreach ($WorkItem in @(Get-CIPPBaselineWorkItems -TenantFilter $TenantFilter)) {
            if ($WorkItem.BaseName -ne 'AutoSensitivityLabelPolicyTemplate') { continue }
            $Applied = $WorkItem.Variables.autoSensitivityLabelPolicyTemplate
            if ($Twins.Contains("$($Applied.value ?? $Applied)")) {
                return @{ Current = $null; ConfigError = $true; NoDataReason = "another auto-labeling policy template in this tenant's baselines also describes auto-labeling policy '$Name', so nothing was written. Keep one template per auto-labeling policy." }
            }
        }
    }

    $TenantTemplate = $Template
    if ($Template.ApplySensitivityLabel -is [System.Management.Automation.PSCustomObject]) {
        $LabelName = [PSCustomObject]@{ DisplayName = Get-CIPPTextReplacement -TenantFilter $TenantFilter -Text ([string]$Template.ApplySensitivityLabel.DisplayName) }
        if ($Template.ApplySensitivityLabel.ParentDisplayName) {
            $LabelName.PSObject.Properties.Add([psnoteproperty]::new('ParentDisplayName', (Get-CIPPTextReplacement -TenantFilter $TenantFilter -Text ([string]$Template.ApplySensitivityLabel.ParentDisplayName))))
        }
        if (-not [string]::IsNullOrWhiteSpace($LabelName.DisplayName) -and (-not $Template.ApplySensitivityLabel.ParentDisplayName -or -not [string]::IsNullOrWhiteSpace($LabelName.ParentDisplayName))) {
            $TenantTemplate = $Template.PSObject.Copy()
            $TenantTemplate.ApplySensitivityLabel = $LabelName
        }
    }

    # Rules before policies: collecting the rules reruns the policy collector, so the policies are read after it.
    $Labels = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'ExoLabels' -Fields 'Name', 'DisplayName', 'Guid', 'ParentId', 'Mode')
    if ($Labels.Count -eq 0 -and -not (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'ExoLabels')) { return @{ Current = $null } }
    $Rules = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'ExoAutoLabelRules' -CollectorType 'ExoAutoLabelPolicies' -Fields 'Name', 'Guid', 'Policy', 'ParentPolicyName', 'LogicalWorkload', 'Disabled', 'AdvancedRule')
    if ($Rules.Count -eq 0) {
        $Count = $null
        foreach ($Meta in @(Get-CIPPDbItem -TenantFilter $TenantFilter -Type 'ExoAutoLabelRules' -CountsOnly)) { $Count = $Meta; break }
        if ($null -eq $Count) { return @{ Current = $null } }
        if ($null -eq $Count.DataCount -or [int64]$Count.DataCount -ne 0) {
            return @{ Current = $null; NoDataReason = "the cached auto-labeling rules of this tenant cannot be read, so CIPP cannot tell which rules auto-labeling policy '$Name' has. Nothing was written." }
        }
    }
    $Policies = @(@(New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'ExoAutoLabelPolicies' -Fields 'Name', 'Guid', 'Mode', 'ApplySensitivityLabel', 'OverwriteLabel', 'ApplySensitivityLabelOverwriteWorkloads', 'ExchangeLocation', 'ExchangeLocationException', 'SharePointLocation', 'SharePointLocationException', 'OneDriveLocation', 'OneDriveLocationException', 'ExchangeAdaptiveScopes', 'ExchangeAdaptiveScopesException', 'SharePointAdaptiveScopes', 'SharePointAdaptiveScopesException', 'OneDriveAdaptiveScopes', 'OneDriveAdaptiveScopesException', 'ExchangeSender', 'ExchangeSenderException', 'ExchangeSenderMemberOf', 'ExchangeSenderMemberOfException', 'PolicyRBACScopes', 'PolicyConstraints', 'OneDriveSharedBy', 'OneDriveSharedByMemberOf', 'ExceptIfOneDriveSharedBy', 'ExceptIfOneDriveSharedByMemberOf').Where({ $_ }))
    if ($Policies.Count -eq 0) {
        $Count = $null
        foreach ($Meta in @(Get-CIPPDbItem -TenantFilter $TenantFilter -Type 'ExoAutoLabelPolicies' -CountsOnly)) { $Count = $Meta; break }
        if ($null -eq $Count) { return @{ Current = $null } }
        if ($null -eq $Count.DataCount -or [int64]$Count.DataCount -ne 0) {
            return @{ Current = $null; NoDataReason = "the cached auto-labeling policies of this tenant cannot be read, so CIPP cannot tell whether auto-labeling policy '$Name' exists. Nothing was written." }
        }
    }
    foreach ($Row in @($Labels; $Policies)) {
        if (-not $Row.Guid) {
            return @{ Current = $null; NoDataReason = 'the cached labels and auto-labeling policies were collected before CIPP stored the fields this standard grades. They are refreshed with the next cache collection; nothing was written.' }
        }
    }

    $Comparison = $null
    try {
        $Comparison = Compare-CIPPAutoSensitivityLabelPolicy -Template $TenantTemplate -Labels $Labels -Policies $Policies -Rules $Rules -PolicyMode $PolicyMode -ErrorAction Stop
    } catch [System.ArgumentException] {
        return @{ Current = $null; ConfigError = $true; NoDataReason = $_.Exception.Message }
    } catch {
        return @{ Current = $null; NoDataReason = "Could not grade auto-labeling policy '$Name': $($_.Exception.Message)" }
    }

    $NonCompliant = @(if ($Comparison.State -ne 'InSync') {
            $Entry = [ordered]@{ Name = "$($Comparison.Name)"; State = "$($Comparison.State)"; Fields = @($Comparison.Differences) }
            if ($Comparison.State -notin @('Drift', 'Missing') -or -not $Comparison.Writes.Count) { $Entry['Reason'] = "$($Comparison.Message)" }
            [PSCustomObject]$Entry
        })
    $Current = [PSCustomObject]@{ nonCompliantAutoLabelPolicies = $NonCompliant }
    $Current.PSObject.Properties.Add([psnoteproperty]::new('remediation', $(if ($Comparison.Writes.Count) { $Comparison })))

    @{
        Expected = [PSCustomObject]@{ nonCompliantAutoLabelPolicies = @() }
        Current  = $Current
    }
}
