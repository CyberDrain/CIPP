BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Entrypoints/Timer Functions/Start-AccountMonitorHealthCheck.ps1')

    function Get-CIPPTable { param($TableName) @{ Name = $TableName } }
    function Get-CIPPAzDataTableEntity { param($Name, $Filter) }
    function Add-CIPPAzDataTableEntity { param($Name, $Entity, [switch]$Force) }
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
        $script:Feeds = @(
            [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'Audit.Exchange'; Status = 'Active'; LastPoll = (& $script:Ago 5) }
            [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'Audit.AzureActiveDirectory'; Status = 'Active'; LastPoll = (& $script:Ago 90) }
            [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'Learning'; Status = 'Failed' }
            [pscustomobject]@{ PartitionKey = 'g2'; RowKey = 'Audit.Exchange'; Status = 'Failed'; Error = 'The service principal is disabled' }
            [pscustomobject]@{ PartitionKey = 'g2'; RowKey = 'Audit.AzureActiveDirectory'; Status = 'Disabled'; Error = 'Access denied'; BehindAlertedAt = (& $script:Ago 200) }
            [pscustomobject]@{ PartitionKey = 'g3'; RowKey = 'Audit.Exchange'; Status = 'Failed'; Error = 'Access denied' }
            [pscustomobject]@{ PartitionKey = 'g4'; RowKey = 'Audit.Exchange'; Status = 'Failed'; Error = 'Access denied' }
            [pscustomobject]@{ PartitionKey = 'g4'; RowKey = 'Paused' }
            [pscustomobject]@{ PartitionKey = 'g5'; RowKey = 'Audit.Exchange'; Status = 'Failed'; Error = 'Access denied' }
        )
        $script:Sent = [System.Collections.Generic.List[object]]::new()
        $script:Marked = $null
        Mock Get-CIPPAzDataTableEntity {
            switch ($Name) {
                'AccountMonitorFeed' { $script:Feeds }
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
        $script:Marked.Count | Should -Be 2
        @($script:Marked.RowKey | Sort-Object) | Should -Be @('Audit.AzureActiveDirectory', 'Audit.Exchange')
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' }
    }

    It 'does not alert again for logs it already reported' {
        Start-AccountMonitorHealthCheck
        $script:Sent.Clear()
        Start-AccountMonitorHealthCheck

        $script:Sent.Count | Should -Be 0
    }
}
