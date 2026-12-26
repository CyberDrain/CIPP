function Invoke-RemoveDefenderWebFilteringPolicy {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Security.Defender.ReadWrite
    .SYNOPSIS
        Remove a Defender web content filtering policy from one tenant
    .DESCRIPTION
        Removes the Microsoft Defender web content filtering policy with exactly that name from one tenant, then reads the policies again to check that it is gone. A policy that is already gone counts as removed, so a retry is safe. A baseline that still assigns CIPP's own policy creates it again.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    # One tenant: its default domain or tenant id.
    $TenantFilter = $Request.Body.tenantFilter
    # The exact name of the policy to remove, including its letter case.
    $PolicyName = $Request.Body.PolicyName

    if ($TenantFilter -isnot [string] -or [string]::IsNullOrWhiteSpace($TenantFilter) -or $TenantFilter -eq 'AllTenants') {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'tenantFilter must name one tenant.' } })
    }
    if ($PolicyName -isnot [string] -or [string]::IsNullOrEmpty($PolicyName)) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'PolicyName is required.' } })
    }

    try {
        $Read = Get-CIPPDefenderWebFilteringPolicy -TenantFilter $TenantFilter
        $Policy = @($Read.policies).Where({ [string]::Equals($_.PolicyName, $PolicyName, [StringComparison]::Ordinal) }, 'First')
        if ($Policy.Count -eq 0) {
            $Result = "The policy '$PolicyName' is not on $TenantFilter any more, so there is nothing to remove."
        } else {
            # A delete by name alone can leave a broken policy behind, so the whole policy goes back
            $Body = (ConvertTo-Json -InputObject @($Policy[0]) -Depth 5 -Compress).Replace('%', '\u0025')
            $Refusal = $null
            try {
                $null = New-GraphPOSTRequest -uri "https://$($Read.portalHost)/api/cloud/portal/webcategory/policies" -tenantid $TenantFilter -type DELETE -body $Body -scope 'https://api.securitycenter.windows.com/.default'
            } catch {
                # Defender answers Forbidden for a name it does not have
                if ($_.Exception.Message -ne 'Forbidden') { throw }
                $Refusal = ' Defender answered Forbidden: check that the CIPP service account may manage security settings in this tenant.'
            }
            # Defender can list a removed policy for a few more seconds
            foreach ($Try in 1..5) {
                Start-Sleep -Seconds 2
                $Read = Get-CIPPDefenderWebFilteringPolicy -TenantFilter $TenantFilter
                $Left = @($Read.policies).Where({ [string]::Equals($_.PolicyName, $PolicyName, [StringComparison]::Ordinal) }, 'First').Count
                if (-not $Left) { break }
            }
            if ($Left) { throw "Defender still lists the policy '$PolicyName'.$Refusal" }
            $Result = "Removed the Defender web content filtering policy '$PolicyName' from $TenantFilter."
        }
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -sev Info

        # The baseline grades the stored copy, so it has to see the removal now
        try {
            $Row = [pscustomobject]@{ id = 'DefenderWebFiltering'; status = 'ok'; error = $null; portalHost = $Read.portalHost; defenderForBusiness = [bool](Get-CIPPTenantCapabilities -TenantFilter $TenantFilter).MDE_SMB; policies = @($Read.policies) }
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'DefenderWebFiltering' -Data @($Row) -AddCount -ErrorAction Stop
        } catch {
            Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "The stored Defender web content filtering data could not be updated: $($_.Exception.Message)" -sev Warning
        }
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to remove the Defender web content filtering policy '$PolicyName' from $($TenantFilter): $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -sev Error -LogData $ErrorMessage
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
