Function Invoke-ListAutoSensitivityLabelPolicyTemplates {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Security.SensitivityLabel.Read
    .DESCRIPTION
        Lists saved auto-labeling policy templates: the policy name, the label it applies, its rules, the locations it holds, whether it replaces existing labels, and the template as JSON.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    # Return only the template with this GUID
    $ID = $Request.Query.ID

    try {
        $Table = Get-CippTable -tablename 'templates'
        $Rows = Get-CIPPAzDataTableEntity @Table -ErrorAction Stop -Filter "PartitionKey eq 'AutoSensitivityLabelPolicyTemplate'" -Property PartitionKey, RowKey, JSON
        $Templates = foreach ($Row in $Rows) {
            if ($ID -and $Row.RowKey -ne $ID) { continue }
            $Template = $Row.JSON | ConvertFrom-Json
            $Held = [System.Collections.Generic.List[string]]::new()
            foreach ($Prefix in 'Exchange', 'SharePoint', 'OneDrive') { if ($null -ne $Template.PSObject.Properties["${Prefix}Location"]) { $Held.Add($Prefix) } }
            $Locations = if ($Held.Count -eq 0) { 'None kept: this template can only update an existing policy' } elseif ($Held.Count -eq 1) { "All of $($Held[0])" } else { "All of $($Held[0..($Held.Count - 2)] -join ', ') and $($Held[-1])" }
            $WorkloadCount = 0
            foreach ($Part in "$($Template.ApplySensitivityLabelOverwriteWorkloads)" -split '[,\s]+') { if ($Part -and $Part -ne 'None') { $WorkloadCount++ } }
            $Replaces = if ($WorkloadCount -eq 3) {
                'Replaces lower-priority labels everywhere, including ones people chose'
            } elseif ($Template.OverwriteLabel -eq $true -and $WorkloadCount -eq 1) {
                'Replaces lower-priority labels on email, including ones people chose'
            } else {
                'Replaces only lower-priority labels applied automatically'
            }
            [pscustomobject]@{
                Name                   = $Template.Name
                Comment                = $Template.Comment
                Label                  = if ($Template.ApplySensitivityLabel.ParentDisplayName) { "$($Template.ApplySensitivityLabel.ParentDisplayName) / $($Template.ApplySensitivityLabel.DisplayName)" } else { $Template.ApplySensitivityLabel.DisplayName }
                RuleCount              = @(foreach ($Rule in $Template.Rules) { if ($Rule) { $Rule } }).Count
                Locations              = $Locations
                ReplacesExistingLabels = $Replaces
                Rules                  = @(foreach ($Rule in $Template.Rules) { [pscustomobject]@{ Name = $Rule.Name; Workload = $Rule.Workload; Enabled = $Rule.Disabled -ne $true } })
                GUID                   = $Row.RowKey
                JSON                   = $Row.JSON
            }
        }
        $Body = @($Templates | Sort-Object -Property Name)
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Body = @{ Results = "Could not read the auto-labeling policy templates: $($ErrorMessage.NormalizedError)" }
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
