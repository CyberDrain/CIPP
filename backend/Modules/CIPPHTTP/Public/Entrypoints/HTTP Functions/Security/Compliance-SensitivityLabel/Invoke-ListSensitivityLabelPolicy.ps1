Function Invoke-ListSensitivityLabelPolicy {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Security.SensitivityLabel.Read
    .DESCRIPTION
        Lists the sensitivity label policies of a tenant: which labels each policy publishes, to whom, whether labelling is mandatory, the default labels and the distribution status.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $TenantFilter = $Request.Query.tenantFilter

    $SettingFields = @{
        'mandatory'                     = 'UsersMustLabelDocumentsAndEmails'
        'disablemandatoryinoutlook'     = 'EmailsExemptFromMandatoryLabelling'
        'defaultlabelid'                = 'DefaultLabelForDocuments'
        'outlookdefaultlabel'           = 'DefaultLabelForEmails'
        'requiredowngradejustification' = 'UsersGiveReasonToRemoveOrLowerLabel'
        'teamworkmandatory'             = 'UsersMustLabelMeetings'
        'teamworkdefaultlabelid'        = 'DefaultLabelForMeetings'
        'powerbimandatory'              = 'PowerBILabelRequired'
        'powerbidefaultlabelid'         = 'PowerBIDefaultLabel'
        'attachmentaction'              = 'EmailsTakeLabelOfAttachments'
        'enableaudit'                   = 'SendLabelActivityToAuditing'
        'enablerevokeguisupport'        = 'ShowTrackAndRevokeButton'
        'disableshowsensitivecontent'   = 'HideHighlightedSensitiveContent'
        'hidebarbydefault'              = 'HideLabelNameOnSensitivityBar'
    }
    $LabelSettings = [System.Collections.Generic.HashSet[string]]::new([string[]]@('defaultlabelid', 'outlookdefaultlabel', 'teamworkdefaultlabelid', 'powerbidefaultlabelid'), [System.StringComparer]::OrdinalIgnoreCase)
    $StatusWords = @{
        'Pending' = 'Being distributed to users (can take up to 24 hours)'
        'Success' = 'Distributed'
        'Error'   = 'Distribution failed'
    }

    try {
        $Labels = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-Label' -Compliance -ErrorAction Stop
        $Policies = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-LabelPolicy' -Compliance -ErrorAction Stop

        $LabelsById = @{}
        foreach ($Label in $Labels) {
            foreach ($Key in @($Label.Name, $Label.Guid, $Label.ImmutableId)) {
                if ($Key -and -not $LabelsById.ContainsKey("$Key")) { $LabelsById["$Key"] = $Label }
            }
        }
        $LabelPaths = @{}
        foreach ($Label in $Labels) {
            $Path = $Label.DisplayName
            if ($Label.ParentId -and $LabelsById.ContainsKey("$($Label.ParentId)")) { $Path = '{0} / {1}' -f $LabelsById["$($Label.ParentId)"].DisplayName, $Label.DisplayName }
            foreach ($Key in @($Label.Name, $Label.Guid, $Label.ImmutableId)) {
                if ($Key -and -not $LabelPaths.ContainsKey("$Key")) { $LabelPaths["$Key"] = $Path }
            }
        }

        $GraphRequest = foreach ($Policy in $Policies) {
            $PolicyLabels = [System.Collections.Generic.List[string]]::new()
            foreach ($Name in $Policy.Labels) {
                if (-not $Name) { continue }
                $PolicyLabels.Add(($LabelPaths["$Name"] ?? "$Name"))
            }

            $AllUsers = $false
            $AllGroups = $false
            $Named = 0
            foreach ($Entry in $Policy.ExchangeLocation) { if ("$Entry" -eq 'All') { $AllUsers = $true } elseif ($Entry) { $Named++ } }
            foreach ($Entry in $Policy.ModernGroupLocation) { if ("$Entry" -eq 'All') { $AllGroups = $true } elseif ($Entry) { $Named++ } }
            $Excluded = 0
            foreach ($Entry in $Policy.ExchangeLocationException) { if ($Entry) { $Excluded++ } }
            $Scope = if ($AllUsers -and $Excluded -gt 0) {
                'All users except {0}' -f $Excluded
            } elseif ($AllUsers) {
                'All users'
            } elseif ($AllGroups) {
                'All groups'
            } elseif ($Named -eq 1) {
                '1 user or group'
            } elseif ($Named -gt 1) {
                '{0} users and groups' -f $Named
            } else {
                'No users or groups'
            }

            $Row = [ordered]@{
                Name                      = $Policy.Name
                Comment                   = $Policy.Comment
                Priority                  = $Policy.Priority
                Status                    = if ($Policy.Mode -eq 'PendingDeletion') { 'Being deleted' } else { $StatusWords["$($Policy.DistributionStatus)"] ?? $Policy.DistributionStatus }
                DistributionStatus        = $Policy.DistributionStatus
                Labels                    = @($PolicyLabels)
                LabelCount                = $PolicyLabels.Count
                Scope                     = $Scope
                ExchangeLocation          = $Policy.ExchangeLocation
                ExchangeLocationException = $Policy.ExchangeLocationException
                ModernGroupLocation       = $Policy.ModernGroupLocation
            }
            foreach ($Field in $SettingFields.Values) { $Row[$Field] = $null }
            $OtherSettings = [System.Collections.Generic.List[string]]::new()
            foreach ($Setting in $Policy.Settings) {
                if ($null -eq $Setting) { continue }
                if ($Setting -isnot [string] -and $null -ne $Setting.PSObject.Properties['Key']) {
                    $Key = "$($Setting.Key)".Trim()
                    $Value = "$($Setting.Value)".Trim()
                } else {
                    $Text = "$Setting".Trim()
                    if ($Text.StartsWith('[') -and $Text.EndsWith(']')) { $Text = $Text.Substring(1, $Text.Length - 2) }
                    $Split = $Text.IndexOf(', ')
                    if ($Split -lt 0) { $OtherSettings.Add($Text); continue }
                    $Key = $Text.Substring(0, $Split).Trim()
                    $Value = $Text.Substring($Split + 2).Trim()
                }
                if (-not $SettingFields.ContainsKey($Key)) { $OtherSettings.Add(('{0}: {1}' -f $Key, $Value)); continue }
                $Row[$SettingFields[$Key]] = if ($LabelSettings.Contains($Key)) {
                    $LabelPaths[$Value] ?? $Value
                } elseif ($Value -eq 'true') {
                    $true
                } elseif ($Value -eq 'false') {
                    $false
                } else {
                    $Value
                }
            }
            $Row['OtherSettings'] = @($OtherSettings)
            $Row['WhenChangedUTC'] = $Policy.WhenChangedUTC
            $Row['Guid'] = $Policy.Guid
            [PSCustomObject]$Row
        }
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-NormalizedError -Message $_.Exception.Message
        $StatusCode = [HttpStatusCode]::InternalServerError
        $GraphRequest = $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @($GraphRequest)
        })
}
