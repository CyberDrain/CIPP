BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext { [int]$StatusCode; [object]$Body }
    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    function Get-CippTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter, $Property) }
    function Test-CIPPAccess { param($Request, [switch]$TenantList) }
    function Get-CIPPAuditLogTenantScope { param($AccountMonitorFeed) }
    function Get-CippErrorStatusCode { param($ErrorRecord) [HttpStatusCode]::InternalServerError }
    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-ListAuditLogFeedStatus.ps1' | Select-Object -First 1).FullName
}

Describe 'Invoke-ListAuditLogFeedStatus' {
    BeforeEach {
        Mock Test-CIPPAccess { @('AllTenants') }
        Mock Get-CIPPAuditLogTenantScope { [pscustomobject]@{ defaultDomainName = 'contoso.com'; customerId = 'tid-1'; ContentTypes = @('Audit.Exchange', 'Audit.AzureActiveDirectory') } }
        Mock Get-CIPPAzDataTableEntity {
            if ($TableName -ne 'AuditLogFeedCursor') { return }
            [pscustomobject]@{ PartitionKey = 'Audit.Exchange'; RowKey = 'tid-1'; LastEndUtc = [datetime]::UtcNow.AddMinutes(-5); ListedThroughUtc = [datetime]::UtcNow }
            # a row left in the old tenant-first layout
            [pscustomobject]@{ PartitionKey = 'tid-1'; RowKey = 'Audit.AzureActiveDirectory'; LastEndUtc = [datetime]::UtcNow.AddMinutes(-5) }
        }
    }

    It 'reads each feed''s cursor by content type, then customerId, and ignores old tenant-first rows' {
        $Response = Invoke-ListAuditLogFeedStatus -Request ([pscustomobject]@{ Query = [pscustomobject]@{ tenantFilter = 'AllTenants' } }) -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Rows = @($Response.Body)
        $Rows.Where({ $_.ContentType -eq 'Audit.Exchange' })[0].Status | Should -Be 'Up to date'
        $Rows.Where({ $_.ContentType -eq 'Audit.AzureActiveDirectory' })[0].Status | Should -Be 'Waiting to start'
        Should -Invoke Get-CIPPAzDataTableEntity -Times 1 -Exactly -ParameterFilter { $TableName -eq 'AccountMonitorFeed' -and $Filter -eq "RowKey eq 'Paused'" }
    }
}
