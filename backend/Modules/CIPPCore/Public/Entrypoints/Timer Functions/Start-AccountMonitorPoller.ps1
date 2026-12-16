function Start-AccountMonitorPoller {
    <#
    .SYNOPSIS
        Queues one Account Monitoring log collection per included tenant.
    .FUNCTIONALITY
        Entrypoint
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param()
    try {
        # the last run is still going: skip before reading settings or tenants
        if ([Craft.Services.OrchestratorBridge]::IsRunActive('AccountMonitorPoller')) { return }

        $Batch = foreach ($Tenant in Get-CIPPAccountMonitorTenant) {
            [PSCustomObject]@{
                FunctionName = 'AccountMonitorFeed'
                customerId   = [string]$Tenant.customerId
                TenantFilter = $Tenant.defaultDomainName
                ContentTypes = @('Audit.AzureActiveDirectory', 'Audit.Exchange')
            }
        }
        if (@($Batch).Count -eq 0) { return }

        $InputObject = [PSCustomObject]@{
            OrchestratorName = 'AccountMonitorPoller'
            Batch            = @($Batch)
            SkipLog          = $true
            AllowCollision   = $false
        }
        if ($PSCmdlet.ShouldProcess('Account Monitoring', 'Starting feed poll')) {
            Start-CIPPOrchestrator -InputObject $InputObject
        }
    } catch {
        Write-LogMessage -API 'AccountMonitor' -message "Could not start the Account Monitoring feed poll: $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
    }
}
