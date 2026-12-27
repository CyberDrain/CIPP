function Invoke-CIPPBaselineAuditLogRetentionPolicy {
    <#
    .SYNOPSIS
        AuditLogRetentionPolicy executor: updates the named audit log retention policy, or
        creates it covering every record type when it does not exist.
    .DESCRIPTION
        Set first and New on "policy not found", so a cache that predates an earlier create
        cannot cause a duplicate-name failure. Set requires RetentionDuration and Priority
        together. App-only: the delegated GDAP identity is not granted these cmdlets.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    $Name = "$($Remediate.policyName)".Trim()
    $Params = @{ RetentionDuration = "$($Remediate.retentionDuration)"; Priority = [int]$Remediate.priority }
    try {
        $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Set-UnifiedAuditLogRetentionPolicy' -cmdParams (@{ Identity = $Name } + $Params) -Compliance -AsApp -ErrorAction Stop
        $Action = 'Updated'
    } catch {
        if ($_.Exception.Message -notmatch 'ErrorPolicyNotFoundException') { throw }
        $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'New-UnifiedAuditLogRetentionPolicy' -cmdParams (@{ Name = $Name; Description = 'Retains all audit log records. Managed by CIPP.' } + $Params) -Compliance -AsApp -ErrorAction Stop
        $Action = 'Created'
    }
    Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "$Action audit log retention policy '$Name': $($Params.RetentionDuration), priority $($Params.Priority)." -Sev 'Info'
}
