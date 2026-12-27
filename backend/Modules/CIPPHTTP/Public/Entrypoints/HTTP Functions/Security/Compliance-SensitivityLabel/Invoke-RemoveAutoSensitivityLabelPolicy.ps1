Function Invoke-RemoveAutoSensitivityLabelPolicy {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Security.SensitivityLabel.ReadWrite
    .DESCRIPTION
        Deletes the auto-labeling policy identified by its GUID, together with its rules. Microsoft shows the policy as being deleted for a few minutes. Labels already applied to files stay.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
    # Use the selected policy's GUID so a cached row cannot delete a replacement with the same name.
    $Guid = $Request.Query.Guid ?? $Request.Body.Guid

    $PolicyGuid = [guid]::Empty
    if (-not [guid]::TryParse([string]$Guid, [ref]$PolicyGuid) -or $PolicyGuid -eq [guid]::Empty) {
        Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message 'No valid auto-labeling policy GUID was given, so nothing was deleted.' -Sev Warning
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'A valid policy GUID is required.' }
            })
    }
    $Identity = $PolicyGuid.ToString()

    try {
        $Policy = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-AutoSensitivityLabelPolicy' -cmdParams @{ Identity = $Identity } -Compliance -ErrorAction Stop
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        if ("$($_.Exception.Message)" -match 'ManagementObjectNotFoundException') {
            Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message "Auto-labeling policy $Identity was not found, so nothing was deleted." -Sev Warning -LogData $ErrorMessage
            return ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::NotFound
                    Body       = @{ Results = 'This auto-labeling policy no longer exists in the selected tenant. Refresh the list and try again.' }
                })
        }
        $Result = "Could not read auto-labeling policy $Identity of $TenantFilter, so nothing was deleted: $($ErrorMessage.NormalizedError)"
        Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev Error -LogData $ErrorMessage
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::InternalServerError
                Body       = @{ Results = $Result }
            })
    }

    $Name = $Policy.Name
    if ($Policy.Mode -eq 'PendingDeletion') {
        Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message "Auto-labeling policy '$Name' is already being deleted, so nothing was deleted." -Sev Warning
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = "Auto-labeling policy '$Name' is already being deleted. Microsoft finishes it within a few minutes." }
            })
    }

    try {
        $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Remove-AutoSensitivityLabelPolicy' -cmdParams @{ Identity = $Identity; Confirm = $false } -Compliance -useSystemMailbox $true -ErrorAction Stop
        $Result = "Deleted auto-labeling policy '$Name' and its rules. It shows as being deleted for a few minutes. Labels already applied stay on files."
        Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to delete auto-labeling policy '$Name': $($ErrorMessage.NormalizedError)"
        Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Result -Sev Error -LogData $ErrorMessage
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
