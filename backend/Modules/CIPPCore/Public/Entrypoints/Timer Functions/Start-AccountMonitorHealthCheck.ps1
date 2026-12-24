function Start-AccountMonitorHealthCheck {
    <#
    .SYNOPSIS
        Alerts when collecting a monitored tenant's logs is failing or more than an hour behind.
    .FUNCTIONALITY
        Entrypoint
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param()
    try {
        # tenants whose settings ask for the alert, with where it goes
        $Tenants = @{}
        foreach ($Covered in Get-CIPPAccountMonitorTenant) {
            if ($Covered.Settings.AlertWhenBehind -ne $true -or $Covered.Settings.Paused -eq $true -or -not $Covered.Settings.AlertDestinations) { continue }
            $Tenants[[string]$Covered.Tenant.customerId] = $Covered
        }
        if ($Tenants.Count -eq 0) { return }

        $Logs = @{ 'Audit.AzureActiveDirectory' = 'Sign-ins and directory changes'; 'Audit.Exchange' = 'Exchange changes' }
        $Now = [datetime]::UtcNow
        $Table = Get-CIPPTable -TableName 'AuditLogFeedCursor'
        $PausedTable = Get-CIPPTable -TableName 'AccountMonitorFeed'
        $Paused = @{}
        foreach ($Row in Get-CIPPAzDataTableEntity @PausedTable -Filter "RowKey eq 'Paused'") { $Paused[[string]$Row.PartitionKey] = $true }
        $ByDomain = @{}
        foreach ($Covered in $Tenants.Values) { $ByDomain[[string]$Covered.Tenant.defaultDomainName] = $Covered }
        $Behind = [System.Collections.Generic.List[object]]::new()
        $Rows = foreach ($Row in @(Get-CIPPAzDataTableEntity @Table)) {
            $Tenant = $ByDomain[[string]$Row.PartitionKey]
            if (-not $Tenant -or -not $Logs.ContainsKey([string]$Row.RowKey) -or $Paused[[string]$Tenant.Tenant.customerId] -or $Row.BehindAlertedAt) { continue }
            $LastRead = if ($Row.LastSuccessUtc) { ([datetimeoffset]$Row.LastSuccessUtc).UtcDateTime }
            $Status = if ($Row.LastErrorCode) { 'Failed' } elseif ($LastRead -and $LastRead -le $Now.AddHours(-1)) { 'Behind' }
            if (-not $Status) { continue }
            $Behind.Add([pscustomobject]@{
                    Tenant           = $Tenant.Tenant.defaultDomainName
                    Destinations     = [string]$Tenant.Settings.AlertDestinations
                    Logs             = $Logs[[string]$Row.RowKey]
                    Status           = $Status
                    'Last collected' = if ($LastRead) { $LastRead.ToString('u') } else { 'Never' }
                    Error            = [string]$Row.Error
                })
            $Row | Add-Member -NotePropertyName 'BehindAlertedAt' -NotePropertyValue $Now.ToString('o') -Force
            $Row
        }
        if ($Behind.Count -eq 0) { return }

        if ($PSCmdlet.ShouldProcess('Account Monitoring', 'Alert that logs are behind')) {
            $ConfigTable = Get-CIPPTable -TableName 'SchedulerConfig'
            $Config = [pscustomobject](Get-CIPPAzDataTableEntity @ConfigTable -Filter "RowKey eq 'CippNotifications' and PartitionKey eq 'CippNotifications'")
            $CippConfigTable = Get-CIPPTable -TableName 'Config'
            $CIPPURL = 'https://{0}' -f (Get-CIPPAzDataTableEntity @CippConfigTable -Filter "PartitionKey eq 'InstanceProperties' and RowKey eq 'CIPPURL'").Value

            # one alert per set of destinations, so each tenant's alert goes where its settings say
            foreach ($Group in $Behind | Group-Object -Property Destinations) {
                $Destinations = @($Group.Name | ConvertFrom-Json)
                $Data = @($Group.Group | Select-Object -ExcludeProperty Destinations)
                $Email = New-CIPPAlertTemplate -Format 'html' -InputObject 'accountMonitorFeed' -Data $Data -CIPPURL $CIPPURL
                if ('Email' -in $Destinations) { $null = Send-CIPPAlert -Type 'email' -Title $Email.title -HTMLContent $Email.htmlcontent -TenantFilter 'AllTenants' -APIName 'AccountMonitor' }
                if ('PSA' -in $Destinations -and $Config.sendtoIntegration) {
                    $Ticket = New-CIPPAlertTemplate -Format 'psa' -InputObject 'accountMonitorFeed' -Data $Data -CIPPURL $CIPPURL
                    $null = Send-CIPPAlert -Type 'psa' -Title $Ticket.title -HTMLContent $Ticket.htmlcontent -TenantFilter 'AllTenants' -APIName 'AccountMonitor'
                }
                if ('Webhook' -in $Destinations) {
                    $WebhookData = [pscustomobject]@{ Title = $Email.title; Logs = $Data } | ConvertTo-Json -Depth 5 -Compress
                    $null = Send-CIPPAlert -Type 'webhook' -Title $Email.title -JSONContent $WebhookData -TenantFilter 'AllTenants' -APIName 'AccountMonitor' -SchemaSource 'Account Monitoring' -InvokingCommand 'Start-AccountMonitorHealthCheck' -UseStandardizedSchema:$([boolean]$Config.UseStandardizedSchema)
                }
            }
            $null = Add-CIPPAzDataTableEntity @Table -Entity @(foreach ($Row in $Rows) { @{ PartitionKey = $Row.PartitionKey; RowKey = $Row.RowKey; BehindAlertedAt = $Row.BehindAlertedAt } }) -OperationType UpsertMerge
            Write-LogMessage -API 'AccountMonitor' -tenant 'Global' -message "Account Monitoring log collection is failing or more than an hour behind for $(@($Behind.Tenant | Select-Object -Unique).Count) tenant(s). An alert was sent." -sev Warning -LogData @($Behind)
        }
    } catch {
        Write-LogMessage -API 'AccountMonitor' -tenant 'Global' -message "Could not check whether Account Monitoring log collection is failing or behind: $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
    }
}
