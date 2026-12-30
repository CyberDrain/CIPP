function Get-CIPPSimulationCache {
    <#
    .SYNOPSIS
        Reads one CIPPDb cache type for a tenant, collecting it first when it is empty.
    .DESCRIPTION
        The same collect-on-miss rule the Baselines engine applies: a tenant whose cache for a type was
        never collected must not read as "nothing there".
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$TenantFilter,
        [Parameter(Mandatory = $true)][string]$Type,
        $Fields
    )

    $Read = { New-CIPPDbRequest -TenantFilter $TenantFilter -Type $Type -Fields $Fields -PageSize 1000 | & { process { if ($_) { $_ } } } }

    $Rows = @(& $Read)
    $CollectedEmpty = $Rows.Count -eq 0 -and @(Get-CIPPDbItem -TenantFilter $TenantFilter -Type $Type -CountsOnly | Where-Object { [int]$_.DataCount -eq 0 }).Count -gt 0
    if ($Rows.Count -eq 0 -and -not $CollectedEmpty) {
        $Collector = Get-Command -Name "Set-CIPPDBCache$Type" -ErrorAction SilentlyContinue
        if ($Collector) {
            try {
                $null = & $Collector -TenantFilter $TenantFilter
                $Rows = @(& $Read)
            } catch {
                Write-Information "Get-CIPPSimulationCache: collecting '$Type' for $TenantFilter failed - $($_.Exception.Message)"
            }
        }
    }
    foreach ($Row in $Rows) { $Row }
}
