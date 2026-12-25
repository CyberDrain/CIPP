function Invoke-CIPPBaselinePriorityAccountGroup {
    <#
    .SYNOPSIS
        PriorityAccountGroup executor: marks the selected members, then fails when the limit leaves any out.
    .DESCRIPTION
        The writes are the shared ExoBulkSweep. It returns quietly when there is nothing to write,
        which the engine would record as remediated, so members over the limit are thrown here.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param($Remediate, $TenantFilter, $Current)

    Invoke-CIPPBaselineExoBulkSweep -Remediate $Remediate -TenantFilter $TenantFilter -Current $Current
    $OverLimit = @($Current.overLimit)
    if ($OverLimit.Count -gt 0) {
        throw "Microsoft allows 250 priority accounts per organisation, so these group members were not marked: $($OverLimit -join ', ')"
    }
}
