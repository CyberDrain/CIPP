Function Invoke-ExecSetSecurityAlert {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Security.Alert.ReadWrite
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers


    # Interact with query parameters or the body of the request.
    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
    $AlertFilter = $Request.Query.GUID ?? $Request.Body.GUID
    $Status = $Request.Query.Status ?? $Request.Body.Status
    $Classification = $Request.Query.Classification ?? $Request.Body.Classification
    $Determination = $Request.Query.Determination ?? $Request.Body.Determination

    if ($Classification -and -not $Determination) {
        $Result = "Choose a determination to go with the classification. Alert $AlertFilter was not changed."
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Warning'
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = $Result }
            })
    }

    $BodyObject = [ordered]@{}
    $Changes = [System.Collections.Generic.List[string]]::new()
    if ($Status) {
        $BodyObject['status'] = $Status
        $Changes.Add("status $Status")
    }
    if ($Classification) {
        $BodyObject['classification'] = $Classification
        $BodyObject['determination'] = $Determination
        $Changes.Add("classification $Classification $Determination")
    }
    $AssignBody = ConvertTo-Json -Compress -InputObject $BodyObject

    try {
        $null = New-GraphPOSTRequest -uri "https://graph.microsoft.com/beta/security/alerts_v2/$AlertFilter" -type PATCH -tenantid $TenantFilter -body $AssignBody
        $Result = "Set alert $AlertFilter to $($Changes -join ', ')"
        Write-LogMessage -headers $Headers -API $APIName -tenant $($TenantFilter) -message $Result -Sev 'Info'
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to update alert $($AlertFilter): $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant $($TenantFilter) -message $Result -Sev 'Error' -LogData $ErrorMessage
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{Results = $Result }
        })

}
