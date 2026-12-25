function Invoke-AddDefenderIndicatorTemplate {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Security.Defender.ReadWrite
    .SYNOPSIS
        Save a Defender indicator template
    .DESCRIPTION
        Saves a list of up to 500 Microsoft Defender for Endpoint indicator values of one type with one action. The Defender Indicator Template baseline keeps that list on the tenants it is assigned to. Saving the template writes nothing to any tenant.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    # Name of the template.
    $TemplateName = $Request.Body.templateName
    # FileSha1, FileSha256, FileMd5, CertificateThumbprint, IpAddress, Url or DomainName. It cannot be changed later.
    $IndicatorType = $Request.Body.IndicatorType
    # The values, one per entry: 1 to 500 values and up to 100,000 characters in total.
    $Values = $Request.Body.Values
    # Allowed, Audit, Warn, Block or BlockAndRemediate. Certificates take Allowed or BlockAndRemediate; IP addresses, URLs and domains take Allowed, Audit, Warn or Block.
    $Action = $Request.Body.Action
    # Shown as the indicator's title in Defender.
    $Title = $Request.Body.Title
    # Optional note, added to the description in Defender after CIPP's template mark.
    $Description = $Request.Body.Description
    # Optional alert severity: Informational, Low, Medium or High.
    $Severity = $Request.Body.Severity
    # Must be true when Action is Allowed: Defender will trust these values on every tenant the baseline reaches.
    $AcknowledgeAllow = $Request.Body.acknowledgeAllow

    try {
        if ($TemplateName -isnot [string] -or [string]::IsNullOrWhiteSpace($TemplateName)) {
            throw [System.ArgumentException]::new('templateName is required.')
        }
        $Checked = Resolve-CIPPDefenderIndicatorInput -IndicatorType $IndicatorType -Action $Action -Values $Values -Title $Title -Description $Description -Severity $Severity -AcknowledgeAllow $AcknowledgeAllow
        if ($Checked.Error) { throw [System.ArgumentException]::new($Checked.Error) }

        $GUID = (New-Guid).GUID
        $Template = [ordered]@{
            templateName  = $TemplateName.Trim()
            indicatorType = $IndicatorType
            action        = $Action
            values        = @($Checked.Values)
            title         = $Title.Trim()
            description   = "$Description".Trim()
            severity      = $Severity
        }
        $Table = Get-CippTable -tablename 'templates'
        Add-CIPPAzDataTableEntity @Table -Entity @{
            JSON         = [CIPP.CippJson]::ToJson($Template, 5) ?? (ConvertTo-Json -InputObject $Template -Depth 5 -Compress)
            RowKey       = "$GUID"
            PartitionKey = 'DefenderIndicatorTemplate'
        }
        $Result = "Created Defender indicator template '$($Template.templateName)' with $($Checked.Values.Count) $Action $IndicatorType values."
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "$Result GUID $GUID" -Sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to create the Defender indicator template: $($_.Exception.Message)"
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Result -Sev $(if ([int]$StatusCode -lt 500) { 'Warning' } else { 'Error' }) -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
