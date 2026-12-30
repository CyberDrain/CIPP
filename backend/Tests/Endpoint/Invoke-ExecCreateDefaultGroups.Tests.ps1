BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext { [int]$StatusCode; [object]$Body }
    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }

    function Test-CippAccess { param($Request, [switch]$GroupList) $script:GroupAccess }
    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Write-LogMessage { param($API, $tenant, $headers, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
    function Get-CippBulkStatusCode { param($Total, $Failed) 200 }
    . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Settings/Invoke-ExecCreateDefaultGroups.ps1')
}

Describe 'Invoke-ExecCreateDefaultGroups access' {
    BeforeEach { Mock Add-CIPPAzDataTableEntity { } }

    It 'refuses a caller who cannot manage every tenant group' {
        $script:GroupAccess = @('group-1')
        $Response = Invoke-ExecCreateDefaultGroups -Request ([pscustomobject]@{ Params = @{ CIPPEndpoint = 'ExecCreateDefaultGroups' }; Headers = @{} })
        $Response.StatusCode | Should -Be 403
        Should -Invoke Add-CIPPAzDataTableEntity -Times 0
    }

    It 'creates the groups for a caller with all-tenant access' {
        $script:GroupAccess = @('AllGroups')
        $Response = Invoke-ExecCreateDefaultGroups -Request ([pscustomobject]@{ Params = @{ CIPPEndpoint = 'ExecCreateDefaultGroups' }; Headers = @{} })
        $Response.StatusCode | Should -Not -Be 403
        Should -Invoke Add-CIPPAzDataTableEntity
    }
}

Describe 'Invoke-ExecCreateDefaultGroups with groups that already exist' {
    BeforeEach {
        $script:GroupAccess = @('AllGroups')
        # Answers like the table would: a row has to match every clause, and an unknown column matches nothing
        Mock Get-CIPPAzDataTableEntity {
            $Clauses = [regex]::Matches($Filter, "(\w+) eq '([^']*)'")
            $script:Rows.Where({ $Row = $_; -not $Clauses.Where({ "$($Row.($_.Groups[1].Value))" -ne $_.Groups[2].Value }) })
        }
        Mock Add-CIPPAzDataTableEntity { $script:Created.Add($Entity.RowKey) }
        $script:Created = [System.Collections.Generic.List[string]]::new()
        $script:DefaultId = '4dbca08b-7dc5-4e0f-bc25-14a90c8e0941'
    }

    It 'leaves <Case> alone and creates the other four' -ForEach @(
        @{ Case = 'an edited default group'; Id = '4dbca08b-7dc5-4e0f-bc25-14a90c8e0941'; Name = 'Business Premium License available'; GroupType = 'dynamic' }
        @{ Case = 'a renamed default group'; Id = '4dbca08b-7dc5-4e0f-bc25-14a90c8e0941'; Name = 'Premium customers'; GroupType = 'dynamic' }
        @{ Case = 'a default group changed to static'; Id = '4dbca08b-7dc5-4e0f-bc25-14a90c8e0941'; Name = 'Business Premium License available'; GroupType = 'static' }
        @{ Case = 'an own group with the same name'; Id = 'own-group'; Name = 'Business Premium License available'; GroupType = 'dynamic' }
    ) {
        $script:Rows = @([pscustomobject]@{ PartitionKey = 'TenantGroup'; RowKey = $Id; Name = $Name; GroupType = $GroupType })
        $Response = Invoke-ExecCreateDefaultGroups -Request ([pscustomobject]@{ Params = @{ CIPPEndpoint = 'ExecCreateDefaultGroups' }; Headers = @{} })

        $script:Created.Count | Should -Be 4
        $script:Created | Should -Not -Contain $script:DefaultId
        @($Response.Body.Results.resultText) | Should -Contain "Group 'Business Premium License available' already exists, skipping"
    }
}
