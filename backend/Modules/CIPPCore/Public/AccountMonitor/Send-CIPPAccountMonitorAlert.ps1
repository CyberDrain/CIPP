function Send-CIPPAccountMonitorAlert {
    <#
    .SYNOPSIS
        Sends the alert for one Account Monitoring detection to the chosen destinations.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$TenantFilter,
        [Parameter(Mandatory = $true)]$Detection,
        [string[]]$Destinations = @('Email', 'Webhook', 'PSA'),
        $Labels
    )

    try {
        $Found = @(foreach ($Rule in @([string]$Detection.Rules | ConvertFrom-Json)) {
                if ($Rule.Weight -gt 0) { [pscustomobject]@{ Rule = $Rule.Rule; Label = [string]$Labels.($Rule.Rule); Count = $Rule.Count; Learning = $Rule.Learning } }
            })
        $Data = [pscustomobject]@{
            UserPrincipalName = [string]$Detection.UserPrincipalName
            UserId            = [string]$Detection.UserId
            Level             = [string]$Detection.Level
            Score             = $Detection.Score
            Rules             = $Found
            CaseId            = [string]$Detection.CaseId
            Remediation       = @(if ($Detection.Remediation) { [string]$Detection.Remediation | ConvertFrom-Json })
        }

        $ConfigTable = Get-CIPPTable -TableName 'SchedulerConfig'
        $Config = [pscustomobject](Get-CIPPAzDataTableEntity @ConfigTable -Filter "RowKey eq 'CippNotifications' and PartitionKey eq 'CippNotifications'")
        $CippConfigTable = Get-CIPPTable -TableName 'Config'
        $CIPPURL = 'https://{0}' -f (Get-CIPPAzDataTableEntity @CippConfigTable -Filter "PartitionKey eq 'InstanceProperties' and RowKey eq 'CIPPURL'").Value
        $AffectedUser = @{ UPN = $Data.UserPrincipalName; AzureOID = $Data.UserId }

        $Email = New-CIPPAlertTemplate -Format 'html' -InputObject 'accountMonitor' -Data $Data -CIPPURL $CIPPURL -Tenant $TenantFilter -Severity $Data.Level
        if ('Email' -in $Destinations) { $null = Send-CIPPAlert -Type 'email' -Title $Email.title -HTMLContent $Email.htmlcontent -TenantFilter $TenantFilter -APIName 'AccountMonitor' }

        if ('PSA' -in $Destinations -and $Config.sendtoIntegration) {
            $Ticket = New-CIPPAlertTemplate -Format 'psa' -InputObject 'accountMonitor' -Data $Data -CIPPURL $CIPPURL -Tenant $TenantFilter -Severity $Data.Level
            $null = Send-CIPPAlert -Type 'psa' -Title $Ticket.title -HTMLContent $Ticket.htmlcontent -TenantFilter $TenantFilter -APIName 'AccountMonitor' -Severity $Data.Level -AffectedUser $AffectedUser
        }

        if ('Webhook' -notin $Destinations) { return }
        $WebhookData = [pscustomobject]@{
            Title       = $Email.title
            Tenant      = $TenantFilter
            User        = $Data.UserPrincipalName
            UserId      = $Data.UserId
            Level       = $Data.Level
            Score       = $Data.Score
            Rules       = $Found
            CaseId      = $Data.CaseId
            Remediation = $Data.Remediation
        } | ConvertTo-Json -Depth 5 -Compress
        $null = Send-CIPPAlert -Type 'webhook' -Title $Email.title -JSONContent $WebhookData -TenantFilter $TenantFilter -APIName 'AccountMonitor' -SchemaSource 'Account Monitoring' -InvokingCommand 'Update-CIPPAccountMonitorDetection' -UseStandardizedSchema:$([boolean]$Config.UseStandardizedSchema)
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -API 'AccountMonitor' -tenant $TenantFilter -message "Could not send the Account Monitoring alert for $($Detection.UserPrincipalName): $($ErrorMessage.NormalizedError)" -sev Error -LogData $ErrorMessage
    }
}
