function Get-CIPPAccountMonitorTenant {
    <#
    .SYNOPSIS
        Returns each tenant Account Monitoring covers, with the settings that apply to it and where they come from.
    .DESCRIPTION
        A tenant's own settings win over a tenant group's, which win over All Tenants. A tenant in two groups
        that both have settings is returned as a Conflict with no settings.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param()

    $SettingsTable = Get-CIPPTable -TableName 'Settings'
    $Own = @{}
    $Groups = [System.Collections.Generic.List[object]]::new()
    $All = $null
    foreach ($Entry in Get-CIPPAzDataTableEntity @SettingsTable -Filter "PartitionKey eq 'AccountMonitor'") {
        switch ($Entry.Type) {
            'Tenant' { $Own[[string]$Entry.RowKey] = $Entry }
            'Group' { $Groups.Add($Entry) }
            'AllTenants' { $All = $Entry }
        }
    }
    if ($Own.Count -eq 0 -and $Groups.Count -eq 0 -and -not $All) { return }

    $ByGroup = @{}
    foreach ($Group in $Groups) {
        foreach ($Member in @(Expand-CIPPTenantGroups -TenantFilter @([pscustomobject]@{ type = 'Group'; value = $Group.RowKey }))) {
            $Id = [string]$Member.addedFields.customerId
            if (-not $Id) { continue }
            if (-not $ByGroup[$Id]) { $ByGroup[$Id] = [System.Collections.Generic.List[object]]::new() }
            $ByGroup[$Id].Add($Group)
        }
    }

    foreach ($Tenant in Get-Tenants) {
        $Id = [string]$Tenant.customerId
        $Matched = $ByGroup[$Id]
        $Source, $Entry = if ($Own[$Id]) {
            'Tenant', $Own[$Id]
        } elseif ($Matched.Count -gt 1) {
            'Conflict', $null
        } elseif ($Matched.Count -eq 1) {
            'Group', $Matched[0]
        } elseif ($All) {
            'AllTenants', $All
        } else {
            continue
        }
        [pscustomobject]@{
            Tenant   = $Tenant
            Source   = $Source
            Settings = $Entry
            Groups   = @($Matched.Label)
        }
    }
}
