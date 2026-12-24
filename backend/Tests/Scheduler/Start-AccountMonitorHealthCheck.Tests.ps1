BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Entrypoints/Timer Functions/Start-AccountMonitorHealthCheck.ps1')

    function Get-CIPPTable { param($TableName) @{ Name = $TableName } }
    function Get-CIPPAzDataTableEntity { param($Name, $Filter) }
    function Add-CIPPAzDataTableEntity { param($Name, $Entity, [switch]$Force, $OperationType) }
    function Get-CIPPAccountMonitorTenant { }
    function New-CIPPAlertTemplate { param($Format, $InputObject, $Data, $CIPPURL) }
    function Send-CIPPAlert { param($Type, $Title, $HTMLContent, $JSONContent, $TenantFilter, $APIName, $SchemaSource, $InvokingCommand, [switch]$UseStandardizedSchema) }
    function Write-LogMessage { param($API, $tenant, $message, $LogData, $sev) }
    function Get-CippException { param($Exception) }

    $script:Ago = { param($Minutes) [datetime]::UtcNow.AddMinutes(-$Minutes).ToString('o') }
    $script:Covered = {
        param($Id, $Domain, $Alert = $true, $Destinations = '["Email","Webhook"]', $Paused = $false)
        [pscustomobject]@{ Tenant = [pscustomobject]@{ customerId = $Id; defaultDomainName = $Domain }; Source = 'AllTenants'; Settings = [pscustomobject]@{ AlertWhenBehind = $Alert; AlertDestinations = $Destinations; Paused = $Paused } }
    }
}

Describe 'Start-AccountMonitorHealthCheck' {
    BeforeEach {
        $script:Tenants = @(
            & $script:Covered 'g1' 'contoso.com'
            & $script:Covered 'g2' 'fabrikam.com' $true '["PSA"]'
            & $script:Covered 'g3' 'tailspin.com' $false
            & $script:Covered 'g4' 'paused.com'
            & $script:Covered 'g5' 'entry-paused.com' $true '["Email"]' $true
        )
        # Where each log is read up to is in the audit log feed's cursors, by tenant default domain; a pause is a row of its own.
        $script:Feeds = @(
            [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = 'Audit.Exchange'; LastSuccessUtc = (& $script:Ago 5) }
            [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = 'Audit.AzureActiveDirectory'; LastSuccessUtc = (& $script:Ago 90) }
            [pscustomobject]@{ PartitionKey = 'fabrikam.com'; RowKey = 'Audit.Exchange'; LastSuccessUtc = (& $script:Ago 3); LastErrorCode = 'AF429'; LastError = 'The service principal is disabled' }
            [pscustomobject]@{ PartitionKey = 'fabrikam.com'; RowKey = 'Audit.AzureActiveDirectory'; LastErrorCode = 'Listing'; LastError = 'Access denied'; BehindAlertedAt = (& $script:Ago 200) }
            [pscustomobject]@{ PartitionKey = 'tailspin.com'; RowKey = 'Audit.Exchange'; LastErrorCode = 'Listing'; LastError = 'Access denied' }
            [pscustomobject]@{ PartitionKey = 'paused.com'; RowKey = 'Audit.Exchange'; LastErrorCode = 'Listing'; LastError = 'Access denied' }
            [pscustomobject]@{ PartitionKey = 'entry-paused.com'; RowKey = 'Audit.Exchange'; LastErrorCode = 'Listing'; LastError = 'Access denied' }
        )
        $script:Pauses = @([pscustomobject]@{ PartitionKey = 'g4'; RowKey = 'Paused' })
        $script:Sent = [System.Collections.Generic.List[object]]::new()
        $script:Marked = $null
        Mock Get-CIPPAzDataTableEntity {
            switch ($Name) {
                'AuditLogFeedCursor' { $script:Feeds }
                'AccountMonitorFeed' { $script:Pauses }
                'SchedulerConfig' { @{ sendtoIntegration = $true } }
                'Config' { [pscustomobject]@{ Value = 'cipp.contoso.com' } }
            }
        }
        Mock Get-CIPPAccountMonitorTenant { $script:Tenants }
        Mock New-CIPPAlertTemplate { $script:LastData = $Data; [pscustomobject]@{ title = (@($Data.Tenant) -join ','); htmlcontent = '<p>behind</p>' } }
        Mock Send-CIPPAlert { $script:Sent.Add("$Type $Title") }
        Mock Add-CIPPAzDataTableEntity { $script:Marked = @($Entity) }
        Mock Write-LogMessage { }
    }

    It 'does nothing when no tenant asks for the alert' {
        $script:Tenants = @(& $script:Covered 'g3' 'tailspin.com' $false)
        Start-AccountMonitorHealthCheck

        Should -Invoke Send-CIPPAlert -Times 0 -Exactly
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'alerts each tenant that asks for it, where its settings say, leaving paused tenants out' {
        Start-AccountMonitorHealthCheck

        @($script:Sent | Sort-Object) | Should -Be @('email contoso.com', 'psa fabrikam.com', 'webhook contoso.com')
        # contoso is behind by more than an hour on Azure AD, and fabrikam's Exchange feed is failing; its Azure AD one was reported already
        $script:Marked.Count | Should -Be 2
        @($script:Marked.PartitionKey | Sort-Object) | Should -Be @('contoso.com', 'fabrikam.com')
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' }
    }

    It 'does not alert again for logs it already reported' {
        Start-AccountMonitorHealthCheck
        $script:Sent.Clear()
        Start-AccountMonitorHealthCheck

        $script:Sent.Count | Should -Be 0
    }
}
