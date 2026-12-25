function Invoke-CIPPBaselineBookings {
    <#
    .SYNOPSIS
        Bookings executor: sets the tenant's Bookings state, then the OWA mailbox policy and
        mailbox writes the prepare hook computed for who may create booking pages.
    .DESCRIPTION
        Policy writes come first and the tenant switch after them, both throwing on failure.
        Mailbox assignments continue past a failed mailbox and throw only when every one failed,
        so a policy created seconds earlier that Exchange cannot resolve yet is retried next run.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    if ($Current.createAllowPolicy -eq $true) {
        try {
            $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'New-OwaMailboxPolicy' -cmdParams @{ Name = 'CIPP-BookingsPageCreators' } -useSystemMailbox $true
        } catch {
            # The cache can predate a run that created the policy and then failed
            if ($_.Exception.Message -notmatch 'already exists') { throw }
        }
    }
    foreach ($Write in @($Current.policyWrites)) {
        if (-not $Write) { continue }
        $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Set-OwaMailboxPolicy' -cmdParams $Write -useSystemMailbox $true
    }
    # After the policies, so turning Bookings on never opens page creation to everyone first
    $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Set-OrganizationConfig' -cmdParams @{ BookingsEnabled = ($Remediate.enabled -eq $true) } -useSystemMailbox $true

    $MailboxWrites = @(@($Current.mailboxWrites).Where({ $_ }))
    if ($MailboxWrites.Count -eq 0) { return }
    $Cmdlets = @(foreach ($Write in $MailboxWrites) {
            @{ CmdletInput = @{ CmdletName = 'Set-CASMailbox'; Parameters = $Write }; OperationGuid = "$($Write.Identity)" }
        })
    $Results = @(New-ExoBulkRequest -tenantid $TenantFilter -cmdletArray $Cmdlets -useSystemMailbox $true -MaxConcurrency 16)
    # A write counts only when Exchange confirmed it: a batch that returned nothing is not a success.
    $Confirmed = @{}
    $Errors = [System.Collections.Generic.List[string]]::new()
    foreach ($Result in $Results) {
        if ($Result.error) { $Errors.Add("$($Result.OperationGuid ?? $Result.target) -> $($Result.error)") }
        elseif ($Result.OperationGuid) { $Confirmed["$($Result.OperationGuid)"] = $true }
    }
    $Failed = $MailboxWrites.Count - $Confirmed.Count
    if ($Failed -gt 0) {
        $Detail = if ($Errors.Count -gt 0) { $Errors[0..([Math]::Min(9, $Errors.Count - 1))] -join ' | ' } else { 'Exchange returned no result.' }
        Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "Bookings: $Failed of $($MailboxWrites.Count) OWA mailbox policy assignments failed. $Detail" -Sev 'Warning'
        if ($Confirmed.Count -eq 0) { throw "Bookings: all $($MailboxWrites.Count) OWA mailbox policy assignments failed. $Detail" }
    }
}
