function Invoke-RemoveAudienceTemplate {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Identity.Group.ReadWrite
    .DESCRIPTION
        Deletes an audience template. An audience that other audiences use is not deleted; remove it from them first.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $Headers = $Request.Headers
    $APIName = $Request.Params.CIPPEndpoint

    if (-not (Test-CippTemplateWriteAccess)) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = 'Roles limited to specific tenants cannot change or remove shared templates.' } })
    }
    # The GUID of the audience template to delete
    $Id = "$($Request.Query.ID ?? $Request.Body.ID)"
    if (-not [guid]::TryParse($Id, [ref][guid]::Empty)) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = "'$Id' is not an audience id." } })
    }
    $Id = ([guid]$Id).ToString()

    try {
        $Templates = Get-CIPPAudienceTemplate
        if (-not $Templates.ContainsKey($Id)) { throw [System.Management.Automation.ItemNotFoundException]::new("Audience $Id does not exist.") }
        $UsedBy = foreach ($Key in $Templates.PSBase.Keys) {
            $Json = [CIPP.CippJson]::ToJson($Templates[$Key].rules, 30) ?? (ConvertTo-Json -InputObject $Templates[$Key].rules -Depth 30 -Compress)
            if ($Key -ne $Id -and "$Json".Contains($Id, [StringComparison]::OrdinalIgnoreCase)) { "$($Templates[$Key].name)" }
        }
        if ($UsedBy) { throw [System.ArgumentException]::new("$($Templates[$Id].name) is used by $(@($UsedBy) -join ', '). Remove it from those audiences first.") }
        $Table = Get-CippTable -tablename 'templates'
        Remove-CIPPAzDataTableEntity @Table -Force -Entity @{ PartitionKey = 'AudienceTemplate'; RowKey = $Id }
        # Its groups stay in each tenant, no longer marked as audience-managed.
        $TargetsTable = Get-CippTable -tablename 'AudienceTargets'
        $Targets = @(Get-CIPPAzDataTableEntity @TargetsTable -Filter "RowKey eq '$Id'" -Property 'PartitionKey', 'RowKey')
        if ($Targets.Count -gt 0) { Remove-CIPPAzDataTableEntity @TargetsTable -Force -Entity $Targets }
        $Result = "Deleted audience $($Templates[$Id].name)."
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "$Result ($Id)" -Sev 'Info'
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        $Result = "Could not delete audience ${Id}: $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Result -Sev ([int]$StatusCode -ge 500 ? 'Error' : 'Warning') -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
