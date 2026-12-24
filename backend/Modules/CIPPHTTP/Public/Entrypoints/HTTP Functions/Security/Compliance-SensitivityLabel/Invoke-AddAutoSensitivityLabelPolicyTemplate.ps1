Function Invoke-AddAutoSensitivityLabelPolicyTemplate {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Security.SensitivityLabel.ReadWrite
    .DESCRIPTION
        Saves an auto-labeling policy as a template. A capture reads the policy, its rules and the tenant's labels by the policy's GUID and keeps the label by name, the overwrite setting, All locations and every rule's condition; named sites, accounts and exceptions are left out. A template holds no mode: a deploy always starts the policy in simulation. Microsoft leaves a malformed rule out of the rule read, so a capture can miss such a rule. A hand-written template is saved from JSON.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    # The tenant to capture the auto-labeling policy from
    $TenantFilter = $Request.Body.tenantFilter
    # The GUID of the auto-labeling policy to capture
    $Guid = $Request.Body.Guid
    # A hand-written template as JSON, saved instead of a capture: Name, ApplySensitivityLabel, Rules, and optionally Comment, ExchangeLocation, SharePointLocation, OneDriveLocation, OverwriteLabel and ApplySensitivityLabelOverwriteWorkloads
    $PowerShellCommand = $Request.Body.PowerShellCommand
    $LogTenant = if ($PowerShellCommand) { 'Global' } else { $TenantFilter }

    if (-not (Test-CippTemplateWriteAccess -PartitionKey 'AutoSensitivityLabelPolicyTemplate' -RowKey '')) {
        Write-LogMessage -headers $Headers -API $APIName -tenant $LogTenant -message 'Refused to save an auto-labeling policy template: the role cannot create shared templates.' -Sev Warning
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = 'Your role cannot create shared templates.' } })
    }

    $Template = $null
    $PolicyGuid = [guid]::Empty
    $Refusal = if ($PowerShellCommand) {
        try {
            $Template = $PowerShellCommand | ConvertFrom-Json -NoEnumerate -ErrorAction Stop
            if ($Template -isnot [System.Management.Automation.PSCustomObject]) { 'The template must be one JSON object.' }
        } catch {
            'The template is not valid JSON.'
        }
    } elseif ([string]::IsNullOrWhiteSpace($TenantFilter) -or $TenantFilter -eq 'AllTenants') {
        'Pick one tenant to capture the auto-labeling policy from.'
    } elseif (-not [guid]::TryParse([string]$Guid, [ref]$PolicyGuid) -or $PolicyGuid -eq [guid]::Empty) {
        'A valid policy GUID is required.'
    }
    if ($Refusal) {
        Write-LogMessage -headers $Headers -API $APIName -tenant $LogTenant -message "Did not save an auto-labeling policy template: $Refusal" -Sev Warning
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = $Refusal } })
    }

    try {
        $Notes = [System.Collections.Generic.List[string]]::new()
        $LeftOutWorkloads = [System.Collections.Generic.HashSet[string]]::new()
        $Capture = -not $PowerShellCommand
        if ($Capture) {
            $Labels = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-Label' -Compliance -ErrorAction Stop
            $Identity = $PolicyGuid.ToString()
            try {
                $Policy = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-AutoSensitivityLabelPolicy' -cmdParams @{ Identity = $Identity } -Compliance -ErrorAction Stop
            } catch {
                if ("$($_.Exception.Message)" -match 'ManagementObjectNotFoundException') { $Policy = $null } else { throw }
            }
            if (-not $Policy) { throw [System.Management.Automation.ItemNotFoundException]::new("This auto-labeling policy no longer exists in $TenantFilter. Refresh the list and try again.") }
            $Rules = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-AutoSensitivityLabelRule' -cmdParams @{ Policy = $Identity } -Compliance -ErrorAction Stop

            $Name = [string]$Policy.Name
            if ($Policy.Mode -eq 'PendingDeletion') { throw [System.ArgumentException]::new("Auto-labeling policy '$Name' is being deleted, so it was not saved as a template.") }

            $LabelName = [string]$Policy.ApplySensitivityLabel
            if ([string]::IsNullOrWhiteSpace($LabelName)) { throw [System.ArgumentException]::new("Auto-labeling policy '$Name' applies no sensitivity label, so it was not saved as a template.") }
            $LabelsByGuid = @{}
            $ParentIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            $Match = $null
            foreach ($Label in $Labels) {
                if ($Label.Guid) { $LabelsByGuid["$($Label.Guid)"] = $Label }
                if ($Label.ParentId) { $null = $ParentIds.Add("$($Label.ParentId)") }
                if (-not $Match -and $Label.Name -eq $LabelName) { $Match = $Label }
            }
            $Parent = if ($Match.ParentId) { $LabelsByGuid["$($Match.ParentId)"] }
            $LabelRefusal = if (-not $Match) { "applies label '$($Policy.LabelDisplayName ?? $LabelName)', which is not a label in $TenantFilter" }
            elseif ($Match.Mode -eq 'PendingDeletion') { "applies label '$($Match.DisplayName)', which is being deleted" }
            elseif ($ParentIds.Contains("$($Match.Guid)")) { "applies '$($Match.DisplayName)', which is a label group, and a template holds a label by name under its parent" }
            elseif ($Match.ParentId -and -not $Parent) { "applies label '$($Match.DisplayName)', whose parent label is not in $TenantFilter" }
            if ($LabelRefusal) { throw [System.ArgumentException]::new("Auto-labeling policy '$Name' $LabelRefusal, so it was not saved as a template.") }
            $Reference = [ordered]@{ DisplayName = $Match.DisplayName }
            if ($Parent) { $Reference['ParentDisplayName'] = $Parent.DisplayName }

            $Template = [ordered]@{ Name = $Name }
            if (-not [string]::IsNullOrWhiteSpace($Policy.Comment)) { $Template['Comment'] = [string]$Policy.Comment }
            $Template['ApplySensitivityLabel'] = [pscustomobject]$Reference

            $OverwriteWorkloads = [string]$Policy.ApplySensitivityLabelOverwriteWorkloads
            if (-not [string]::IsNullOrWhiteSpace($OverwriteWorkloads) -and $OverwriteWorkloads -ne 'None') {
                $Template['OverwriteLabel'] = [bool]$Policy.OverwriteLabel
                $Template['ApplySensitivityLabelOverwriteWorkloads'] = $OverwriteWorkloads
            } elseif ($Policy.OverwriteLabel -eq $true) {
                $Template['OverwriteLabel'] = $true
            }

            $Audience = [System.Collections.Generic.List[string]]::new()
            $Restricted = $false
            foreach ($Prefix in 'Exchange', 'SharePoint', 'OneDrive') {
                $Words = [System.Collections.Generic.List[string]]::new()
                $HoldsAll = $false
                $Named = 0
                foreach ($Entry in $Policy."${Prefix}Location") { if ("$Entry" -eq 'All') { $HoldsAll = $true } elseif ("$Entry") { $Named++ } }
                if ($Named -gt 0) { $Words.Add($(if ($Prefix -eq 'SharePoint') { "$Named sites" } elseif ($Prefix -eq 'OneDrive') { "$Named accounts" } else { "$Named locations" })) }
                foreach ($Property in $Policy.PSObject.Properties) {
                    if ($Property.Name -notmatch "^${Prefix}(LocationException|AdaptiveScopes|AdaptiveScopesException|Sender|SenderException|SenderMemberOf|SenderMemberOfException)$|^(ExceptIf)?${Prefix}SharedBy(MemberOf)?$") { continue }
                    $Count = 0
                    foreach ($Entry in $Property.Value) { if ("$Entry") { $Count++ } }
                    if ($Count -eq 0) { continue }
                    $Kind = switch -Regex ($Property.Name) {
                        'LocationException$' { "$Count excluded" }
                        'AdaptiveScopes' { 'adaptive scopes' }
                        'SharedBy' { 'shared-by filters' }
                        default { 'sender filters' }
                    }
                    $Restricted = $true
                    if (-not $Words.Contains($Kind)) { $Words.Add($Kind) }
                }
                if ($HoldsAll -and $Words.Count -eq 0) {
                    $Template["${Prefix}Location"] = @('All')
                } elseif ($HoldsAll -or $Words.Count -gt 0) {
                    $null = $LeftOutWorkloads.Add($Prefix)
                    if ($HoldsAll) { $Words.Insert(0, 'all') }
                    $Audience.Add("$Prefix ($($Words -join ', '))")
                }
            }
            $Constrained = $false
            foreach ($Entry in $Policy.PolicyRBACScopes) { if ("$Entry") { $Constrained = $true } }
            if (-not [string]::IsNullOrWhiteSpace($Policy.PolicyConstraints)) {
                $Constraints = try { $Policy.PolicyConstraints | ConvertFrom-Json -ErrorAction Stop } catch { $null }
                $Constrained = $Constrained -or $null -eq $Constraints
                foreach ($Constraint in $Constraints.PSObject.Properties) { foreach ($Entry in $Constraint.Value) { if ("$Entry") { $Constrained = $true } } }
            }
            if ($Constrained) {
                $Restricted = $true
                $Audience.Add('administrative units')
                foreach ($Prefix in 'Exchange', 'SharePoint', 'OneDrive') {
                    if (-not $Template.Contains("${Prefix}Location")) { continue }
                    $Template.Remove("${Prefix}Location")
                    $null = $LeftOutWorkloads.Add($Prefix)
                }
            }
            if ($Audience.Count -gt 0) {
                $Hint = if (-not $Restricted) { ' To let it create the policy for all of a location, add it to the template, for example "SharePointLocation": ["All"].' }
                $Notes.Add("Left out the policy's locations ($($Audience -join '; ')). This template can only update an existing policy named '$Name' and cannot create one.$Hint")
            }

            $Template['Rules'] = @(foreach ($Rule in ($Rules | Sort-Object -Property @{ Expression = { [int]$_.Priority } }, Name)) {
                    $Entry = [ordered]@{ Name = [string]$Rule.Name; Workload = [string]$Rule.LogicalWorkload }
                    $Entry['Disabled'] = $Rule.Disabled -eq $true
                    $Entry['AdvancedRule'] = if ([string]::IsNullOrWhiteSpace($Rule.AdvancedRule)) { $null } else { $Rule.AdvancedRule | ConvertFrom-Json -ErrorAction Stop }
                    [pscustomobject]$Entry
                })
            $Template = [pscustomobject]$Template

            $ModeWords = switch ($Policy.Mode) { 'Enable' { 'on' } 'Disable' { 'off' } default { 'in simulation' } }
            $Notes.Add("The source policy was $ModeWords. A template holds no mode: a deploy always creates the policy in simulation.")
        } else {
            $Name = [string]$Template.Name
        }

        $Locations = @{ Exchange = $Template.ExchangeLocation; SharePoint = $Template.SharePointLocation; OneDrive = $Template.OneDriveLocation }
        $WorkloadLocation = @{ Exchange = 'Exchange'; SharePoint = 'SharePoint'; OneDriveForBusiness = 'OneDrive' }
        $Refusal = $null
        if ([string]::IsNullOrWhiteSpace($Name)) {
            $Refusal = 'The template needs the Name of the auto-labeling policy.'
        } elseif ([string]::IsNullOrWhiteSpace([string]$Template.ApplySensitivityLabel.DisplayName)) {
            $Refusal = 'The template needs the label to apply, as "ApplySensitivityLabel": { "DisplayName": "..." }, with "ParentDisplayName" for a sublabel.'
        } elseif ($null -ne $Template.PSObject.Properties['Mode']) {
            $Refusal = 'A template holds no mode: a deploy always creates the policy in simulation, and turning a policy on is done per tenant. Remove Mode from the template.'
        }
        foreach ($Prefix in 'Exchange', 'SharePoint', 'OneDrive') {
            if ($Refusal -or $null -eq $Template.PSObject.Properties["${Prefix}Location"]) { continue }
            $Value = $Locations[$Prefix]
            if ($Value -isnot [array] -or $Value.Count -ne 1 -or "$($Value[0])" -ne 'All') {
                $Refusal = "${Prefix}Location can only be [`"All`"]. A template holds All locations or none: named sites, accounts and exceptions differ in every tenant."
            }
        }

        $Workloads = $null
        $ExchangeRule = $false
        foreach ($Rule in $Template.Rules) { if ("$($Rule.Workload)" -eq 'Exchange') { $ExchangeRule = $true; break } }
        if (-not $Refusal) {
            $Held = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($Entry in @($Template.ApplySensitivityLabelOverwriteWorkloads)) {
                foreach ($Part in "$Entry" -split '[,;\s]+') { if ($Part -and $Part -ne 'None') { $null = $Held.Add($Part) } }
            }
            $Overwrite = $false
            if ($Held.Count -eq 3 -and $Held.Contains('Exchange') -and $Held.Contains('SharePoint') -and $Held.Contains('OneDriveForBusiness')) {
                $Workloads = 'Exchange, SharePoint, OneDriveForBusiness'
            } elseif ($Held.Count -eq 1 -and $Held.Contains('Exchange')) {
                $Workloads = 'Exchange'
            } elseif ($Held.Count -gt 0) {
                $Workloads = 'other'
            }
            if ($null -ne $Template.OverwriteLabel -and -not [bool]::TryParse("$($Template.OverwriteLabel)", [ref]$Overwrite)) {
                $Refusal = 'OverwriteLabel must be true or false.'
            } elseif (-not (($Workloads -eq 'Exchange, SharePoint, OneDriveForBusiness' -and -not $Overwrite) -or ($Workloads -eq 'Exchange' -and $Overwrite) -or (-not $Workloads -and -not $Overwrite))) {
                $Refusal = 'Microsoft takes only two overwrite settings, the two the Purview portal makes. "All locations" is OverwriteLabel false with ApplySensitivityLabelOverwriteWorkloads "Exchange, SharePoint, OneDriveForBusiness", and "Emails only" is OverwriteLabel true with ApplySensitivityLabelOverwriteWorkloads "Exchange". Leave both out to keep Microsoft''s default.'
            } elseif ($Overwrite -and $null -eq $Template.ExchangeLocation -and -not $LeftOutWorkloads.Contains('Exchange') -and -not $ExchangeRule) {
                $Refusal = 'OverwriteLabel true replaces labels on email only, so it needs an ExchangeLocation in the template, or a rule for Exchange. Add "ExchangeLocation": ["All"], or use the "All locations" setting.'
            }
        }

        $ClassifierNames = [System.Collections.Generic.List[string]]::new()
        $NoLocation = [System.Collections.Generic.SortedSet[string]]::new()
        $OtherConditions = [System.Collections.Generic.SortedSet[string]]::new()
        $RuleNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $Pending = [System.Collections.Generic.Stack[object]]::new()
        foreach ($Rule in $Template.Rules) {
            if ($Refusal) { break }
            $RuleName = [string]$Rule.Name
            if ([string]::IsNullOrWhiteSpace($RuleName)) {
                $Refusal = 'Every rule needs a Name.'
            } elseif (-not $RuleNames.Add($RuleName)) {
                $Refusal = "Two rules are named '$RuleName'. Microsoft keeps rule names unique across the whole tenant, so each rule needs its own name."
            } elseif (-not $WorkloadLocation.ContainsKey([string]$Rule.Workload)) {
                $Refusal = "Rule '$RuleName' has the Workload '$($Rule.Workload)'. It must be Exchange, SharePoint or OneDriveForBusiness."
            } elseif ($Rule.AdvancedRule -isnot [System.Management.Automation.PSCustomObject] -or $null -eq $Rule.AdvancedRule.Condition) {
                $Refusal = "Rule '$RuleName' needs an AdvancedRule that is a JSON object with a Condition, not text."
            } elseif ($null -eq $Locations[$WorkloadLocation[[string]$Rule.Workload]] -and -not $LeftOutWorkloads.Contains($WorkloadLocation[[string]$Rule.Workload])) {
                $null = $NoLocation.Add($WorkloadLocation[[string]$Rule.Workload])
            }
            if ($Refusal) { break }
            $Pending.Push($Rule.AdvancedRule.Condition)
            while ($Pending.Count -gt 0 -and -not $Refusal) {
                $Node = $Pending.Pop()
                foreach ($Sub in $Node.SubConditions) { $Pending.Push($Sub) }
                if ("$($Node.ConditionName)" -notlike '*ContentContainsSensitiveInformation') {
                    if ($Node.ConditionName) { $null = $OtherConditions.Add([string]$Node.ConditionName) }
                    continue
                }
                $Types = foreach ($Value in $Node.Value) {
                    if ($Value.Groups) { foreach ($Group in $Value.Groups) { $Group.Sensitivetypes } } else { $Value }
                }
                foreach ($Type in $Types) {
                    $IsClassifier = "$($Type.Classifiertype)" -notin @('', 'Content')
                    if ([string]::IsNullOrWhiteSpace([string]$Type.Name)) {
                        $Refusal = "Rule '$RuleName' has an information type without a Name. Microsoft finds each information type by its name."
                    } elseif ($IsClassifier -and [string]::IsNullOrWhiteSpace([string]$Type.Id)) {
                        $Refusal = "Rule '$RuleName' names the trainable classifier '$($Type.Name)' without its Id. Microsoft does not check a classifier's name, so the Id is required."
                    } elseif ($IsClassifier) {
                        if (-not $ClassifierNames.Contains([string]$Type.Name)) { $ClassifierNames.Add([string]$Type.Name) }
                    } elseif ($Capture) {
                        $null = $Type.PSObject.Properties.Remove('Id')
                        $null = $Type.PSObject.Properties.Remove('RulePackId')
                        if ($Type.Confidencelevel) {
                            $null = $Type.PSObject.Properties.Remove('Minconfidence')
                            $null = $Type.PSObject.Properties.Remove('Maxconfidence')
                        }
                    }
                    if ($Refusal) { break }
                }
            }
        }
        if ($Refusal) { throw [System.ArgumentException]::new($Refusal) }

        if ($Workloads) {
            $Template.ApplySensitivityLabelOverwriteWorkloads = $Workloads
            if ($null -ne $Template.PSObject.Properties['OverwriteLabel']) { $Template.OverwriteLabel = $Overwrite } else { $Template.PSObject.Properties.Add([psnoteproperty]::new('OverwriteLabel', $Overwrite)) }
        } else {
            $null = $Template.PSObject.Properties.Remove('ApplySensitivityLabelOverwriteWorkloads')
            $null = $Template.PSObject.Properties.Remove('OverwriteLabel')
        }
        if ($NoLocation.Count -gt 0) {
            $Notes.Add("This template holds no location for $($NoLocation -join ', '), so it can only update an existing policy named '$Name' and cannot create one.")
        }
        if ($OtherConditions.Count -gt 0) {
            $Notes.Add("The rules also use these conditions: $($OtherConditions -join ', '). Their values can name one tenant's senders, groups, domains or people, so check they make sense in other tenants before deploying the template.")
        }
        if ($ClassifierNames.Count -gt 0) {
            $Notes.Add($(if ($ClassifierNames.Count -eq 1) { "This template uses the trainable classifier $($ClassifierNames[0]); a tenant needs it to deploy the template." } else { "This template uses the trainable classifiers $($ClassifierNames -join ', '); a tenant needs them to deploy the template." }))
        }

        $Kept = foreach ($Prefix in 'Exchange', 'SharePoint', 'OneDrive') { if ($null -ne $Template.PSObject.Properties["${Prefix}Location"]) { $Prefix } }
        $RuleCount = @(foreach ($Rule in $Template.Rules) { if ($Rule) { $Rule } }).Count
        $Label = if ($Template.ApplySensitivityLabel.ParentDisplayName) { "$($Template.ApplySensitivityLabel.ParentDisplayName) / $($Template.ApplySensitivityLabel.DisplayName)" } else { $Template.ApplySensitivityLabel.DisplayName }
        $Summary = "Saved auto-labeling policy '$Name' as a template. Label: $Label. Rules: $RuleCount. Locations: $(if ($Kept) { $Kept -join ', ' } else { 'none kept' })."

        $null = Compare-CIPPAutoSensitivityLabelPolicy -Template $Template -Labels @() -Policies @() -Rules @()

        $Table = Get-CippTable -tablename 'templates'
        foreach ($Row in Get-CIPPAzDataTableEntity @Table -ErrorAction Stop -Filter "PartitionKey eq 'AutoSensitivityLabelPolicyTemplate'" -Property PartitionKey, RowKey, JSON) {
            if ($Row.JSON -and ($Row.JSON | ConvertFrom-Json).Name -eq $Name) {
                $Notes.Add("Another saved template already describes auto-labeling policy '$Name'. Keep one template per policy: two templates for one policy overwrite each other's settings.")
                break
            }
        }

        $TemplateGuid = (New-Guid).Guid
        $Table.Force = $true
        Add-CIPPAzDataTableEntity @Table -Entity @{
            JSON         = [string]($Template | ConvertTo-Json -Depth 100)
            RowKey       = $TemplateGuid
            PartitionKey = 'AutoSensitivityLabelPolicyTemplate'
        }
        $Notes.Insert(0, $Summary)
        $Result = $Notes -join ' '
        Write-LogMessage -headers $Headers -API $APIName -tenant $LogTenant -message "$Result Template GUID: $TemplateGuid" -Sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        $Result = if ($StatusCode -lt 500) { $_.Exception.Message } else { "Failed to save the auto-labeling policy template: $($ErrorMessage.NormalizedError)" }
        Write-LogMessage -headers $Headers -API $APIName -tenant $LogTenant -message $Result -Sev $(if ($StatusCode -lt 500) { 'Warning' } else { 'Error' }) -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
