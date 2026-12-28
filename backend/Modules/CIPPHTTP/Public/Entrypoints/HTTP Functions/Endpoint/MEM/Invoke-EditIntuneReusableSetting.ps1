function Invoke-EditIntuneReusableSetting {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Endpoint.MEM.ReadWrite
    .DESCRIPTION
        Updates the name, description and configuration of an existing Intune reusable setting in a tenant.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $TenantFilter = $Request.Body.tenantFilter
    # The id of the reusable setting in the tenant
    $ID = $Request.Body.ID
    $DisplayName = $Request.Body.displayName

    if (-not $TenantFilter) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'tenantFilter is required' }
            })
    }
    if (-not $ID) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'ID is required' }
            })
    }
    # The ID becomes part of the Graph URL, so nothing but a GUID may get through
    if (-not ("$ID" -as [guid])) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'ID must be a GUID' }
            })
    }
    if (-not $DisplayName) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'displayName is required' }
            })
    }
    if (-not $Request.Body.rawJSON) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'rawJSON is required' }
            })
    }

    # The setting as returned by ListIntuneReusableSettings. Only its configuration is used.
    $Setting = try { $Request.Body.rawJSON | ConvertFrom-Json -Depth 100 -ErrorAction Stop } catch { $null }
    if (-not $Setting.settingDefinitionId -or $Setting.settingInstance -isnot [pscustomobject]) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'rawJSON must be valid JSON with a settingDefinitionId and a settingInstance' }
            })
    }

    try {
        $Body = @{
            displayName         = $DisplayName
            # Leave empty to clear the description
            description         = "$($Request.Body.description)"
            settingDefinitionId = $Setting.settingDefinitionId
            settingInstance     = $Setting.settingInstance
        } | ConvertTo-Json -Depth 100 -Compress
        # Keep literal % signs, New-GraphPOSTRequest would replace %variables% in the existing configuration
        $Body = $Body.Replace('%', '\u0025')
        $null = New-GraphPOSTRequest -uri "https://graph.microsoft.com/beta/deviceManagement/reusablePolicySettings/$ID" -tenantid $TenantFilter -type PUT -body $Body

        $Result = "Updated reusable setting '$DisplayName'"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Info'
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to update reusable setting '$DisplayName': $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Error' -LogData $ErrorMessage
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
