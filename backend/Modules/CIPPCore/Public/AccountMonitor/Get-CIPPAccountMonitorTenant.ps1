function Get-CIPPAccountMonitorTenant {
    <#
    .SYNOPSIS
        Returns the tenants Account Monitoring is set to check: the included ones minus the excluded ones.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param($Config)

    if (-not $Config) {
        $SettingsTable = Get-CIPPTable -TableName 'Settings'
        $Config = Get-CIPPAzDataTableEntity @SettingsTable -Filter "PartitionKey eq 'AccountMonitor' and RowKey eq 'Config'"
    }
    if (-not $Config.IncludedTenants) { return }
    $Included = @(Expand-CIPPTenantGroups -TenantFilter @($Config.IncludedTenants | ConvertFrom-Json))
    if ($Included.Count -eq 0) { return }

    $Tenants = @(Get-Tenants)
    $Lookup = Get-CIPPTenantLookup -Tenants $Tenants
    $Skip = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    if ($Config.ExcludedTenants) {
        foreach ($Entry in @(Expand-CIPPTenantGroups -TenantFilter @($Config.ExcludedTenants | ConvertFrom-Json))) {
            $Tenant = $Lookup["$($Entry.value)"]
            if ($Tenant) { $null = $Skip.Add([string]$Tenant.customerId) }
        }
    }
    $Selected = if (@($Included.value) -contains 'AllTenants') {
        $Tenants
    } else {
        foreach ($Entry in $Included) { $Lookup["$($Entry.value)"] }
    }
    foreach ($Tenant in $Selected) {
        if ($Tenant.customerId -and $Skip.Add([string]$Tenant.customerId)) { $Tenant }
    }
}
