Function Invoke-EditContact {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Exchange.Contact.ReadWrite
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers


    $TenantID = $Request.Body.tenantID

    try {
        # Extract contact information from the request body
        $contactInfo = $Request.Body

        # Build contact parameters with only provided values
        $bodyForSetContact = @{
            Identity = $contactInfo.ContactID
        }

        # Map of properties to check and add.
        # WindowsEmailAddress only updates the contact's 'mail' attribute (what the contacts list
        # displays). Mail routing follows ExternalEmailAddress, which is set via Set-MailContact
        # below - setting one without the other leaves the contact displaying one address while
        # still delivering to the old one.
        $ContactPropertyMap = @{
            'DisplayName'         = $contactInfo.displayName
            'WindowsEmailAddress' = $contactInfo.email
            'FirstName'           = $contactInfo.firstName
            'LastName'            = $contactInfo.LastName
            'Title'               = $contactInfo.Title
            'StreetAddress'       = $contactInfo.StreetAddress
            'PostalCode'          = $contactInfo.PostalCode
            'City'                = $contactInfo.City
            'StateOrProvince'     = $contactInfo.State
            'CountryOrRegion'     = $contactInfo.CountryOrRegion
            'Company'             = $contactInfo.Company
            'WebPage'             = $contactInfo.website
            'MobilePhone'         = $contactInfo.mobilePhone
            'Phone'               = $contactInfo.phone
        }

        # A field submitted blank is cleared, except these. Fields left out of the request stay as they are.
        $NeverCleared = @('DisplayName', 'WindowsEmailAddress', 'CountryOrRegion')
        $BodyNames = @{ StateOrProvince = 'State'; WebPage = 'website' }
        $BodyProperties = $contactInfo.PSObject.Properties.Name
        foreach ($Property in $ContactPropertyMap.GetEnumerator()) {
            if (![string]::IsNullOrWhiteSpace($Property.Value)) {
                $bodyForSetContact[$Property.Key] = $Property.Value
            } elseif ($Property.Key -notin $NeverCleared -and $BodyProperties -contains ($BodyNames[$Property.Key] ?? $Property.Key)) {
                $bodyForSetContact[$Property.Key] = $null
            }
        }

        # Update contact only if we have properties to set beyond Identity
        if ($bodyForSetContact.Count -gt 1) {
            $null = New-ExoRequest -tenantid $TenantID -cmdlet 'Set-Contact' -cmdParams $bodyForSetContact -UseSystemMailbox $true
        }

        # Prepare mail contact specific parameters
        $MailContactParams = @{
            Identity = $contactInfo.ContactID
        }

        # ExternalEmailAddress is the actual routing target for a mail contact. This runs after
        # Set-Contact so the routing update is the last write to land.
        if (![string]::IsNullOrWhiteSpace($contactInfo.email)) {
            $MailContactParams.ExternalEmailAddress = $contactInfo.email
        }

        # Handle boolean conversion safely
        if ($null -ne $contactInfo.hidefromGAL) {
            $MailContactParams.HiddenFromAddressListsEnabled = [bool]$contactInfo.hidefromGAL
        }

        # A blank MailTip clears it
        if (![string]::IsNullOrWhiteSpace($contactInfo.mailTip)) {
            $MailContactParams.MailTip = $contactInfo.mailTip
        } elseif ($BodyProperties -contains 'mailTip') {
            $MailContactParams.MailTip = $null
        }

        # Update mail contact only if we have properties to set beyond Identity
        if ($MailContactParams.Count -gt 1) {
            $null = New-ExoRequest -tenantid $TenantID -cmdlet 'Set-MailContact' -cmdParams $MailContactParams -UseSystemMailbox $true
        }

        $Results = "Successfully edited contact $($contactInfo.displayName)"
        Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantID -message $Results -Sev Info
        $StatusCode = [HttpStatusCode]::OK
    }
    catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Results = "Failed to edit contact. $($ErrorMessage.NormalizedError)"
        Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantID -message $Results -Sev Error -LogData $ErrorMessage
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
        StatusCode = $StatusCode
        Body       = @{Results = $Results }
    })
}
