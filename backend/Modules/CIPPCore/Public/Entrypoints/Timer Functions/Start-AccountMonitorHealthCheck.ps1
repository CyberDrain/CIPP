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
        $SettingsTable = Get-CIPPTable -TableName 'Settings'
        $Settings = Get-CIPPAzDataTableEntity @SettingsTable -Filter "PartitionKey eq 'AccountMonitor' and RowKey eq 'Config'"
        if ($Settings.AlertWhenBehind -ne $true) { return }
        $Destinations = @(if ($null -eq $Settings.AlertDestinations) { 'Email', 'Webhook', 'PSA' } else { $Settings.AlertDestinations | ConvertFrom-Json })
        if ($Destinations.Count -eq 0) { return }

        $Tenants = @{}
        foreach ($Tenant in Get-CIPPAccountMonitorTenant -Config $Settings) { $Tenants[[string]$Tenant.customerId] = $Tenant }
        if ($Tenants.Count -eq 0) { return }

        $Logs = @{ 'Audit.AzureActiveDirectory' = 'Sign-ins and directory changes'; 'Audit.Exchange' = 'Exchange changes' }
        $Now = [datetime]::UtcNow
        $Table = Get-CIPPTable -TableName 'AccountMonitorFeed'
        $All = @(Get-CIPPAzDataTableEntity @Table)
        $Paused = @{}
        foreach ($Row in $All) { if ($Row.RowKey -eq 'Paused') { $Paused[[string]$Row.PartitionKey] = $true } }
        $Behind = [System.Collections.Generic.List[object]]::new()
        $Rows = foreach ($Row in $All) {
            $Tenant = $Tenants[[string]$Row.PartitionKey]
            if (-not $Tenant -or $Row.RowKey -eq 'Paused' -or $Paused[[string]$Row.PartitionKey] -or $Row.BehindAlertedAt) { continue }
            $LastRead = if ($Row.LastPoll) { ([datetimeoffset]$Row.LastPoll).UtcDateTime }
            $Status = switch ($Row.Status) {
                'Failed' { 'Failed' }
                'Disabled' { 'Disabled due to errors' }
                default { if ($LastRead -and $LastRead -le $Now.AddHours(-1)) { 'Behind' } }
            }
            if (-not $Status) { continue }
            $Behind.Add([pscustomobject]@{
                    Tenant           = $Tenant.defaultDomainName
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

            $Email = New-CIPPAlertTemplate -Format 'html' -InputObject 'accountMonitorFeed' -Data @($Behind) -CIPPURL $CIPPURL
            if ('Email' -in $Destinations) { $null = Send-CIPPAlert -Type 'email' -Title $Email.title -HTMLContent $Email.htmlcontent -TenantFilter 'AllTenants' -APIName 'AccountMonitor' }
            if ('PSA' -in $Destinations -and $Config.sendtoIntegration) {
                $Ticket = New-CIPPAlertTemplate -Format 'psa' -InputObject 'accountMonitorFeed' -Data @($Behind) -CIPPURL $CIPPURL
                $null = Send-CIPPAlert -Type 'psa' -Title $Ticket.title -HTMLContent $Ticket.htmlcontent -TenantFilter 'AllTenants' -APIName 'AccountMonitor'
            }
            if ('Webhook' -in $Destinations) {
                $WebhookData = [pscustomobject]@{ Title = $Email.title; Logs = @($Behind) } | ConvertTo-Json -Depth 5 -Compress
                $null = Send-CIPPAlert -Type 'webhook' -Title $Email.title -JSONContent $WebhookData -TenantFilter 'AllTenants' -APIName 'AccountMonitor' -SchemaSource 'Account Monitoring' -InvokingCommand 'Start-AccountMonitorHealthCheck' -UseStandardizedSchema:$([boolean]$Config.UseStandardizedSchema)
            }
            $null = Add-CIPPAzDataTableEntity @Table -Entity @($Rows) -Force
            Write-LogMessage -API 'AccountMonitor' -tenant 'Global' -message "Account Monitoring log collection is failing or more than an hour behind for $(@($Behind.Tenant | Select-Object -Unique).Count) tenant(s). An alert was sent." -sev Warning -LogData @($Behind)
        }
    } catch {
        Write-LogMessage -API 'AccountMonitor' -tenant 'Global' -message "Could not check whether Account Monitoring log collection is failing or behind: $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
    }
}
