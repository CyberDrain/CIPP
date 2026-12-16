function Invoke-ExecAccountMonitorSettings {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        CIPP.AppSettings.ReadWrite
    .SYNOPSIS
        Gets or sets the Account Monitoring settings.
    .DESCRIPTION
        GET with List=true returns which tenants are monitored, the level at which a BEC case is started, the level at which a case is started and remediation runs, the accounts excluded from automatic remediation, where alerts are sent, whether to alert when a tenant's logs are behind, which rules are switched on, and the levels to choose from. POST saves them. Monitoring is off until tenants are included, and automatic remediation is off until a level is chosen for it.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $StatusCode = [HttpStatusCode]::OK
    $Rules = [System.IO.File]::ReadAllText((Join-Path $env:CIPPRootPath 'Config\AccountMonitorRules.json')) | ConvertFrom-Json
    $Levels = @($Rules.levels.PSObject.Properties.Name)
    # the rules that can flag an account; the zero-weight entries only record that something happened
    $RuleIds = @(foreach ($Weight in $Rules.weights.PSObject.Properties) { if ($Weight.Value -gt 0) { $Weight.Name } })
    $Destinations = 'Email', 'Webhook', 'PSA'

    try {
        $Table = Get-CIPPTable -TableName 'Settings'
        if ($Request.Query.List -eq $true) {
            $Config = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'AccountMonitor' and RowKey eq 'Config'"
            $Results = @{
                IncludedTenants   = @(if ($Config.IncludedTenants) { $Config.IncludedTenants | ConvertFrom-Json })
                ExcludedTenants   = @(if ($Config.ExcludedTenants) { $Config.ExcludedTenants | ConvertFrom-Json })
                CaseLevel         = [string]$Config.CaseLevel
                RemediateLevel    = [string]$Config.RemediateLevel
                ProtectedAccounts = @(if ($Config.ProtectedAccounts) { $Config.ProtectedAccounts | ConvertFrom-Json })
                AlertDestinations = @(if ($null -eq $Config.AlertDestinations) { $Destinations } else { $Config.AlertDestinations | ConvertFrom-Json })
                AlertWhenBehind   = $Config.AlertWhenBehind -eq $true
                Rules             = @(
                    $Disabled = @(if ($Config.DisabledRules) { $Config.DisabledRules | ConvertFrom-Json })
                    foreach ($Id in $RuleIds) { @{ Id = $Id; Label = [string]$Rules.labels.$Id; Enabled = $Id -notin $Disabled } }
                )
                Levels            = $Levels
            }
        } else {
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
            # Tenants (customerId), tenant groups or AllTenants to monitor
            $IncludedTenants = @(foreach ($Tenant in $Request.Body.IncludedTenants) { if ($Tenant.value) { @{ value = [string]$Tenant.value; label = [string]$Tenant.label; type = [string]$Tenant.type } } })
            # Tenants (customerId) or tenant groups left out of monitoring
            $ExcludedTenants = @(foreach ($Tenant in $Request.Body.ExcludedTenants) { if ($Tenant.value) { @{ value = [string]$Tenant.value; label = [string]$Tenant.label; type = [string]$Tenant.type } } })
            # User principal names that are never remediated automatically, such as break-glass and service accounts
            $ProtectedAccounts = @(foreach ($Account in $Request.Body.ProtectedAccounts) { $Name = ([string]($Account.value ?? $Account)).Trim(); if ($Name) { $Name } })

            # Where alerts go: Email, Webhook, PSA
            $AlertDestinations = @(foreach ($Destination in $Request.Body.AlertDestinations) { $Name = [string]($Destination.value ?? $Destination); if ($Name -in $Destinations) { $Name } })
            # Send an alert when a tenant's activity has not been read for more than an hour
            $AlertWhenBehind = [bool]$Request.Body.AlertWhenBehind
            # Rule ids that are switched off
            $DisabledRules = @(foreach ($Rule in $Request.Body.DisabledRules) { if ([string]$Rule -in $RuleIds) { [string]$Rule } })

            Add-CIPPAzDataTableEntity @Table -Entity @{
                PartitionKey      = 'AccountMonitor'
                RowKey            = 'Config'
                IncludedTenants   = [string](ConvertTo-Json -InputObject $IncludedTenants -Compress)
                ExcludedTenants   = [string](ConvertTo-Json -InputObject $ExcludedTenants -Compress)
                CaseLevel         = $CaseLevel
                RemediateLevel    = $RemediateLevel
                ProtectedAccounts = [string](ConvertTo-Json -InputObject $ProtectedAccounts -Compress)
                AlertDestinations = [string](ConvertTo-Json -InputObject $AlertDestinations -Compress)
                AlertWhenBehind   = $AlertWhenBehind
                DisabledRules     = [string](ConvertTo-Json -InputObject $DisabledRules -Compress)
            } -Force | Out-Null
            $Summary = "$($IncludedTenants.Count) included, $($ExcludedTenants.Count) excluded, BEC case at $(if ($CaseLevel) { $CaseLevel } else { 'never' }), remediation at $(if ($RemediateLevel) { $RemediateLevel } else { 'never' }), $($ProtectedAccounts.Count) excluded accounts, alerts to $(if ($AlertDestinations) { $AlertDestinations -join ', ' } else { 'nowhere' }), $($DisabledRules.Count) rules switched off"
            Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "Saved the Account Monitoring settings: $Summary" -Sev 'Info'
            $Results = 'Saved the Account Monitoring settings'
        }
    } catch {
        $Results = "The Account Monitoring settings could not be read or saved: $($_.Exception.Message)"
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
