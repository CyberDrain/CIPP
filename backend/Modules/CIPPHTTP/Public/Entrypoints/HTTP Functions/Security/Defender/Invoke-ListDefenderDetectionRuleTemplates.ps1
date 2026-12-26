function Invoke-ListDefenderDetectionRuleTemplates {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Security.Defender.Read
    .SYNOPSIS
        List Defender custom detection templates
    .DESCRIPTION
        Lists the saved Defender custom detection templates: name, alert title and description, severity, how often the rule runs, query, MITRE ATT&CK tactics and entity mappings.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    # Return only the template with this GUID.
    $ID = $Request.Query.ID
    $RunLabels = @{ PT0S = 'Near real time'; PT1H = 'Every hour'; PT3H = 'Every 3 hours'; PT12H = 'Every 12 hours'; P1D = 'Every 24 hours' }

    try {
        $Table = Get-CippTable -tablename 'templates'
        $Body = @(foreach ($Row in (Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'DefenderDetectionRuleTemplate'")) {
                if ($ID -and $Row.RowKey -ne $ID) { continue }
                $Template = [CIPP.CippJson]::ConvertFromJson($Row.JSON, $null)
                $Template.PSObject.Properties.Add([psnoteproperty]::new('GUID', $Row.RowKey))
                $Template.PSObject.Properties.Add([psnoteproperty]::new('runs', ($RunLabels["$($Template.frequency)"] ?? "$($Template.frequency)")))
                $Template.PSObject.Properties.Add([psnoteproperty]::new('tacticNames', (@($Template.tactics.tactic) -join ', ' -creplace '(?<=[a-z])(?=[A-Z])', ' ')))
                $Template
            })
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Message = "Failed to list the custom detection templates: $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Request.Headers -API 'ListDefenderDetectionRuleTemplates' -tenant 'Global' -message $Message -Sev Error -LogData $ErrorMessage
        $Body = @{ Results = $Message }
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
