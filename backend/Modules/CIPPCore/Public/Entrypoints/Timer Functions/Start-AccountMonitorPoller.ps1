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

        $Batch = foreach ($Covered in Get-CIPPAccountMonitorTenant) {
            if ($Covered.Source -eq 'Conflict' -or $Covered.Settings.Paused -eq $true) { continue }
            [PSCustomObject]@{
                FunctionName = 'AccountMonitorFeed'
                customerId   = [string]$Covered.Tenant.customerId
                TenantFilter = $Covered.Tenant.defaultDomainName
                ContentTypes = @('Audit.AzureActiveDirectory', 'Audit.Exchange')
                Settings     = @{
                    CaseLevel         = [string]$Covered.Settings.CaseLevel
                    RemediateLevel    = [string]$Covered.Settings.RemediateLevel
                    ProtectedAccounts = [string]$Covered.Settings.ProtectedAccounts
                    AlertDestinations = [string]$Covered.Settings.AlertDestinations
                    AlertOnAnyFlag    = $Covered.Settings.AlertOnAnyFlag -eq $true
                    DisabledRules     = [string]$Covered.Settings.DisabledRules
                }
            }
        }
        if (@($Batch).Count -eq 0) { return }

        $InputObject = [PSCustomObject]@{
            OrchestratorName = 'AccountMonitorPoller'
            Batch            = @($Batch)
            SkipLog          = $true
            AllowCollision   = $false
            # ahead of tests, cache and standards runs, which otherwise hold collection back until they finish
            Priority         = 0
        }
        if ($PSCmdlet.ShouldProcess('Account Monitoring', 'Starting feed poll')) {
            Start-CIPPOrchestrator -InputObject $InputObject
        }
    } catch {
        Write-LogMessage -API 'AccountMonitor' -message "Could not start the Account Monitoring feed poll: $($_.Exception.Message)" -sev Error -LogData (Get-CippException -Exception $_)
    }
}
