function Invoke-ListIocCollection {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Identity.User.Read
    .SYNOPSIS
        Lists the published incidents an IOC lookup can start from.
    .DESCRIPTION
        Reads the CyberDrain MSP IOC collection on GitHub: one entry per vendor incident, with its name, date, when the reported activity started and ended, a summary, its sources and its indicators.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    try {
        $Collection = Invoke-CIPPRestMethod -Uri 'https://raw.githubusercontent.com/CyberDrain/MSP-IOC-Collection/main/collection.json'
        if ($Collection -is [string]) { $Collection = $Collection | ConvertFrom-Json }
        $Body = @(foreach ($Entry in $Collection) {
                [pscustomobject]@{
                    id         = [string]$Entry.id
                    name       = [string]$Entry.name
                    vendor     = [string]$Entry.vendor
                    date       = [string]$Entry.date
                    start      = [string]$Entry.start
                    end        = [string]$Entry.end
                    summary    = [string]$Entry.summary
                    sources    = @($Entry.sources)
                    indicators = @($Entry.indicators)
                }
            })
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Body = @{ Results = "The IOC collection could not be read from GitHub: $($ErrorMessage.NormalizedError)" }
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
