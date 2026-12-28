function Invoke-ListExtensionsConfig {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        CIPP.Extension.Read
    .DESCRIPTION
        Lists the current CIPP extension configuration, including settings for HaloPSA, NinjaOne, Hudu, and other integrations.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $Table = Get-CIPPTable -TableName Extensionsconfig
    $StatusCode = [HttpStatusCode]::OK
    try {
        # An empty answer means nothing was ever saved, and the settings page saves over it. A failed read must not look like that.
        $Config = (Get-CIPPAzDataTableEntity @Table -ErrorAction Stop).config
        if ($Config) {
            if (-not (Test-Json -Json $Config -ErrorAction SilentlyContinue)) { throw 'The stored settings are not valid JSON.' }
            $Body = $Config | ConvertFrom-Json -Depth 10 -ErrorAction Stop
            if ($Body.HaloPSA.TicketType -and !$Body.HaloPSA.TicketType.value) {
                # translate ticket type to autocomplete format
                Write-Information "Ticket Type: $($Body.HaloPSA.TicketType)"
                # Only looks up a label, so a failure must not hide the settings.
                $Types = try { Get-HaloTicketType } catch { Write-Information "Could not look up the HaloPSA ticket type: $($_.Exception.Message)" }
                $Type = $Types | Where-Object { $_.id -eq $Body.HaloPSA.TicketType }
                #Write-Information ($Type | ConvertTo-Json)
                if ($Type) {
                    $Body.HaloPSA.TicketType = @{
                        label = $Type.name
                        value = $Type.id
                    }
                }
            }
            $SecretFields = @{ PWPush = 'DefaultPassphrase'; Sherweb = 'SubscriptionKey'; Gradient = 'VendorKey' }
            foreach ($Extension in $SecretFields.Keys) {
                $Field = $SecretFields[$Extension]
                if ($Body.$Extension.$Field) { $Body.$Extension.$Field = 'SentToKeyVault' }
            }
            # Screens read this to decide which CSP provider is active, so a flagged-off External CSP reads as disabled.
            if ($Body.ExternalCSP.Enabled -eq $true -and (Get-CIPPFeatureFlag -Id 'ExternalCSP').Enabled -ne $true) {
                $Body.ExternalCSP.Enabled = $false
            }
        } else {
            $Body = @{}
        }
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-Information ($ErrorMessage | ConvertTo-Json)
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        $Body = @{ Results = "Could not read the integration settings: $($ErrorMessage.NormalizedError)" }
    }
    return [HttpResponseContext]@{
        StatusCode = $StatusCode
        Body       = $Body
    }

}
