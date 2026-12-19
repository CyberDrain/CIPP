function Get-CIPPBaselineSensitivityLabelPolicyTemplateState {
    <#
    .SYNOPSIS
        Prepare hook for SensitivityLabelPolicyTemplate: grades this instance's label policy against its template from the cache.
    .DESCRIPTION
        One instance grades ONE template, resolved from the SensitivityLabelPolicyTemplate partition. Compare-CIPPSensitivityLabelPolicy
        grades the cached ExoLabels and ExoLabelPolicies rows and works out the one additive write; nothing here reads Microsoft.
        The policy is only treated as absent when the policy cache records an explicit zero count, rows collected before the
        cache carried Guid cannot be graded, and two templates in this tenant's baselines describing one policy write nothing.
        The graded list carries the name, state, differing fields and, when nothing can be written, the reason. The compare's
        result rides on Current as remediation for the executor when it holds a write.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $Reference = $Item.Variables.sensitivityLabelPolicyTemplate
    $Reference = "$($Reference.value ?? $Reference)"
    if ([string]::IsNullOrWhiteSpace($Reference)) { return @{ Current = $null; ConfigError = $true } }

    $Table = Get-CippTable -tablename 'templates'
    $Template = $null
    $Twins = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $Rows = @(Get-CIPPAzDataTableEntity @Table -ErrorAction Stop -Filter "PartitionKey eq 'SensitivityLabelPolicyTemplate'" -Property PartitionKey, RowKey, JSON)
    foreach ($Row in $Rows) {
        if ($Row.RowKey -eq $Reference) { $Template = $(try { $Row.JSON | ConvertFrom-Json -ErrorAction Stop } catch { $null }) }
    }
    if ($Template -isnot [System.Management.Automation.PSCustomObject] -or [string]::IsNullOrWhiteSpace($Template.Name)) {
        return @{ Current = $null; ConfigError = $true; NoDataReason = 'the selected label policy template no longer exists in CIPP or cannot be read. Pick the template again in the baseline.' }
    }
    $Name = "$($Template.Name)"
    foreach ($Row in $Rows) {
        if ($Row.RowKey -eq $Reference -or -not $Row.JSON) { continue }
        $Other = $(try { $Row.JSON | ConvertFrom-Json -ErrorAction Stop } catch { $null })
        if ($Other.Name -eq $Name) { $null = $Twins.Add($Row.RowKey) }
    }
    if ($Twins.Count -gt 0) {
        foreach ($WorkItem in @(Get-CIPPBaselineWorkItems -TenantFilter $TenantFilter)) {
            if ($WorkItem.BaseName -ne 'SensitivityLabelPolicyTemplate') { continue }
            $Applied = $WorkItem.Variables.sensitivityLabelPolicyTemplate
            if ($Twins.Contains("$($Applied.value ?? $Applied)")) {
                return @{ Current = $null; ConfigError = $true; NoDataReason = "another label policy template in this tenant's baselines also describes label policy '$Name', so nothing was written. Keep one template per label policy." }
            }
        }
    }

    # The baseline engine collects both declared caches; grading only reads their stored rows.
    $Labels = @(@(New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'ExoLabels' -Fields 'Name', 'DisplayName', 'Guid', 'ParentId', 'Mode').Where({ $_ }))
    if ($Labels.Count -eq 0 -and -not (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'ExoLabels')) { return @{ Current = $null } }
    $Policies = @(@(New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'ExoLabelPolicies' -Fields 'Name', 'Guid', 'Mode', 'Labels', 'Settings', 'ExchangeLocation', 'ExchangeLocationException', 'ModernGroupLocation', 'ModernGroupLocationException', 'PolicyRBACScopes', 'ExchangeAdaptiveScopes', 'ExchangeAdaptiveScopesException').Where({ $_ }))
    if ($Policies.Count -eq 0) {
        $Count = $null
        foreach ($Meta in @(Get-CIPPDbItem -TenantFilter $TenantFilter -Type 'ExoLabelPolicies' -CountsOnly)) { $Count = $Meta; break }
        if ($null -eq $Count) { return @{ Current = $null } }
        if ($null -eq $Count.DataCount -or [int64]$Count.DataCount -ne 0) {
            return @{ Current = $null; NoDataReason = "the cached label policies of this tenant cannot be read, so CIPP cannot tell whether label policy '$Name' exists. Nothing was written." }
        }
    }
    foreach ($Row in @($Labels; $Policies)) {
        if (-not $Row.Guid) {
            return @{ Current = $null; NoDataReason = 'the cached labels and label policies were collected before CIPP stored the fields this standard grades. They are refreshed with the next cache collection; nothing was written.' }
        }
    }

    $Comparison = $null
    try {
        $Comparison = Compare-CIPPSensitivityLabelPolicy -Template $Template -Labels $Labels -Policies $Policies -ErrorAction Stop
    } catch [System.ArgumentException] {
        return @{ Current = $null; ConfigError = $true; NoDataReason = $_.Exception.Message }
    } catch {
        return @{ Current = $null; NoDataReason = "Could not grade label policy '$Name': $($_.Exception.Message)" }
    }

    $NonCompliant = @(if ($Comparison.State -ne 'InSync') {
            $Entry = [ordered]@{ Name = "$($Comparison.Name)"; State = "$($Comparison.State)"; Fields = @($Comparison.Differences) }
            if (-not $Comparison.Write) { $Entry['Reason'] = "$($Comparison.Message)" }
            [PSCustomObject]$Entry
        })
    $Current = [PSCustomObject]@{ nonCompliantLabelPolicies = $NonCompliant }
    $Current.PSObject.Properties.Add([psnoteproperty]::new('remediation', $(if ($Comparison.Write) { $Comparison })))

    @{
        Expected = [PSCustomObject]@{ nonCompliantLabelPolicies = @() }
        Current  = $Current
    }
}
