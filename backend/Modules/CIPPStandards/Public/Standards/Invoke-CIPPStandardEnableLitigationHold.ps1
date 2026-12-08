function Invoke-CIPPStandardEnableLitigationHold {
    <#
    .FUNCTIONALITY
        Internal
    .COMPONENT
        (APIName) EnableLitigationHold
    .SYNOPSIS
        (Label) Enable Litigation Hold for all users
    .DESCRIPTION
        (Helptext) Enables litigation hold for all UserMailboxes with a valid license.
        (DocsDescription) Enables litigation hold for all UserMailboxes with a valid license.
    .NOTES
        CAT
            Exchange Standards
        TAG
        EXECUTIVETEXT
            Preserves all email content for legal and compliance purposes by preventing permanent deletion of emails, even when users attempt to delete them. This is essential for organizations subject to legal discovery requirements or regulatory compliance mandates.
        ADDEDCOMPONENT
            {"type":"textField","name":"standards.EnableLitigationHold.days","required":false,"label":"Days to apply for litigation hold","helperText":"Number of days to apply litigation hold for. If left blank or set to Unlimited, litigation hold will be applied indefinitely."}
        IMPACT
            Low Impact
        ADDEDDATE
            2024-06-25
        POWERSHELLEQUIVALENT
            Set-Mailbox -LitigationHoldEnabled \$true
        RECOMMENDEDBY
        REQUIREDCAPABILITIES
            "EXCHANGE_S_STANDARD"
            "EXCHANGE_S_ENTERPRISE"
            "EXCHANGE_S_STANDARD_GOV"
            "EXCHANGE_S_ENTERPRISE_GOV"
            "EXCHANGE_LITE"
        UPDATECOMMENTBLOCK
            Run the Tools\Update-StandardsComments.ps1 script to update this comment block
    .LINK
        https://docs.cipp.app/user-documentation/tenant/standards/alignment/templates/available-standards
    #>

    param($Tenant, $Settings)
    $TestResult = Test-CIPPStandardLicense -StandardName 'EnableLitigationHold' -TenantFilter $Tenant -Preset Exchange #No Foundation because that does not allow powershell access

    if ($TestResult -eq $false) {
        return $true
    } #we're done.

    $Days = 0
    $Unlimited = "$($Settings.days)" -eq 'Unlimited'
    $Culture = [cultureinfo]::InvariantCulture
    $GradeDuration = $Unlimited -or ([int]::TryParse("$($Settings.days)", [Globalization.NumberStyles]::Integer, $Culture, [ref]$Days) -and $Days -gt 0)
    $MailboxRequest = if ($GradeDuration) {
        @{
            cmdParams = @{ ResultSize = 'Unlimited' }
            Select    = 'UserPrincipalName,PersistedCapabilities,LitigationHoldEnabled,LitigationHoldDuration'
        }
    } else {
        @{
            cmdParams = @{ Filter = 'LitigationHoldEnabled -eq "False"' }
            Select    = 'UserPrincipalName,PersistedCapabilities,LitigationHoldEnabled'
        }
    }
    $Held = [ref][timespan]::Zero
    $UnreadHold = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    try {
        $MailboxesNoLitHold = New-ExoRequest -tenantid $Tenant -cmdlet 'Get-Mailbox' @MailboxRequest -StreamPages | & {
            process {
                foreach ($Mailbox in $_.Value) {
                    if (-not ($Mailbox.PersistedCapabilities -contains 'EXCHANGE_S_ARCHIVE_ADDON' -or $Mailbox.PersistedCapabilities -contains 'BPOS_S_ArchiveAddOn' -or $Mailbox.PersistedCapabilities -contains 'EXCHANGE_S_ENTERPRISE' -or $Mailbox.PersistedCapabilities -contains 'BPOS_S_DlpAddOn' -or $Mailbox.PersistedCapabilities -contains 'BPOS_S_Enterprise')) { continue }
                    if (-not $GradeDuration -or $Mailbox.LitigationHoldEnabled -eq $false) { $Mailbox; continue }
                    $MailboxDuration = [string]$Mailbox.LitigationHoldDuration
                    if ($Mailbox.LitigationHoldEnabled -ne $true -or
                        ($MailboxDuration -ne 'Unlimited' -and -not [timespan]::TryParse($MailboxDuration, $Culture, $Held))) {
                        $null = $UnreadHold.Add($Mailbox.UserPrincipalName)
                        $Mailbox
                    } elseif ($MailboxDuration -ne 'Unlimited' -and ($Unlimited -or $Held.Value.TotalDays -lt $Days)) {
                        $Mailbox
                    }
                }
            }
        }
    } catch {
        $ErrorMessage = Get-NormalizedError -Message $_.Exception.Message
        Write-LogMessage -API 'Standards' -Tenant $Tenant -Message "Could not get the EnableLitigationHold state for $Tenant. Error: $ErrorMessage" -Sev Error
        return
    }
    if ($UnreadHold.Count -gt 0) {
        Write-LogMessage -API 'Standards' -tenant $Tenant -message "Litigation Hold status or duration could not be read for $($UnreadHold.Count) mailboxes, so they are reported and not changed: $(@($UnreadHold)[0..([Math]::Min(9, $UnreadHold.Count - 1))] -join ', ')" -sev Warning
    }

    if ($Settings.remediate -eq $true) {
        if ($null -eq $MailboxesNoLitHold) {
            Write-LogMessage -API 'Standards' -tenant $Tenant -message 'Litigation Hold already enabled for all accounts' -sev Info
        } else {
            try {
                $Duration = if ($GradeDuration) { $Unlimited ? 'Unlimited' : $Days.ToString($Culture) }
                $Changing = [System.Collections.Generic.List[string]]::new()
                $Request = foreach ($Mailbox in $MailboxesNoLitHold) {
                    if ($UnreadHold.Contains($Mailbox.UserPrincipalName)) { continue }
                    $Changing.Add("$($Mailbox.UserPrincipalName) ($($Mailbox.LitigationHoldEnabled -eq $true ? [string]$Mailbox.LitigationHoldDuration : 'no hold'))")
                    $params = @{
                        CmdletInput = @{
                            CmdletName = 'Set-Mailbox'
                            Parameters = @{ Identity = $Mailbox.UserPrincipalName; LitigationHoldEnabled = $true }
                        }
                    }
                    if ($GradeDuration) {
                        $params.CmdletInput.Parameters['LitigationHoldDuration'] = $Duration
                    }
                    $params
                }

                if ($Changing.Count -gt 0) {
                    Write-LogMessage -API 'Standards' -tenant $Tenant -message "EnableLitigationHold: changing $($Changing.Count) mailboxes, hold before the change: $($Changing.GetRange(0, [Math]::Min(100, $Changing.Count)) -join ', ')$($Changing.Count -gt 100 ? " and $($Changing.Count - 100) more (all in this entry's log data)" : '')" -sev Info -LogData @($Changing)
                }
                $BatchResults = if ($null -ne $Request) { New-ExoBulkRequest -tenantid $Tenant -cmdletArray @($Request) }
                foreach ($Result in $BatchResults) {
                    if ($Result.error) {
                        $ErrorMessage = Get-NormalizedError -Message $Result.error
                        Write-LogMessage -API 'Standards' -tenant $Tenant -message "Failed to Enable Litigation Hold for $($Result.Target). Error: $ErrorMessage" -sev Error
                    }
                }
            } catch {
                $ErrorMessage = Get-NormalizedError -Message $_.Exception.Message
                Write-LogMessage -API 'Standards' -tenant $Tenant -message "Failed to Enable Litigation Hold for all accounts. Error: $ErrorMessage" -sev Error
            }
        }

    }

    if ($Settings.alert -eq $true) {
        if (($MailboxesNoLitHold | Measure-Object).Count -gt 0) {
            $AlertMessage = "$($GradeDuration ? 'Mailboxes with missing, short or unreadable Litigation Hold' : 'Mailboxes without Litigation Hold'): $($MailboxesNoLitHold.Count)"
            Write-StandardsAlert -message $AlertMessage -object $MailboxesNoLitHold -tenant $Tenant -standardName 'EnableLitigationHold' -standardId $Settings.standardId
            Write-LogMessage -API 'Standards' -tenant $Tenant -message $AlertMessage -sev Info
        } else {
            Write-LogMessage -API 'Standards' -tenant $Tenant -message 'All mailboxes have Litigation Hold enabled' -sev Info
        }
    }

    if ($Settings.report -eq $true) {
        $filtered = $MailboxesNoLitHold | Select-Object -Property UserPrincipalName
        $state = $filtered ? $MailboxesNoLitHold : @()

        $CurrentValue = [PSCustomObject]@{
            EnableLitigationHold = @($state)
        }
        $ExpectedValue = [PSCustomObject]@{
            EnableLitigationHold = @()
        }

        Set-CIPPStandardsCompareField -FieldName 'standards.EnableLitigationHold' -CurrentValue $CurrentValue -ExpectedValue $ExpectedValue -Tenant $Tenant
    }
}
