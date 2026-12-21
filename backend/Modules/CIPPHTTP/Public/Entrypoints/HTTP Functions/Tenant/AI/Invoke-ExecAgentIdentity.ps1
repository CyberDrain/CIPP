function Invoke-ExecAgentIdentity {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.AI.ReadWrite
    .DESCRIPTION
        Enables, disables or attests an Entra agent identity, or adds sponsors to it. Attesting resets its attestation
        clock under the tenant's agent lifecycle policy. AddSponsors takes SponsorIds (user or group ids, or
        { value } objects); with ReplaceSponsors it then removes every other sponsor, so the agent is never left
        without one.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
    $Id = $Request.Query.Id ?? $Request.Body.Id
    $Action = $Request.Query.Action ?? $Request.Body.Action
    $Name = $Request.Body.displayName ?? $Id
    $SponsorIds = @(foreach ($Sponsor in @($Request.Body.SponsorIds)) { if ($null -ne $Sponsor) { "$($Sponsor.value ?? $Sponsor)" } })

    if (-not $TenantFilter -or -not (Test-IsGuid -String "$Id") -or $Action -notin @('Enable', 'Disable', 'Attest', 'AddSponsors')) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'tenantFilter, an agent identity Id (GUID) and Action (Enable, Disable, Attest or AddSponsors) are required' } })
    }
    if ($Action -eq 'AddSponsors' -and ($SponsorIds.Count -eq 0 -or @($SponsorIds).Where({ -not (Test-IsGuid -String $_) }).Count -gt 0)) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Select at least one user or group to sponsor the agent' } })
    }

    $Uri = "https://graph.microsoft.com/v1.0/servicePrincipals/$Id/microsoft.graph.agentIdentity"
    try {
        if ($Action -eq 'Attest') {
            $null = New-GraphPOSTRequest -uri "$Uri/microsoft.graph.identityGovernance.attest" -tenantid $TenantFilter -type POST -body '{}' -AsApp $true
            $Result = "Attested agent identity $Name"
        } elseif ($Action -eq 'AddSponsors') {
            $Existing = @(New-GraphGetRequest -uri "$Uri/sponsors?`$select=id" -tenantid $TenantFilter -AsApp $true).id
            $Requests = [System.Collections.Generic.List[object]]::new()
            foreach ($SponsorId in $SponsorIds) {
                if ($SponsorId -in $Existing) { continue }
                $Requests.Add(@{ id = "add|$SponsorId"; method = 'POST'; url = "servicePrincipals/$Id/microsoft.graph.agentIdentity/sponsors/`$ref"; headers = @{ 'Content-Type' = 'application/json' }; body = @{ '@odata.id' = "https://graph.microsoft.com/v1.0/directoryObjects/$SponsorId" } })
            }
            # Adds go first and removals only run once every add landed, so the agent always keeps a sponsor.
            $Failed = @()
            if ($Requests.Count -gt 0) {
                $Failed = @(New-GraphBulkRequest -tenantid $TenantFilter -Requests $Requests.ToArray() -Version 'v1.0' -asapp $true).Where({ [int]$_.status -ge 300 })
            }
            $Removed = 0
            if ($Request.Body.ReplaceSponsors -eq $true -and $Failed.Count -eq 0) {
                $Removals = @(foreach ($OldId in $Existing) {
                        if ($OldId -notin $SponsorIds) { @{ id = "remove|$OldId"; method = 'DELETE'; url = "servicePrincipals/$Id/microsoft.graph.agentIdentity/sponsors/$OldId/`$ref" } }
                    })
                if ($Removals.Count -gt 0) {
                    $Failed = @(New-GraphBulkRequest -tenantid $TenantFilter -Requests $Removals -Version 'v1.0' -asapp $true).Where({ [int]$_.status -ge 300 })
                    $Removed = $Removals.Count - $Failed.Count
                }
            }
            if ($Failed.Count -gt 0) {
                throw "$(($Failed | ForEach-Object { $_.body.error.message }) -join '; ')"
            }
            $Result = "Updated sponsors of agent identity $Name ($($Requests.Count) added, $Removed removed)"
        } else {
            $Body = @{ accountEnabled = ($Action -eq 'Enable') } | ConvertTo-Json -Compress
            $null = New-GraphPOSTRequest -uri $Uri -tenantid $TenantFilter -type PATCH -body $Body -AsApp $true
            $Result = "$($Action)d agent identity $Name"
        }
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Info'
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "$Action failed for agent identity $Name`: $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Error' -LogData $ErrorMessage
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
