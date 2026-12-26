function Invoke-ListDefenderIndicatorTemplates {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Security.Defender.Read
    .SYNOPSIS
        List Defender indicator templates
    .DESCRIPTION
        Lists the saved Defender indicator templates: name, indicator type, action, values, title, note and severity.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    # Return only the template with this GUID.
    $ID = $Request.Query.ID
    $TypeLabels = @{
        FileSha1              = 'SHA-1 file hash'
        FileSha256            = 'SHA-256 file hash'
        FileMd5               = 'MD5 file hash'
        CertificateThumbprint = 'Certificate'
        IpAddress             = 'IP address'
        Url                   = 'URL'
        DomainName            = 'Domain'
    }
    $ActionLabels = @{
        Allowed           = 'Allow'
        Audit             = 'Audit'
        Warn              = 'Warn'
        Block             = 'Block'
        BlockAndRemediate = 'Block and remediate'
    }

    try {
        $Table = Get-CippTable -tablename 'templates'
        $Body = @(foreach ($Row in (Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'DefenderIndicatorTemplate'")) {
                if ($ID -and $Row.RowKey -ne $ID) { continue }
                $Template = [CIPP.CippJson]::ConvertFromJson($Row.JSON, $null)
                $Template.PSObject.Properties.Add([psnoteproperty]::new('GUID', $Row.RowKey))
                $Template.PSObject.Properties.Add([psnoteproperty]::new('valueCount', @($Template.values).Count))
                $Template.PSObject.Properties.Add([psnoteproperty]::new('pickerLabel', "$($Template.templateName) ($($TypeLabels[$Template.indicatorType]), $($ActionLabels[$Template.action]))"))
                $Template
            })
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Message = "Failed to list the Defender indicator templates: $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Request.Headers -API 'ListDefenderIndicatorTemplates' -tenant 'Global' -message $Message -Sev Error -LogData $ErrorMessage
        $Body = @{ Results = $Message }
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
