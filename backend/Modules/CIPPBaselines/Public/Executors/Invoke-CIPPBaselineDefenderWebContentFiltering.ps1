function Invoke-CIPPBaselineDefenderWebContentFiltering {
    <#
    .SYNOPSIS
        Executor for DefenderWebContentFiltering: sends the writes the prepare hook planned, and nothing else.
    .DESCRIPTION
        $Current.plan lists the writes to the Defender portal host the policies were collected from: PUT moves
        categories in CIPP's policy, DELETE removes it and POST creates it. A DELETE answered Forbidden means
        the policy is already gone, or that CIPP has no access, which the POST then shows. If a POST after a DELETE is refused, the error says the policy was removed.
        Each write is followed by a short wait, because Defender lists it only about a second later.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param($Remediate, $TenantFilter, $Current)

    if ($Current.otherPolicy) { throw $Current.otherPolicy }
    if (-not $Current.plan.Count) { return [PSCustomObject]@{ Changed = $false } }

    $Removed = $false
    foreach ($Step in $Current.plan) {
        $Path = if ($Step.method -eq 'DELETE') { 'policies' } else { 'policy' }
        $Payload = $Step.method -eq 'DELETE' ? @($Step.body) : $Step.body
        # The write helper expands %variables% in a body; a policy that is sent back keeps its own text
        $Body = (ConvertTo-Json -InputObject $Payload -Depth 5 -Compress).Replace('%', '\u0025')
        try {
            $null = New-GraphPOSTRequest -uri "https://$($Step.host)/api/cloud/portal/webcategory/$Path" -tenantid $TenantFilter -type $Step.method -body $Body -scope 'https://api.securitycenter.windows.com/.default'
        } catch {
            $Reason = $_.Exception.Message
            if ($Reason -eq 'Forbidden') {
                if ($Step.method -eq 'DELETE') { continue }
                $Reason = 'Defender answered Forbidden: the CIPP service account may not manage security settings in this tenant'
            }
            if ($Removed) {
                throw "CIPP's policy 'CIPP Web Content Filtering' was removed to create it again, and Defender refused the new one: $Reason. The tenant has no CIPP policy until the next run creates it."
            }
            throw $Reason
        }
        if ($Step.method -eq 'DELETE') { $Removed = $true }
        # Defender lists a change about a second after it answers: before that it refuses the same name again
        Start-Sleep -Seconds 3
    }
}
