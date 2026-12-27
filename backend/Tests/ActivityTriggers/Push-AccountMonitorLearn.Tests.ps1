BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $BackendRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll')
    $script:OriginalRoot = $env:CIPPRootPath
    $env:CIPPRootPath = $BackendRoot
    . (Join-Path $BackendRoot 'Modules/CIPPActivityTriggers/Public/Entrypoints/Activity Triggers/Account Monitoring/Push-AccountMonitorLearn.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/BEC/ConvertTo-CIPPBecHostAddress.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/AccountMonitor/Get-CIPPAccountMonitorRules.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/AccountMonitor/Get-CIPPAccountMonitorClient.ps1')

    function Get-CIPPTable { param($TableName) @{ Name = $TableName } }
    function Get-CIPPAzDataTableEntity { param($Name, $Filter) }
    function Add-CIPPAzDataTableEntity { param($Name, $Entity, [switch]$Force) }
    function Get-CIPPTenantCapabilities { param($TenantFilter) }
    function Search-CIPPBecSignIn { param($TenantFilter, $Filter, $StartDate, $EndDate, $Select, [switch]$Stream) }
    function Search-CIPPBecAuditLog { param($TenantFilter, $StartDate, $EndDate, $Operations, $RecordType, $MaxPages) }
    function Get-CIPPGeoIPLocationBatch { param($IPs) }
    function Write-LogMessage { param($API, $tenant, $message, $LogData, $sev) }
    function Get-CippException { param($Exception) }

    $script:Adele = '11111111-1111-1111-1111-111111111111'
    $script:Megan = '22222222-2222-2222-2222-222222222222'
    $script:Item = @{ customerId = 'g1'; TenantFilter = 'contoso.com' }
}

AfterAll {
    $env:CIPPRootPath = $script:OriginalRoot
}

