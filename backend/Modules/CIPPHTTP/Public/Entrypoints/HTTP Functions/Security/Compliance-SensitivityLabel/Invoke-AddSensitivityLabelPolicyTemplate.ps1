Function Invoke-AddSensitivityLabelPolicyTemplate {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Security.SensitivityLabel.ReadWrite
    .DESCRIPTION
        Saves a sensitivity label policy as a template. A capture reads the policy from the tenant by its GUID and keeps its labels and default labels by name, a fixed list of settings, and the scope only when the policy publishes to all users without restrictions. A hand-written template is saved from JSON.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    # The tenant to capture the label policy from
    $TenantFilter = $Request.Body.tenantFilter
    # The GUID of the label policy to capture
    $Guid = $Request.Body.Guid
    # A hand-written template as JSON, saved instead of a capture: Name, Labels, and optionally Comment, ExchangeLocation and AdvancedSettings
    $PowerShellCommand = $Request.Body.PowerShellCommand
    $LogTenant = if ($PowerShellCommand) { 'Global' } else { $TenantFilter }

    if (-not (Test-CippTemplateWriteAccess -PartitionKey 'SensitivityLabelPolicyTemplate' -RowKey '')) {
        Write-LogMessage -headers $Headers -API $APIName -tenant $LogTenant -message 'Refused to save a label policy template: the role cannot create shared templates.' -Sev Warning
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = 'Your role cannot create shared templates.' } })
    }

    $Template = $null
    $PolicyGuid = [guid]::Empty
    $Refusal = if ($PowerShellCommand) {
        try {
            $Template = $PowerShellCommand | ConvertFrom-Json -ErrorAction Stop
            $Blank = @(foreach ($Setting in $Template.AdvancedSettings.PSObject.Properties) { if ([string]::IsNullOrWhiteSpace("$($Setting.Value)")) { $Setting.Name } })
            if ([string]::IsNullOrWhiteSpace([string]$Template.Name)) {
                'The template needs the Name of the label policy.'
            } elseif (@($Template.Labels).Where({ $_ }).Count -eq 0) {
                'The template needs at least one label in Labels.'
            } elseif ($Blank.Count -gt 0) {
                "These settings have no value: $($Blank -join ', '). Give each a value, or leave the setting out to keep the policy's own value."
            }
        } catch {
            'The template is not valid JSON.'
        }
    } elseif ([string]::IsNullOrWhiteSpace($TenantFilter) -or $TenantFilter -eq 'AllTenants') {
        'Pick one tenant to capture the label policy from.'
    } elseif (-not [guid]::TryParse([string]$Guid, [ref]$PolicyGuid) -or $PolicyGuid -eq [guid]::Empty) {
        'A valid policy GUID is required.'
    }
    if ($Refusal) {
        Write-LogMessage -headers $Headers -API $APIName -tenant $LogTenant -message "Did not save a label policy template: $Refusal" -Sev Warning
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = $Refusal } })
    }

    try {
        $Notes = [System.Collections.Generic.List[string]]::new()
        if ($PowerShellCommand) {
            $Name = [string]$Template.Name
            $Summary = "Saved the template for label policy '$Name'."
        } else {
            $Labels = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-Label' -Compliance -ErrorAction Stop
            $Policies = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-LabelPolicy' -Compliance -ErrorAction Stop
            $Identity = $PolicyGuid.ToString()
            $Policy = $null
            foreach ($Candidate in $Policies) {
                if ($Candidate.Guid -eq $Identity) { $Policy = $Candidate; break }
            }
            if (-not $Policy) { throw [System.Management.Automation.ItemNotFoundException]::new("This label policy no longer exists in $TenantFilter. Refresh the list and try again.") }
            $Name = [string]$Policy.Name
            if ($Policy.Mode -eq 'PendingDeletion') { throw [System.ArgumentException]::new("Label policy '$Name' is being deleted, so it was not saved as a template.") }

            $LabelsByGuid = @{}
            $ParentIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($Label in $Labels) {
                foreach ($Key in @($Label.Guid, $Label.ImmutableId)) {
                    if ($Key -and -not $LabelsByGuid.ContainsKey("$Key")) { $LabelsByGuid["$Key"] = $Label }
                }
                if ($Label.ParentId) { $null = $ParentIds.Add("$($Label.ParentId)") }
            }
            $Published = @{}
            $LeftOutLabels = [System.Collections.Generic.List[string]]::new()
            foreach ($Entry in $Policy.Labels) {
                if (-not $Entry) { continue }
                $Match = $LabelsByGuid["$Entry"]
                if (-not $Match) {
                    foreach ($Label in $Labels) {
                        if ($Label.Name -eq $Entry) { $Match = $Label; break }
                    }
                }
                if ($Match -and $ParentIds.Contains("$($Match.Guid)")) { continue }
                $Parent = if ($Match.ParentId) { $LabelsByGuid["$($Match.ParentId)"] }
                if (-not $Match -or $Match.Mode -eq 'PendingDeletion' -or ($Match.ParentId -and -not $Parent)) {
                    $LeftOutLabels.Add("$($Match.DisplayName ?? $Entry)")
                    continue
                }
                $Reference = [ordered]@{ DisplayName = $Match.DisplayName }
                if ($Parent) { $Reference['ParentDisplayName'] = $Parent.DisplayName }
                $Published["$($Match.Guid)"] = [pscustomobject]$Reference
            }
            $TemplateLabels = foreach ($Label in ($Labels | Sort-Object -Property @{ Expression = { [int]$_.Priority } }, DisplayName)) {
                if ($Published.ContainsKey("$($Label.Guid)")) { $Published["$($Label.Guid)"] }
            }
            if (-not $TemplateLabels) { throw [System.ArgumentException]::new("Label policy '$Name' publishes no label CIPP can save by name, so it was not saved as a template.") }
            if ($LeftOutLabels.Count -gt 0) { $Notes.Add("Left out labels that do not exist in $TenantFilter or are being deleted: $($LeftOutLabels -join ', ').") }

            $SettingKeys = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
                    'mandatory', 'disablemandatoryinoutlook', 'defaultlabelid', 'outlookdefaultlabel', 'requiredowngradejustification',
                    'teamworkmandatory', 'teamworkdefaultlabelid', 'powerbimandatory', 'powerbidefaultlabelid', 'attachmentaction',
                    'enableaudit', 'enablerevokeguisupport', 'disableshowsensitivecontent', 'hidebarbydefault'))
            $LabelSettings = [System.Collections.Generic.HashSet[string]]::new([string[]]@('defaultlabelid', 'outlookdefaultlabel', 'teamworkdefaultlabelid', 'powerbidefaultlabelid'))
            $Settings = [ordered]@{}
            $OtherKeys = [System.Collections.Generic.List[string]]::new()
            $BlankKeys = [System.Collections.Generic.List[string]]::new()
            foreach ($Setting in $Policy.Settings) {
                if ($null -eq $Setting) { continue }
                if ($Setting -isnot [string] -and $null -ne $Setting.PSObject.Properties['Key']) {
                    $Key = "$($Setting.Key)".Trim()
                    $Value = "$($Setting.Value)".Trim()
                } else {
                    $Text = "$Setting".Trim()
                    if ($Text.StartsWith('[') -and $Text.EndsWith(']')) { $Text = $Text.Substring(1, $Text.Length - 2) }
                    $Split = $Text.IndexOf(', ')
                    $Key = if ($Split -lt 0) { $Text.TrimEnd(',').Trim() } else { $Text.Substring(0, $Split).Trim() }
                    $Value = if ($Split -lt 0) { '' } else { $Text.Substring($Split + 2).Trim() }
                }
                $Key = $Key.ToLowerInvariant()
                if (-not $SettingKeys.Contains($Key)) {
                    if ($Key -and -not $OtherKeys.Contains($Key)) { $OtherKeys.Add($Key) }
                } elseif ([string]::IsNullOrWhiteSpace($Value)) {
                    $BlankKeys.Add($Key)
                } elseif (-not $LabelSettings.Contains($Key)) {
                    $Settings[$Key] = $Value
                } elseif ($Key -eq 'outlookdefaultlabel' -and $Value -eq 'None') {
                    $Settings[$Key] = 'None'
                } elseif ($Published.ContainsKey($Value)) {
                    $Settings[$Key] = $Published[$Value]
                } else {
                    $Reason = if (-not $LabelsByGuid.ContainsKey($Value)) { "is not a label in $TenantFilter" } elseif ($LabelsByGuid[$Value].Mode -eq 'PendingDeletion') { 'is being deleted' } else { 'is not published by this policy' }
                    throw [System.ArgumentException]::new("Label policy '$Name' was not saved as a template: its setting $Key names label $Value, which $Reason. Templates hold default labels by name, so the default must be one of the policy's own labels.")
                }
            }
            if ($OtherKeys.Count -gt 0) { $Notes.Add("Left out settings CIPP does not carry: $($OtherKeys -join ', ').") }
            if ($BlankKeys.Count -gt 0) { $Notes.Add("Left out settings with no value: $($BlankKeys -join ', ').") }

            $AllUsers = $false
            $Named = 0
            foreach ($Entry in $Policy.ExchangeLocation) { if ("$Entry" -eq 'All') { $AllUsers = $true } elseif ("$Entry") { $Named++ } }
            $Audience = [System.Collections.Generic.List[string]]::new()
            if ($Named -eq 1) { $Audience.Add('1 user or group') } elseif ($Named -gt 1) { $Audience.Add("$Named users and groups") }
            $Restricted = $false
            foreach ($Property in $Policy.PSObject.Properties) {
                if ($Property.Name -eq 'ExchangeLocation' -or $Property.Name -notmatch '(Location|LocationException|AdaptiveScopes|AdaptiveScopesException|RBACScopes)$') { continue }
                $Count = 0
                foreach ($Entry in $Property.Value) { if ("$Entry") { $Count++ } }
                if ($Count -eq 0) { continue }
                $Kind = switch -Regex ($Property.Name) {
                    '^ExchangeLocationException$' { if ($AllUsers) { "all users except $Count" } else { "$Count excluded" } }
                    '^ModernGroupLocation$' { 'Microsoft 365 groups' }
                    '^ModernGroupLocationException$' { 'excluded Microsoft 365 groups' }
                    'RBACScopes$' { 'administrative units' }
                    'AdaptiveScopes' { 'adaptive scopes' }
                    default { 'locations CIPP does not carry' }
                }
                if ($Kind -ne 'Microsoft 365 groups') { $Restricted = $true }
                if (-not $Audience.Contains($Kind)) { $Audience.Add($Kind) }
            }
            if (-not [string]::IsNullOrWhiteSpace($Policy.PolicyConstraints)) {
                $Constraints = try { $Policy.PolicyConstraints | ConvertFrom-Json -ErrorAction Stop } catch { $null }
                $Constrained = $null -eq $Constraints
                foreach ($Constraint in $Constraints.PSObject.Properties) { foreach ($Entry in $Constraint.Value) { if ("$Entry") { $Constrained = $true } } }
                if ($Constrained) {
                    $Restricted = $true
                    if (-not $Audience.Contains('administrative units')) { $Audience.Add('administrative units') }
                }
            }
            $KeepAllUsers = $AllUsers -and $Audience.Count -eq 0
            if (-not $KeepAllUsers) {
                if ($Audience.Count -eq 0) { $Audience.Add('no users or groups') }
                $Hint = if (-not $Restricted) { ' To let it create the policy for all users, add "ExchangeLocation": ["All"] to the template.' }
                $Notes.Add("Left out the policy's audience ($($Audience -join ', ')). This template can only update an existing policy named '$Name' and cannot create one.$Hint")
            }

            $Template = [ordered]@{ Name = $Name }
            if (-not [string]::IsNullOrWhiteSpace($Policy.Comment)) { $Template['Comment'] = [string]$Policy.Comment }
            $Template['Labels'] = @($TemplateLabels)
            if ($KeepAllUsers) { $Template['ExchangeLocation'] = @('All') }
            if ($Settings.Count -gt 0) { $Template['AdvancedSettings'] = [pscustomobject]$Settings }
            $Template = [pscustomobject]$Template
            $Summary = "Saved label policy '$Name' as a template. Labels: $(@($TemplateLabels).Count). Settings: $($Settings.Count). Audience: $(if ($KeepAllUsers) { 'all users' } else { 'left out' })."
        }

        $Table = Get-CippTable -tablename 'templates'
        foreach ($Row in Get-CIPPAzDataTableEntity @Table -ErrorAction Stop -Filter "PartitionKey eq 'SensitivityLabelPolicyTemplate'" -Property PartitionKey, RowKey, JSON) {
            if ($Row.JSON -and ($Row.JSON | ConvertFrom-Json).Name -eq $Name) {
                $Notes.Add("Another saved template already describes label policy '$Name'. Keep one template per policy: two templates for one policy overwrite each other's settings.")
                break
            }
        }

        $TemplateGuid = (New-Guid).Guid
        $Table.Force = $true
        Add-CIPPAzDataTableEntity @Table -Entity @{
            JSON         = [string]($Template | ConvertTo-Json -Depth 10)
            RowKey       = $TemplateGuid
            PartitionKey = 'SensitivityLabelPolicyTemplate'
        }
        $Notes.Insert(0, $Summary)
        $Result = $Notes -join ' '
        Write-LogMessage -headers $Headers -API $APIName -tenant $LogTenant -message "$Result Template GUID: $TemplateGuid" -Sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        $Result = if ($StatusCode -lt 500) { $_.Exception.Message } else { "Failed to save the label policy template: $($ErrorMessage.NormalizedError)" }
        Write-LogMessage -headers $Headers -API $APIName -tenant $LogTenant -message $Result -Sev $(if ($StatusCode -lt 500) { 'Warning' } else { 'Error' }) -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result }
        })
}
