BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Entrypoints/Timer Functions/Start-AccountMonitorHealthCheck.ps1')

    function Get-CIPPTable { param($TableName) @{ Name = $TableName } }
    function Get-CIPPAzDataTableEntity { param($Name, $Filter) }
    function Add-CIPPAzDataTableEntity { param($Name, $Entity, [switch]$Force) }
    function Get-CIPPAccountMonitorTenant { param($Config) }
    function New-CIPPAlertTemplate { param($Format, $InputObject, $Data, $CIPPURL) }
    function Send-CIPPAlert { param($Type, $Title, $HTMLContent, $JSONContent, $TenantFilter, $APIName, $SchemaSource, $InvokingCommand, [switch]$UseStandardizedSchema) }
    function Write-LogMessage { param($API, $tenant, $message, $LogData, $sev) }
    function Get-CippException { param($Exception) }

    $script:Ago = { param($Minutes) [datetime]::UtcNow.AddMinutes(-$Minutes).ToString('o') }
}

Describe 'Start-AccountMonitorHealthCheck' {
    BeforeEach {
        $script:Settings = [pscustomobject]@{ AlertWhenBehind = $true; AlertDestinations = '["Email","Webhook"]' }
        $script:Feeds = @(
            [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'Audit.Exchange'; Status = 'Active'; LastPoll = (& $script:Ago 5) }
            [pscustomobject]@{ PartitionKey = 'g1'; RowKey = 'Audit.AzureActiveDirectory'; Status = 'Active'; LastPoll = (& $script:Ago 90) }
            [pscustomobject]@{ PartitionKey = 'g2'; RowKey = 'Audit.Exchange'; Status = 'Failed'; Error = 'The service principal is disabled' }
            [pscustomobject]@{ PartitionKey = 'g3'; RowKey = 'Audit.Exchange'; Status = 'Disabled'; Error = 'Access denied'; LastPoll = (& $script:Ago 600) }
            [pscustomobject]@{ PartitionKey = 'g4'; RowKey = 'Audit.Exchange'; Status = 'Failed'; Error = 'Access denied' }
            [pscustomobject]@{ PartitionKey = 'g4'; RowKey = 'Paused' }
            [pscustomobject]@{ PartitionKey = 'g2'; RowKey = 'Audit.AzureActiveDirectory'; Status = 'Active'; LastPoll = (& $script:Ago 300); BehindAlertedAt = (& $script:Ago 200) }
            [pscustomobject]@{ PartitionKey = 'not-monitored'; RowKey = 'Audit.Exchange'; Status = 'Active'; LastPoll = (& $script:Ago 900) }
        )
        $script:Sent = @{}
        $script:Marked = $null
        Mock Get-CIPPAzDataTableEntity {
            switch ($Name) {
                'Settings' { $script:Settings }
                'AccountMonitorFeed' { $script:Feeds }
                'SchedulerConfig' { @{ sendtoIntegration = $true } }
                'Config' { [pscustomobject]@{ Value = 'cipp.contoso.com' } }
            }
        }
        Mock Get-CIPPAccountMonitorTenant {
            [pscustomobject]@{ customerId = 'g1'; defaultDomainName = 'contoso.com' }
            [pscustomobject]@{ customerId = 'g2'; defaultDomainName = 'fabrikam.com' }
            [pscustomobject]@{ customerId = 'g3'; defaultDomainName = 'tailspin.com' }
            [pscustomobject]@{ customerId = 'g4'; defaultDomainName = 'paused.com' }
        }
        Mock New-CIPPAlertTemplate { $script:Data = $Data; [pscustomobject]@{ title = 'behind'; htmlcontent = '<p>behind</p>' } }
        Mock Send-CIPPAlert { $script:Sent[$Type] = $true }
        Mock Add-CIPPAzDataTableEntity { $script:Marked = @($Entity) }
        Mock Write-LogMessage { }
    }

    It 'does nothing while the alert is switched off' {
        $script:Settings.AlertWhenBehind = $false
        Start-AccountMonitorHealthCheck

        Should -Invoke Send-CIPPAlert -Times 0 -Exactly
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0 -Exactly
    }

    It 'alerts once for monitored tenants whose logs are newly failing or behind, leaving paused tenants out' {
        Start-AccountMonitorHealthCheck

        @($script:Sent.Keys | Sort-Object) | Should -Be @('email', 'webhook')
        @($script:Data.Tenant) | Should -Be @('contoso.com', 'fabrikam.com', 'tailspin.com')
        @($script:Data.Status) | Should -Be @('Behind', 'Failed', 'Disabled due to errors')
        $script:Data[1].Error | Should -Be 'The service principal is disabled'
        $script:Marked.Count | Should -Be 3
        @($script:Marked.BehindAlertedAt).Where({ $_ }).Count | Should -Be 3
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' }
    }

    It 'does not alert again for a feed it already reported' {
        Start-AccountMonitorHealthCheck
        $script:Sent = @{}
        Start-AccountMonitorHealthCheck

        $script:Sent.Count | Should -Be 0
    }

    It 'sends nothing when every monitored feed was read in the last hour' {
        $script:Feeds = @($script:Feeds[0])
        Start-AccountMonitorHealthCheck

        Should -Invoke Send-CIPPAlert -Times 0 -Exactly
    }
}