Describe 'Push-AccountMonitorLearn' {
    BeforeEach {
        $script:Baselines = [System.Collections.Generic.List[object]]::new()
        $script:State = $null
        $script:Premium = $true
        $script:Existing = @()
        $script:ClientRow = $null
        $script:Clients = $null
        Mock Get-CIPPAzDataTableEntity { if ($Name -eq 'AccountMonitorSignIns') { $script:ClientRow } else { $script:Existing } }
        Mock Add-CIPPAzDataTableEntity {
            if ($Name -eq 'AccountMonitorFeed') { $script:State = $Entity } elseif ($Name -eq 'AccountMonitorSignIns') { $script:Clients = $Entity } else { foreach ($Row in @($Entity)) { $script:Baselines.Add($Row) } }
        }
        Mock Get-CIPPTenantCapabilities { [pscustomobject]@{ AAD_PREMIUM = $script:Premium } }
        Mock Search-CIPPBecSignIn {
            [pscustomobject]@{ userId = $script:Adele; userPrincipalName = 'adele@contoso.com'; ipAddress = '203.0.113.5'; createdDateTime = '2026-12-01T08:00:00Z'; autonomousSystemNumber = 64500; location = [pscustomobject]@{ countryOrRegion = 'NL'; geoCoordinates = [pscustomobject]@{ latitude = 52.37; longitude = 4.9 } }; deviceDetail = [pscustomobject]@{ operatingSystem = 'Windows10'; browser = 'Edge 143.0.0' } }
            [pscustomobject]@{ userId = $script:Adele; ipAddress = '203.0.113.5'; createdDateTime = '2026-12-05T08:00:00Z'; autonomousSystemNumber = 64500; location = [pscustomobject]@{ countryOrRegion = 'NL' } }
            [pscustomobject]@{ userId = $script:Megan; ipAddress = '198.51.100.8'; createdDateTime = '2026-12-03T08:00:00Z'; autonomousSystemNumber = 64511; location = [pscustomobject]@{ countryOrRegion = 'DE' } }
        }
        Mock Search-CIPPBecAuditLog {
            [pscustomobject]@{ Complete = $true; Records = @(
                    [pscustomobject]@{ AuditData = [pscustomobject]@{ UserKey = $script:Adele; UserId = 'adele@contoso.com'; ClientIP = '203.0.113.5:443'; CreationTime = '2026-12-01T08:00:00'; DeviceProperties = @(@{ Name = 'OS'; Value = 'Windows10' }, @{ Name = 'BrowserType'; Value = 'Edge' }) } }
                    [pscustomobject]@{ AuditData = [pscustomobject]@{ UserKey = 'Not Available'; ClientIP = '203.0.113.5'; CreationTime = '2026-12-01T08:00:00' } }
                ) }
        }
        Mock Get-CIPPGeoIPLocationBatch { @{ '203.0.113.5' = [pscustomobject]@{ AS = 'AS64500 Home ISP'; CountryOrRegion = 'NL'; Lat = 51.92; Lon = 4.48 } } }
        Mock Write-LogMessage { }
    }

    It 'learns every account from the sign-in log where the tenant has one, and marks the tenant learned' {
        Push-AccountMonitorLearn -Item $script:Item

        Should -Invoke Search-CIPPBecSignIn -Times 1 -Exactly -ParameterFilter { $Stream -and ($EndDate - $StartDate).TotalDays -eq 30 }
        Should -Invoke Search-CIPPBecAuditLog -Times 0 -Exactly
        @($script:Baselines.RowKey | Sort-Object) | Should -Be @($script:Adele, $script:Megan)
        $Row = @($script:Baselines).Where({ $_.RowKey -eq $script:Adele })[0]
        $Row.PartitionKey | Should -Be 'g1'
        $Data = $Row.Data | ConvertFrom-Json
        $Data.IPs.'203.0.113.5'.SignIns | Should -Be 2
        $Data.IPs.'203.0.113.5'.Country | Should -Be 'NL'
        $Data.IPs.'203.0.113.5'.Lat | Should -Be 52.37
        $Data.IPs.'203.0.113.5'.Lon | Should -Be 4.9
        $Row.UserPrincipalName | Should -Be 'adele@contoso.com'
        $Data.IPs.'203.0.113.5'.FirstSeen | Should -BeLessThan $Data.IPs.'203.0.113.5'.LastSeen
        $Data.ASNs.'64500'.SignIns | Should -Be 2
        $Data.Countries.NL.SignIns | Should -Be 2
        ([datetimeoffset]$Row.LearningUntil).UtcDateTime | Should -BeLessThan ([datetime]::UtcNow.AddMinutes(1))
        $script:State.RowKey | Should -Be 'Learning'
        $script:State.Status | Should -Be 'Learned'
        $script:State.Accounts | Should -Be 2
    }

    It 'learns from the audit log for a tenant without a sign-in log, looking the network and country up' {
        $script:Premium = $false
        Push-AccountMonitorLearn -Item $script:Item

        Should -Invoke Search-CIPPBecSignIn -Times 0 -Exactly
        Should -Invoke Search-CIPPBecAuditLog -Times 1 -Exactly -ParameterFilter { $Operations -eq 'UserLoggedIn' }
        $script:Baselines.Count | Should -Be 1
        $Data = $script:Baselines[0].Data | ConvertFrom-Json
        $Data.IPs.'203.0.113.5'.SignIns | Should -Be 1
        $Data.IPs.'203.0.113.5'.ASN | Should -Be '64500'
        $Data.IPs.'203.0.113.5'.Lat | Should -Be 51.92
        $script:Baselines[0].UserPrincipalName | Should -Be 'adele@contoso.com'
        $Data.ASNs.'64500'.SignIns | Should -Be 1
        $Data.Countries.NL.SignIns | Should -Be 1
        $script:State.Status | Should -Be 'Learned'
    }

    It 'takes the account''s name from a later sign-in when the first one says "Not Available"' {
        $script:Premium = $false
        Mock Search-CIPPBecAuditLog {
            [pscustomobject]@{ Complete = $true; Records = @(
                    [pscustomobject]@{ AuditData = [pscustomobject]@{ UserKey = $script:Adele; UserId = 'Not Available'; ClientIP = '203.0.113.5'; CreationTime = '2026-12-01T07:00:00' } }
                    [pscustomobject]@{ AuditData = [pscustomobject]@{ UserKey = $script:Adele; UserId = 'adele@contoso.com'; ClientIP = '203.0.113.5'; CreationTime = '2026-12-01T08:00:00' } }
                ) }
        }
        Push-AccountMonitorLearn -Item $script:Item

        $script:Baselines[0].UserPrincipalName | Should -Be 'adele@contoso.com'
    }

    It 'adds to what an account already has' {
        $script:Existing = @([pscustomobject]@{ RowKey = $script:Adele; Created = '2026-12-10T00:00:00.0000000Z'; Data = '{"IPs":{"192.0.2.9":{"FirstSeen":1,"LastSeen":2,"SignIns":3}},"ASNs":{},"Countries":{}}' })
        Push-AccountMonitorLearn -Item $script:Item

        $Row = @($script:Baselines).Where({ $_.RowKey -eq $script:Adele })[0]
        $Row.Created | Should -Be '2026-12-10T00:00:00.0000000Z'
        @(($Row.Data | ConvertFrom-Json).IPs.PSObject.Properties.Name | Sort-Object) | Should -Be @('192.0.2.9', '203.0.113.5')
    }

    It 'learns the apps and browsers the tenant uses from the <Source>, keeping what it already knew' -ForEach @(
        @{ Source = 'sign-in log'; Premium = $true }
        @{ Source = 'audit log'; Premium = $false }
    ) {
        $script:Premium = $Premium
        $script:ClientRow = [pscustomobject]@{ LearningUntil = '2026-12-20T00:00:00.0000000Z'; Data = '{"ios/mobilesafari":5}' }
        Push-AccountMonitorLearn -Item $script:Item

        $script:Clients.RowKey | Should -Be 'Clients'
        $script:Clients.LearningUntil | Should -Be '2026-12-20T00:00:00.0000000Z'
        @(($script:Clients.Data | ConvertFrom-Json).PSObject.Properties.Name | Sort-Object) | Should -Be @('ios/mobilesafari', 'windows/edge')
    }

    It 'marks learning Failed when the history cannot be read, so it is tried again' {
        Mock Search-CIPPBecSignIn { throw 'Too many requests' }
        Push-AccountMonitorLearn -Item $script:Item

        $script:State.Status | Should -Be 'Failed'
        $script:State.Error | Should -Be 'Too many requests'
        $script:Baselines.Count | Should -Be 0
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' }
    }
}
