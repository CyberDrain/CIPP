function Get-CIPPAccountMonitorEventHit {
    <#
    .SYNOPSIS
        Checks directory and Exchange admin events against the Account Monitoring rules that need no history.
    .DESCRIPTION
        Details hold which condition matched and ids, never rule names, keywords or other user-written text.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Records,
        [Parameter(Mandatory = $true)]$Rules,
        [Parameter(Mandatory = $true)]$Heuristics,
        [Parameter(Mandatory = $true)]$RogueApps
    )

    $IgnoreScopes = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Rules.consent.ignoreScopes), [System.StringComparer]::OrdinalIgnoreCase)
    $CatalogScopes = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Heuristics.riskyScopes.catalogNames), [System.StringComparer]::OrdinalIgnoreCase)
    $TransportOperations = @($Heuristics.transportRules.operations).Where({ $_ -notmatch '^(Remove|Disable)-' })

    foreach ($Record in $Records) {
        $Actor = [string]$Record.UserId
        if ($Actor -notmatch '^[^@\s]+@[^@\s]+$') { continue }
        $Operation = ([string]$Record.Operation).TrimEnd('.', ' ')
        $Found = [System.Collections.Generic.List[object[]]]::new()

        if ($Record.Workload -eq 'Exchange') {
            $Parameters = @{}
            foreach ($Parameter in $Record.Parameters) { $Parameters[[string]$Parameter.Name] = [string]$Parameter.Value }

            if ($Operation -in 'New-InboxRule', 'Set-InboxRule') {
                $Reasons = @(
                    if ($Parameters['ForwardTo'] -or $Parameters['ForwardAsAttachmentTo'] -or $Parameters['RedirectTo']) { 'Forwards or redirects mail' }
                    if ($Parameters['DeleteMessage'] -eq 'True') { 'Deletes mail' }
                    if ($Parameters['MoveToFolder'] -match $Heuristics.inboxRules.lowVisibilityFolderRegex) { 'Moves mail to a folder that is rarely read' }
                    if ("$($Parameters['SubjectContainsWords']) $($Parameters['BodyContainsWords']) $($Parameters['SubjectOrBodyContainsWords'])" -match $Heuristics.inboxRules.sensitiveKeywordRegex) { 'Matches mail about payments, passwords or security warnings' }
                )
                if ($Reasons.Count -gt 0) { $Found.Add(@('SuspiciousInboxRule', @{ Operation = $Operation; Reasons = $Reasons })) }
                $Found.Add(@('MailboxChange', @{ Operation = $Operation }))
            } elseif ($Operation -eq 'Set-Mailbox' -and ($Parameters['ForwardingSmtpAddress'] -or $Parameters['ForwardingAddress'] -or $Parameters['GrantSendOnBehalfTo'])) {
                $Target = $Parameters['ForwardingSmtpAddress'] -replace '^smtp:', ''
                if ($Target -match '@(?<Domain>[^@\s]+)$') { $Found.Add(@('ExternalForwarding', @{ ForwardsTo = $Target; Domain = $Matches.Domain.ToLowerInvariant() })) }
                $Found.Add(@('MailboxChange', @{ Operation = $Operation }))
            } elseif ($Operation -in 'Add-MailboxPermission', 'Add-RecipientPermission', 'Add-MailboxFolderPermission') {
                $Found.Add(@('MailboxChange', @{ Operation = $Operation }))
            } elseif ($Operation -in $TransportOperations) {
                $Risky = @(foreach ($Name in $Parameters.PSBase.Keys) {
                        if ($Name -match $Heuristics.transportRules.riskyParameterRegex -or $Name -match $Heuristics.transportRules.recentParameterRegex) { $Name }
                    })
                if ($Risky.Count -gt 0) { $Found.Add(@('RiskyTransportRule', @{ Operation = $Operation; Actions = $Risky })) }
            }
        } else {
            $Modified = @{}
            foreach ($Property in $Record.ModifiedProperties) { $Modified[[string]$Property.Name] = [string]$Property.NewValue }

            if ($Operation -in 'Consent to application', 'Add delegated permission grant') {
                $Granted = if ($Modified['ConsentAction.Permissions'] -match 'Scope:\s*(?<Scopes>[^,\]]+)') { $Matches.Scopes } else { $Modified['DelegatedPermissionGrant.Scope'] }
                $RiskyScopes = @(foreach ($Scope in ([string]$Granted -split '[\s"]+')) {
                        if ($Scope -and -not $IgnoreScopes.Contains($Scope) -and ($Scope -match $Heuristics.riskyScopes.regex -or $CatalogScopes.Contains($Scope))) { $Scope }
                    })
                $RogueId = foreach ($Id in @($Record.ObjectId) + @($Record.Target.ID)) {
                    if ($Id -and $RogueApps.Apps.ContainsKey(([string]$Id).ToLowerInvariant())) { ([string]$Id).ToLowerInvariant(); break }
                }
                if ($RogueId) {
                    $Found.Add(@('RogueAppConsent', @{ AppId = $RogueId; AppName = [string]$RogueApps.Apps[$RogueId].Name }))
                } elseif ($RiskyScopes.Count -gt 0) {
                    $Found.Add(@('RiskyConsent', @{ App = [string]$Record.ObjectId; Scopes = $RiskyScopes }))
                }
            } elseif ($Operation -eq 'Add service principal credentials' -or $Operation -like 'Update application*Certificates and secrets management*') {
                $Found.Add(@('AppCredentialAdded', @{ App = [string]$Record.ObjectId }))
            } elseif ($Operation -eq 'Add member to role') {
                $Found.Add(@('AdminRoleAdded', @{ Role = $Modified['Role.DisplayName'] -replace '"', ''; AddedUser = [string]$Record.ObjectId }))
            } elseif ($Operation -like 'User registered*security info' -or $Operation -eq 'Admin registered security info') {
                $Found.Add(@('MfaRegistered', @{ Operation = $Operation }))
            }
        }

        foreach ($Hit in $Found) {
            # a sign-in method is registered for the user the event is about, not always by them
            $User = if ($Hit[0] -eq 'MfaRegistered' -and [string]$Record.ObjectId -match '^[^@\s]+@[^@\s]+$') { [string]$Record.ObjectId } else { $Actor }
            [pscustomobject]@{
                Rule              = $Hit[0]
                UserPrincipalName = $User.ToLowerInvariant()
                EventId           = [string]$Record.Id
                # the feed writes UTC without a zone
                EventTime         = ([datetimeoffset][datetime]::SpecifyKind([datetime]$Record.CreationTime, 'Utc')).ToUnixTimeSeconds()
                Details           = $Hit[1]
            }
        }
    }
}
