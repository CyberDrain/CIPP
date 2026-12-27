function Invoke-ExecAccountMonitorSettings {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        CIPP.AppSettings.ReadWrite
    .SYNOPSIS
        Gets the choices for, saves or removes Account Monitoring settings for All Tenants, a tenant group or a tenant.
    .DESCRIPTION
        GET with List=true returns the levels, rules and alert destinations to choose from. POST with Action=Save stores a full set of settings for each target: All Tenants, a tenant group or a tenant. A tenant's own settings replace those of its group or All Tenants. POST with Action=Remove deletes one entry; a tenant then falls back to its group or All Tenants, or is no longer monitored when neither covers it.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $StatusCode = [HttpStatusCode]::OK
    $Rules = [System.IO.File]::ReadAllText((Join-Path $env:CIPPRootPath 'Config\AccountMonitorRules.json')) | ConvertFrom-Json
    $Levels = @($Rules.levels.PSObject.Properties.Name)
    $RuleIds = @(foreach ($Weight in $Rules.weights.PSObject.Properties) { if ($Weight.Value -gt 0) { $Weight.Name } })
    $Destinations = 'Email', 'Webhook', 'PSA'

    try {
        $Table = Get-CIPPTable -TableName 'Settings'
        # Save or Remove
        $Action = [string]$Request.Body.Action
        if ($Request.Query.List -eq $true) {
            $Results = @{
                Levels       = $Levels
                Destinations = $Destinations
                Rules        = @(foreach ($Id in $RuleIds) { @{ Id = $Id; Label = [string]$Rules.labels.$Id } })
            }
        } elseif ($Action -eq 'Remove') {
            # The entry to remove: AllTenants, a tenant group id or a tenant's customerId
            $EntryId = [string]$Request.Body.EntryId
            $Entry = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'AccountMonitor' and RowKey eq '$($EntryId -replace "'", "''")'"
            if (-not $Entry) {
                $StatusCode = [HttpStatusCode]::NotFound
                throw 'These settings no longer exist'
            }
            $null = Remove-CIPPAzDataTableEntity @Table -Entity $Entry -Force
            $Results = "Removed the Account Monitoring settings for $($Entry.Label)"
            Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Results -Sev 'Info'
        } elseif ($Action -eq 'Save') {
            # Level at which a BEC case is started for a flagged account; empty for never
            $CaseLevel = [string]($Request.Body.CaseLevel.value ?? $Request.Body.CaseLevel)
            # Level at which a BEC case is started and the BEC remediation defaults run; empty for never
            $RemediateLevel = [string]($Request.Body.RemediateLevel.value ?? $Request.Body.RemediateLevel)
            foreach ($Level in $CaseLevel, $RemediateLevel) {
                if ($Level -and $Level -notin $Levels) {
                    $StatusCode = [HttpStatusCode]::BadRequest
                    throw "'$Level' is not a level. Choose one of: $($Levels -join ', ')"
                }
            }
            # User principal names never remediated automatically; * is a wildcard
            $ProtectedAccounts = @(foreach ($Account in $Request.Body.ProtectedAccounts) { $Name = ([string]($Account.value ?? $Account)).Trim(); if ($Name) { $Name } })
            # User principal names whose activity is not checked at all, such as your own admin and service accounts; * is a wildcard
            $IgnoredAccounts = @(foreach ($Account in $Request.Body.IgnoredAccounts) { $Name = ([string]($Account.value ?? $Account)).Trim(); if ($Name) { $Name } })
            # Where alerts go: Email, Webhook, PSA
            $AlertDestinations = @(foreach ($Destination in $Request.Body.AlertDestinations) { $Name = [string]($Destination.value ?? $Destination); if ($Name -in $Destinations) { $Name } })
            # Rule ids that are switched off
            $DisabledRules = @(foreach ($Rule in $Request.Body.DisabledRules) { if ([string]$Rule -in $RuleIds) { [string]$Rule } })
            # What the settings apply to: AllTenants, tenant groups (type Group) or tenants (value is the customerId)
            $Targets = @(foreach ($Target in $Request.Body.Targets) { if ($Target.value) { $Target } })
            if ($Targets.Count -eq 0) {
                $StatusCode = [HttpStatusCode]::BadRequest
                throw 'Choose All Tenants, a tenant group or a tenant'
            }

            $Entities = foreach ($Target in $Targets) {
                $Existing = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'AccountMonitor' and RowKey eq '$(([string]$Target.value) -replace "'", "''")'"
                @{
                    PartitionKey      = 'AccountMonitor'
                    RowKey            = [string]$Target.value
                    Type              = if ($Target.value -eq 'AllTenants') { 'AllTenants' } elseif ($Target.type -eq 'Group') { 'Group' } else { 'Tenant' }
                    Label             = if ($Target.value -eq 'AllTenants') { 'All Tenants' } else { [string]$Target.label }
                    CaseLevel         = $CaseLevel
                    RemediateLevel    = $RemediateLevel
                    ProtectedAccounts = [string](ConvertTo-Json -InputObject $ProtectedAccounts -Compress)
                    IgnoredAccounts   = [string](ConvertTo-Json -InputObject $IgnoredAccounts -Compress)
                    AlertDestinations = [string](ConvertTo-Json -InputObject $AlertDestinations -Compress)
                    # Send an alert when this tenant's logs are failing or more than an hour behind
                    AlertWhenBehind   = [bool]$Request.Body.AlertWhenBehind
                    # Send an alert as soon as an account is flagged at any level, instead of only when a BEC case or remediation starts
                    AlertOnAnyFlag    = [bool]$Request.Body.AlertOnAnyFlag
                    DisabledRules     = [string](ConvertTo-Json -InputObject $DisabledRules -Compress)
                    Paused            = $Existing.Paused -eq $true
                }
            }
            $null = Add-CIPPAzDataTableEntity @Table -Entity @($Entities) -Force
            $Results = "Saved the Account Monitoring settings for $(@($Entities.Label) -join ', ')"
            Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "$Results`: BEC case at $(if ($CaseLevel) { $CaseLevel } else { 'never' }), remediation at $(if ($RemediateLevel) { $RemediateLevel } else { 'never' }), alerts to $(if ($AlertDestinations) { $AlertDestinations -join ', ' } else { 'nowhere' }), $($DisabledRules.Count) rules switched off" -Sev 'Info'
        } else {
            $StatusCode = [HttpStatusCode]::BadRequest
            throw 'Action must be Save or Remove'
        }
    } catch {
        $Results = "The Account Monitoring settings request failed: $($_.Exception.Message)"
        if ($StatusCode -eq [HttpStatusCode]::OK) {
            $StatusCode = [HttpStatusCode]::InternalServerError
            Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Results -Sev 'Error' -LogData (Get-CippException -Exception $_)
        } else {
            Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Results -Sev 'Warning'
        }
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Results }
        })
}
