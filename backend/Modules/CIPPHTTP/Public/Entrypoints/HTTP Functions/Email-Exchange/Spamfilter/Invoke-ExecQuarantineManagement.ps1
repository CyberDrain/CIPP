function Invoke-ExecQuarantineManagement {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Exchange.SpamFilter.ReadWrite
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    # Interact with query parameters or the body of the request.
    try {
        $TenantFilter = $Request.Body.tenantFilter | Select-Object -First 1
        $ActionType = $Request.Body.Type | Select-Object -First 1
        $AllowSender = $Request.Body.AllowSender -eq $true
        $RecipientAddresses = @($Request.Body.RecipientAddress | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        $UserRecipients = @(
            $RecipientAddresses |
                ForEach-Object { $_ -split '[,;]' } |
                ForEach-Object { $_.Trim() } |
                Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
                Select-Object -Unique
        )
        $params = @{}

        if ($Request.Body.Identity -is [string]) {
            $params['Identity'] = $Request.Body.Identity
        } else {
            $params['Identities'] = $Request.Body.Identity
            # For -Identities, Exchange requires -Identity to be present, but ignores its value.
            $params['Identity'] = '000'
        }

        # Delete is a separate cmdlet; Release-QuarantineMessage only accepts Release/Request/Approve/Deny.
        if ($ActionType -eq 'Delete') {
            $Cmdlet = 'Delete-QuarantineMessage'
        } else {
            $Cmdlet = 'Release-QuarantineMessage'
            if ($ActionType -eq 'Release') {
                $params['ReleaseToAll'] = $true
            } else {
                $params['ActionType'] = $ActionType
                if ($ActionType -eq 'Deny' -and $UserRecipients.Count -gt 0) {
                    $params['User'] = $UserRecipients
                }
            }
        }
        New-ExoRequest -tenantid $TenantFilter -cmdlet $Cmdlet -cmdParams $params
        $AllowSenderError = $null

        # The -AllowSender switch fails in the REST API, and a spam policy allow list bypasses the whole policy: use the Tenant Allow/Block List.
        if ($AllowSender) {
            try {
                $SenderAddress = $Request.Body.SenderAddress
                if ([string]::IsNullOrEmpty($SenderAddress) -and $Request.Body.Identity -is [string]) {
                    $SenderAddress = (New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-QuarantineMessage' -cmdParams @{ Identity = $Request.Body.Identity }).SenderAddress
                }
                if ($SenderAddress -isnot [string] -or [string]::IsNullOrWhiteSpace($SenderAddress)) {
                    throw 'The sender of the message could not be determined.'
                }
                # An entry for the whole domain covers the address too, and a block always wins over an allow.
                $Covering = $SenderAddress, ($SenderAddress -split '@')[-1]
                $Existing = @(New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-TenantAllowBlockListItems' -cmdParams @{ ListType = 'Sender' }).Where({ $_.Value -in $Covering })
                $Blocked = $Existing.Where({ $_.Action -eq 'Block' })
                if ($Blocked.Count -gt 0) {
                    throw "$($Blocked[0].Value) is on the Tenant Allow/Block List as blocked. Remove that entry first."
                }
                if ($Existing.Count -eq 0) {
                    $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'New-TenantAllowBlockListItems' -cmdParams @{
                        Entries     = @($SenderAddress)
                        ListType    = 'Sender'
                        Allow       = $true
                        RemoveAfter = 45
                        Notes       = 'Allowed from quarantine release in CIPP'
                    }
                    Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "Added $SenderAddress to the Tenant Allow/Block List as an allowed sender" -Sev 'Info'
                }
            } catch {
                $ErrorMessage = Get-CippException -Exception $_
                $AllowSenderError = "Failed to add sender to the Tenant Allow/Block List: $($ErrorMessage.NormalizedError)"
                Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $AllowSenderError -Sev 'Error' -LogData $ErrorMessage
            }
        }

        if ($AllowSenderError) {
            $Results = [pscustomobject]@{'Results' = @(
                    @{ resultText = "Successfully processed $($Request.Body.Identity)"; state = 'success' }
                    @{ resultText = $AllowSenderError; state = 'error' }
                )
            }
            $StatusCode = [HttpStatusCode]::MultiStatus
        } else {
            $Results = [pscustomobject]@{'Results' = "Successfully processed $($Request.Body.Identity)" }
            $StatusCode = [HttpStatusCode]::OK
        }
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "Successfully processed Quarantine ID $($Request.Body.Identity)" -Sev 'Info'
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "Quarantine Management failed: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
        $Results = [pscustomobject]@{'Results' = "Failed. $($ErrorMessage.NormalizedError)" }
        $StatusCode = [HttpStatusCode]::InternalServerError
    }
    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Results
        })

}
