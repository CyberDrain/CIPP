function Push-ExecAddAutoSensitivityLabelPolicy {
    <#
    .FUNCTIONALITY
        Entrypoint
    #>
    [CmdletBinding()]
    param($Item)

    $APIName = 'AddAutoSensitivityLabelPolicy'
    $Headers = $Item.AuditHeaders
    $QueueId = [string]$Item.QueueId
    $Template = [CIPP.CippJson]::ConvertFromJson([string]$Item.TemplateJson)
    $PolicyName = [string]$Template.Name

    try {
        $Tenant = foreach ($Candidate in @(Get-Tenants -TenantFilter $Item.TenantId -ErrorAction Stop)) {
            if ($Candidate.customerId -eq $Item.TenantId) { $Candidate; break }
        }
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Message = "Did not deploy auto-labeling policy '$PolicyName': CIPP could not look up tenant $($Item.Tenant). $($ErrorMessage.NormalizedError) (queue $QueueId)"
        Write-LogMessage -headers $Headers -API $APIName -tenant $Item.Tenant -tenantId $Item.TenantId -message $Message -sev Error -LogData @{ QueueId = $QueueId; Results = @() }
        throw $Message
    }
    if (-not $Tenant) {
        $Message = "Did not deploy auto-labeling policy '$PolicyName' to tenant $($Item.Tenant): CIPP no longer manages it, or it is excluded (queue $QueueId)"
        Write-LogMessage -headers $Headers -API $APIName -tenantId $Item.TenantId -message $Message -sev Error -LogData @{ QueueId = $QueueId; Results = @() }
        throw $Message
    }
    $TenantFilter = $Tenant.defaultDomainName

    $Text = $null
    $Outcome = $null
    $State = 'success'
    $Severity = 'Info'
    try {
        if (-not (Get-CIPPTenantCapabilities -TenantFilter $TenantFilter -ErrorAction Stop).MIP_S_CLP2) {
            $Text = "$($TenantFilter): Auto-labeling is not available for this tenant, so nothing was written. It needs Microsoft 365 E5, Microsoft 365 E5 Compliance, Microsoft 365 E5 Information Protection and Governance, Office 365 E5 or the Microsoft Purview Suite."
            $State = 'error'
            $Severity = 'Warning'
        } else {
            $LabelName = [pscustomobject]@{ DisplayName = Get-CIPPTextReplacement -TenantFilter $TenantFilter -Text ([string]$Template.ApplySensitivityLabel.DisplayName) }
            if ($Template.ApplySensitivityLabel.ParentDisplayName) {
                $LabelName | Add-Member -NotePropertyName 'ParentDisplayName' -NotePropertyValue (Get-CIPPTextReplacement -TenantFilter $TenantFilter -Text ([string]$Template.ApplySensitivityLabel.ParentDisplayName))
            }
            if ([string]::IsNullOrWhiteSpace($LabelName.DisplayName) -or ($Template.ApplySensitivityLabel.ParentDisplayName -and [string]::IsNullOrWhiteSpace($LabelName.ParentDisplayName))) {
                throw [System.ArgumentException]::new("The label name in the template holds a variable that has no value for this tenant. Set the variable under custom variables for $TenantFilter.")
            }
            $TenantTemplate = $Template.PSObject.Copy()
            $TenantTemplate.ApplySensitivityLabel = $LabelName
            $Labels = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-Label' -Compliance -ErrorAction Stop
            $Policies = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-AutoSensitivityLabelPolicy' -Compliance -ErrorAction Stop
            $Rules = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-AutoSensitivityLabelRule' -Compliance -ErrorAction Stop
            $Comparison = Compare-CIPPAutoSensitivityLabelPolicy -Template $TenantTemplate -Labels $Labels -Policies $Policies -Rules $Rules
            $Text = "$($TenantFilter): $($Comparison.Message)$(foreach ($Warning in $Comparison.Warnings) { " Warning: $Warning" })"
            if ($Comparison.Writes.Count -gt 0) {
                $Outcome = Set-CIPPAutoSensitivityLabelPolicy -TenantFilter $TenantFilter -Comparison $Comparison -APIName $APIName -Headers $Headers
                $Problem = $Outcome.Failure
                $RuleWrites = foreach ($Write in $Comparison.Writes) { if ($Write.RuleName) { $Write } }
                if (-not $Problem -and $RuleWrites) {
                    try {
                        $Written = @(New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-AutoSensitivityLabelRule' -cmdParams @{ Policy = $Comparison.Name } -Compliance -ErrorAction Stop)
                        $Found = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                        foreach ($Row in $Written) { $null = $Found.Add([string]$Row.Name) }
                        $Unread = foreach ($Write in $RuleWrites) { if (-not $Found.Contains($Write.RuleName)) { "'$($Write.RuleName)'" } }
                        if ($Unread) { $Problem = "$($TenantFilter): $($Comparison.Message) But Microsoft accepted the rule $(@($Unread) -join ', ') in auto-labeling policy '$($Comparison.Name)' and cannot read it back. This happens when a trainable classifier in the rule does not exist in this tenant: check that the classifier exists there. Microsoft cannot remove such a rule on its own; it removes it only together with its policy, and deleting the policy deletes its other rules too. Do that only when this deploy created the policy or its other rules can be recreated, then deploy again." }
                    } catch {
                        $ErrorMessage = Get-CippException -Exception $_
                        $Problem = "$($TenantFilter): $($Comparison.Message) The policy's rules could not be read back to check them: $($ErrorMessage.NormalizedError)"
                    }
                }
                if ($Problem) {
                    $Text = $Problem
                    $State = 'error'
                    $Severity = 'Error'
                }
            } elseif ($Comparison.State -ne 'InSync') {
                $State = 'error'
                $Severity = 'Warning'
            }
        }
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Refused = (Get-CippErrorStatusCode -ErrorRecord $_) -lt 500
        $Text = if ($Refused) { "$($TenantFilter): $($_.Exception.Message)" } else { "Could not deploy auto-labeling policy '$PolicyName' to $($TenantFilter): $($ErrorMessage.NormalizedError)" }
        $State = 'error'
        $Severity = if ($Refused) { 'Warning' } else { 'Error' }
    }

    if (-not $Outcome.Failure) {
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -tenantId $Tenant.customerId -message "$Text (queue $QueueId)" -sev $Severity -LogData @{ QueueId = $QueueId; Results = @([pscustomobject]@{ resultText = $Text; state = $State }) }
    }
    if ($State -eq 'error') { throw $Text }
}
