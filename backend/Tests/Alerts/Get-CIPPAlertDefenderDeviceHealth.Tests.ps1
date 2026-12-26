BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    Add-Type -Path (Join-Path $RepoRoot 'Shared/CIPPSharp/bin/CIPPSharp.dll') -ErrorAction SilentlyContinue

    function Test-CIPPStandardLicense { param($StandardName, $TenantFilter, $Preset, [switch]$SkipLog) }
    function Get-CIPPDbItem { param($TenantFilter, $Type, [switch]$CountsOnly) }
    function New-CIPPDbRequest { param($TenantFilter, $Type, $Fields, [switch]$AsDictionary, $PageSize) }
    function Write-AlertTrace { param($cmdletName, $tenantFilter, $data, [switch]$Append) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = $Exception.Exception.Message } }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GraphHelper/Get-AlertContentHash.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPAlerts/Public/Alerts/Get-CIPPAlertDefenderDeviceHealth.ps1')

    function Get-DaysAgo ($Days) { $script:Collected.AddDays(-$Days).ToString('o') }

    function New-Machine ($Name, $EntraId, $SeenDaysAgo = 0, $Health = 'Active', $Mode = 'Active', $Signatures = 'True', $Engine = 'True', $Platform = 'True', $Onboarding = 'Onboarded', $Excluded = $false, $Id) {
        [pscustomobject]@{
            id = $Id ?? "id-$Name-$SeenDaysAgo"; computerDnsName = $Name; osPlatform = 'Windows11'; healthStatus = $Health; onboardingStatus = $Onboarding
            lastSeen = if ($null -ne $SeenDaysAgo) { Get-DaysAgo $SeenDaysAgo }; aadDeviceId = $EntraId; isExcluded = $Excluded
            avMode = $Mode; avIsSignatureUpToDate = $Signatures; avIsEngineUpToDate = $Engine; avIsPlatformUpToDate = $Platform
        }
    }

    function New-Computer ($Name, $EntraId = "entra-$Name", $SyncedDaysAgo = 0, $EnrolledDaysAgo = 100, $System = 'Windows', $DeviceType = 'desktop') {
        [pscustomobject]@{
            id = "intune-$Name-$EntraId"; deviceName = $Name; azureADDeviceId = $EntraId; operatingSystem = $System; deviceType = $DeviceType
            lastSyncDateTime = Get-DaysAgo $SyncedDaysAgo; enrolledDateTime = Get-DaysAgo $EnrolledDaysAgo; userPrincipalName = "user-$Name@contoso.com"
        }
    }

    function Invoke-Alert ($InputValue) {
        $script:Traces.Clear()
        Get-CIPPAlertDefenderDeviceHealth -TenantFilter 'contoso.com' -InputValue $InputValue
    }

    function Get-Data { @($script:Traces[0].Data) }
    function Get-Finding { @(Get-Data | ForEach-Object { "$($_.Device)|$($_.Reason)" }) | Sort-Object }
    function New-ReasonInput ([string[]]$Reasons) {
        [pscustomobject]@{ DefenderDeviceReasons = @(foreach ($Reason in $Reasons) { [pscustomobject]@{ label = $Reason; value = $Reason } }) }
    }
}

Describe 'Get-CIPPAlertDefenderDeviceHealth' {
    BeforeEach {
        $script:Collected = [datetime]::UtcNow.AddHours(-1)
        $script:Machines = @()
        $script:Computers = @()
        $script:MachineCount = $null
        $script:ComputerCount = $null
        $script:Traces = [System.Collections.Generic.List[object]]::new()

        Mock Test-CIPPStandardLicense { $true }
        Mock Write-LogMessage {}
        Mock Write-AlertTrace { $script:Traces.Add([pscustomobject]@{ Data = $data; Append = [bool]$Append }) }
        Mock Get-CIPPDbItem {
            $Count = if ($Type -eq 'DefenderMachines') { $script:MachineCount } else { $script:ComputerCount }
            if ($Count -eq 'none') { return }
            $Rows = if ($Type -eq 'DefenderMachines') { $script:Machines } else { $script:Computers }
            [pscustomobject]@{
                RowKey    = "$Type-Count"
                DataCount = $Count.DataCount ?? @($Rows).Count
                Timestamp = [datetimeoffset]($Count.Timestamp ?? $script:Collected)
            }
        }
        Mock New-CIPPDbRequest {
            $Rows = if ($Type -eq 'DefenderMachines') { $script:Machines } else { $script:Computers }
            foreach ($Row in $Rows) {
                $Json = ConvertTo-Json -InputObject $Row -Compress
                [CIPP.CippJson]::ConvertFromJsonToDictionary($Json, [string[]]$Fields)
            }
        }
    }

    It 'reports the reason for each device that needs attention' {
        $script:Machines = @(
            New-Machine 'fine' 'entra-fine'
            New-Machine 'silent' 'entra-silent' -SeenDaysAgo 20
            New-Machine 'sensor' 'entra-sensor' -Health 'ImpairedCommunication'
            New-Machine 'passive' 'entra-passive' -Mode 'Passive'
            New-Machine 'off' 'entra-off' -Mode 'Disabled'
            New-Machine 'blockmode' 'entra-blockmode' -Mode 'EDR Blocked'
            New-Machine 'stale' 'entra-stale' -Signatures 'False'
        )
        $script:Computers = @(New-Computer 'fine'; New-Computer 'unprotected')
        Invoke-Alert
        Get-Finding | Should -Be @(
            'blockmode|Antivirus not active', 'off|Antivirus not active', 'passive|Antivirus not active', 'sensor|Sensor unhealthy'
            'silent|Silent', 'stale|Signatures out of date', 'unprotected|Not onboarded'
        )
        $script:Traces.Count | Should -Be 1
        $script:Traces[0].Append | Should -BeFalse
        (Get-Data).Where({ $_.Device -eq 'silent' }).Message | Should -Be 'silent has not reported to Defender for 20 days.'
        (Get-Data).Where({ $_.Device -eq 'unprotected' }).PrimaryUser | Should -Be 'user-unprotected@contoso.com'
    }

    It 'names the unhealthy sensor state <State>' -ForEach @(
        @{ State = 'ImpairedCommunication'; Text = 'impaired communication' }
        @{ State = 'NoSensorData'; Text = 'no sensor data' }
        @{ State = 'NoSensorDataImpairedCommunication'; Text = 'no sensor data and impaired communication' }
    ) {
        $script:Machines = @(New-Machine 'pc' -Health $State)
        Invoke-Alert
        (Get-Data).Message | Should -Be "The Defender sensor on pc is unhealthy: $Text."
    }

    It 'gives one line, not one per device, when another antivirus runs on every device' {
        $script:Machines = @(
            New-Machine 'pc-1' 'entra-pc-1' -Mode 'EDR Blocked'
            New-Machine 'pc-2' 'entra-pc-2' -Mode 'Passive'
            New-Machine 'pc-3' 'entra-pc-3' -Mode $null
            New-Machine 'pc-old' 'entra-pc-old' -SeenDaysAgo 20
        )

        Invoke-Alert

        Get-Finding | Should -Be @('|Antivirus not active', 'pc-old|Silent')
        (Get-Data).Where({ $_.Reason -eq 'Antivirus not active' }).Message | Should -BeLike '*(2 devices)*'
    }

    It 'names each device once Defender is the active antivirus on one of them' {
        $script:Machines = @(
            New-Machine 'pc-1' 'entra-pc-1' -Mode 'EDR Blocked'
            New-Machine 'pc-2' 'entra-pc-2' -Mode 'Passive'
            New-Machine 'pc-3' 'entra-pc-3' -Mode 'Active'
        )

        Invoke-Alert

        Get-Finding | Should -Be @('pc-1|Antivirus not active', 'pc-2|Antivirus not active')
    }

    It 'never reports a value Defender did not supply' {
        $script:Machines = @(
            New-Machine 'unknown' -Health 'Unknown' -Mode 'Other' -Signatures 'Unknown' -Engine 'Unknown' -Platform 'Unknown'
            New-Machine 'nodata' -Health $null -Mode $null -Signatures $null -Engine $null -Platform $null -SeenDaysAgo $null
        )
        Invoke-Alert (New-ReasonInput 'Silent', 'SensorUnhealthy', 'AntivirusNotActive', 'SignaturesOutOfDate', 'VersionOutOfDate')
        Get-Data | Should -BeNullOrEmpty
        $script:Traces.Count | Should -Be 1
    }

    It 'leaves engine and platform versions out unless they are chosen' {
        $script:Machines = @(New-Machine 'engine' -Engine 'False'; New-Machine 'platform' -Platform 'False')
        Invoke-Alert
        Get-Data | Should -BeNullOrEmpty
        Invoke-Alert (New-ReasonInput 'VersionOutOfDate')
        Get-Finding | Should -Be @('engine|Antivirus version out of date', 'platform|Antivirus version out of date')
    }

    It 'reports only the chosen reasons and skips the Intune read they do not need' {
        $script:Machines = @(New-Machine 'silent' -SeenDaysAgo 20; New-Machine 'passive' -Mode 'Passive')
        $script:Computers = @(New-Computer 'unprotected')
        Invoke-Alert (New-ReasonInput 'AntivirusNotActive')
        Get-Finding | Should -Be 'passive|Antivirus not active'
        Should -Invoke New-CIPPDbRequest -Times 0 -Exactly -ParameterFilter { $Type -eq 'ManagedDevices' }
    }

    It 'counts silent days from 7 by default, or the chosen number' {
        $script:Machines = @(New-Machine 'week' -SeenDaysAgo 7.5; New-Machine 'longer' -SeenDaysAgo 8.5; New-Machine 'month' -SeenDaysAgo 31)
        Invoke-Alert
        Get-Finding | Should -Be @('longer|Silent', 'month|Silent')
        Invoke-Alert ([pscustomobject]@{ DefenderDeviceSilentDays = '30' })
        Get-Finding | Should -Be 'month|Silent'
    }

    It 'measures silence against the time the data was collected, not now' {
        $script:Collected = [datetime]::UtcNow.AddDays(-2.5)
        $script:Machines = @(New-Machine 'pc' -SeenDaysAgo 6)
        Invoke-Alert
        Get-Data | Should -BeNullOrEmpty
    }

    It 'treats a long silent device as retired unless Intune still sees it' {
        $script:Machines = @(
            New-Machine 'retired' 'entra-retired' -SeenDaysAgo 120 -Mode 'Passive'
            New-Machine 'recent' 'entra-recent' -SeenDaysAgo 80
            New-Machine 'alive' 'entra-alive' -SeenDaysAgo 120
        )
        $script:Computers = @(New-Computer 'alive')
        Invoke-Alert
        Get-Finding | Should -Be @('alive|Silent', 'recent|Silent')
        (Get-Data).Where({ $_.Device -eq 'alive' }).Message | Should -BeLike '*120 days. It is still syncing with Intune.'
        Invoke-Alert ([pscustomobject]@{ DefenderDeviceRetiredDays = 150 })
        Get-Finding | Should -Be @('alive|Silent', 'recent|Silent', 'retired|Silent')
        # An upper bound below the silent days would hide every silent device.
        Invoke-Alert ([pscustomobject]@{ DefenderDeviceSilentDays = 100 })
        Get-Finding | Should -Be @('alive|Silent', 'retired|Silent')
    }

    It 'leaves out a device excluded in Defender and does not call it missing' {
        $script:Machines = @(New-Machine 'excluded' 'entra-excluded' -SeenDaysAgo 20 -Excluded $true; New-Machine 'fine' 'entra-fine')
        $script:Computers = @(New-Computer 'excluded'; New-Computer 'fine')
        Invoke-Alert
        Get-Data | Should -BeNullOrEmpty
    }

    It 'gives one line, not one per computer, when nothing is onboarded to Defender (<Name>)' -ForEach @(
        @{ Name = 'no records'; Records = 0 }
        @{ Name = 'only discovered devices'; Records = 3 }
    ) {
        $script:Machines = @(for ($i = 0; $i -lt $Records; $i++) { New-Machine "found$i" -Onboarding 'CanBeOnboarded' })
        $script:Computers = @(for ($i = 0; $i -lt 20; $i++) { New-Computer "pc$i" })
        Invoke-Alert
        @(Get-Data).Count | Should -Be 1
        (Get-Data).Id | Should -Be 'DefenderNotSetUp'
        (Get-Data).Message | Should -BeLike 'Defender is not set up*'
        $script:Traces[0].Append | Should -BeFalse
    }

    It 'gives one line when every onboarded record is long retired, such as an old trial' {
        $script:Machines = @(New-Machine 'trial' 'entra-trial' -SeenDaysAgo 120)
        $script:Computers = @(for ($i = 0; $i -lt 20; $i++) { New-Computer "pc$i" })
        Invoke-Alert
        @(Get-Data).Count | Should -Be 1
        (Get-Data).Id | Should -Be 'DefenderNotSetUp'
        (Get-Data).Message | Should -BeLike '*in the last 90 days.'
    }

    It 'says devices were not checked, and resolves nothing, when Defender data was never stored' {
        $script:MachineCount = 'none'
        $script:Computers = @(New-Computer 'pc')
        Invoke-Alert
        @(Get-Data).Count | Should -Be 1
        (Get-Data).Message | Should -BeLike '*no Defender device data is stored*'
        $script:Traces[0].Append | Should -BeTrue
        Should -Invoke New-CIPPDbRequest -Times 0 -Exactly
    }

    It 'says devices were not checked, and resolves nothing, when Defender data is old' {
        $script:Collected = [datetime]::UtcNow.AddDays(-4)
        $script:Machines = @(New-Machine 'pc' -SeenDaysAgo 20)
        Invoke-Alert
        @(Get-Data).Count | Should -Be 1
        (Get-Data).Message | Should -BeLike "*last synced on $($script:Collected.ToString('yyyy-MM-dd'))*"
        (Get-Data).Id | Should -Be 'DefenderDeviceData'
        $script:Traces[0].Append | Should -BeTrue
        Should -Invoke New-CIPPDbRequest -Times 0 -Exactly
    }

    It 'records nothing and logs when <Name>' -ForEach @(
        @{ Name = 'the stored Defender rows are gone'; Broken = 'rows' }
        @{ Name = 'the read fails'; Broken = 'read' }
        @{ Name = 'the stored Intune rows are gone'; Broken = 'intune' }
    ) {
        $script:Machines = @(New-Machine 'pc' -SeenDaysAgo 20)
        if ($Broken -eq 'rows') { $script:Machines = @(); $script:MachineCount = @{ DataCount = 5 } }
        if ($Broken -eq 'read') { Mock New-CIPPDbRequest { throw 'Table storage is unavailable' } }
        if ($Broken -eq 'intune') { $script:ComputerCount = @{ DataCount = 5 } }
        Invoke-Alert
        $script:Traces.Count | Should -Be 0
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
    }

    It 'checks what it read, calls nothing missing, resolves nothing and says so when Defender rows could not be read' {
        $script:Machines = @(New-Machine 'silent' 'entra-silent' -SeenDaysAgo 20; New-Machine 'pc' 'entra-pc')
        $script:Computers = @(New-Computer 'pc'; New-Computer 'its-defender-row-was-not-read')
        $script:MachineCount = @{ DataCount = 3 }

        Invoke-Alert (New-ReasonInput 'Silent', 'NotOnboarded')

        Get-Finding | Should -Be @('|Not checked', 'silent|Silent')
        $script:Traces[0].Append | Should -BeTrue
    }

    It 'does not call Defender unused when <Name> and rows could not be read' -ForEach @(
        @{ Name = 'no onboarded record was read'; Machine = @{ Onboarding = 'CanBeOnboarded' } }
        @{ Name = 'only a retired record was read'; Machine = @{ SeenDaysAgo = 400 } }
    ) {
        $script:Machines = @(New-Machine 'pc' 'entra-pc' @Machine)
        $script:MachineCount = @{ DataCount = 2 }

        Invoke-Alert

        Get-Finding | Should -Be @('|Not checked')
        $script:Traces[0].Append | Should -BeTrue
    }

    It 'still reports what is missing, but resolves nothing, when Intune rows could not be read' {
        $script:Machines = @(New-Machine 'pc' 'entra-pc')
        $script:Computers = @(New-Computer 'pc'; New-Computer 'missing')
        $script:ComputerCount = @{ DataCount = 3 }

        Invoke-Alert

        Get-Finding | Should -Be @('missing|Not onboarded')
        $script:Traces[0].Append | Should -BeTrue
    }

    It 'lists the findings by device' {
        $script:Machines = @('pc-c', 'pc-a', 'pc-d', 'pc-b' | ForEach-Object { New-Machine $_ "entra-$_" -SeenDaysAgo 20 })

        Invoke-Alert

        (Get-Data).Device | Should -Be @('pc-a', 'pc-b', 'pc-c', 'pc-d')
    }

    It 'resolves by absence when every counted row was read' {
        $script:Machines = @(New-Machine 'pc' 'entra-pc')
        $script:Computers = @(New-Computer 'pc')

        Invoke-Alert

        $script:Traces[0].Append | Should -BeFalse
    }

    It 'keeps the retirement limit that was chosen when it is longer than the silent days' {
        $script:Machines = @(New-Machine 'gone' 'entra-gone' -SeenDaysAgo 11; New-Machine 'quiet' 'entra-quiet' -SeenDaysAgo 9; New-Machine 'pc' 'entra-pc')

        Invoke-Alert ([pscustomobject]@{ DefenderDeviceSilentDays = 7; DefenderDeviceRetiredDays = 10 })

        Get-Finding | Should -Be @('quiet|Silent')
    }

    It 'does not retire a silent computer that Intune still sees under the same name, <Name>' -ForEach @(
        @{ Name = 'without an Entra id'; EntraId = '00000000-0000-0000-0000-000000000000' }
        @{ Name = 'enrolled again with a new one'; EntraId = 'entra-new' }
    ) {
        $script:Machines = @(New-Machine 'pc.contoso.com' 'entra-old' -SeenDaysAgo 120; New-Machine 'other' 'entra-other')
        $script:Computers = @(New-Computer 'PC' $EntraId)

        Invoke-Alert (New-ReasonInput 'Silent')

        Get-Finding | Should -Be @('pc.contoso.com|Silent')
    }

    It 'does nothing for a tenant without a Defender licence that CIPP collects' {
        Mock Test-CIPPStandardLicense { $Preset -ne 'DefenderVulnerabilityManagement' }
        $script:Computers = @(New-Computer 'pc')
        Invoke-Alert
        $script:Traces.Count | Should -Be 0
        Should -Invoke Get-CIPPDbItem -Times 0 -Exactly
    }

    It 'keeps Defender findings, resolves nothing and says so when Intune data is <Name>' -ForEach @(
        @{ Name = 'never stored'; Count = 'none' }
        @{ Name = 'old'; Count = 'old' }
    ) {
        $script:Machines = @(New-Machine 'silent' -SeenDaysAgo 20)
        $script:Computers = @(New-Computer 'unprotected')
        $script:ComputerCount = if ($Count -eq 'old') { @{ Timestamp = [datetime]::UtcNow.AddDays(-4) } } else { 'none' }
        Invoke-Alert
        Get-Finding | Should -Be @('|Not checked', 'silent|Silent')
        $script:Traces[0].Append | Should -BeTrue
    }

    It 'skips the Intune check without comment for a tenant without Intune' {
        Mock Test-CIPPStandardLicense { $Preset -ne 'Intune' }
        $script:Machines = @(New-Machine 'silent' -SeenDaysAgo 20)
        $script:Computers = @(New-Computer 'unprotected')
        Invoke-Alert
        Get-Finding | Should -Be 'silent|Silent'
        $script:Traces[0].Append | Should -BeFalse
    }

    It 'ignores leftover rows when Intune has no devices' {
        $script:Machines = @(New-Machine 'fine')
        $script:Computers = @(New-Computer 'gone')
        $script:ComputerCount = @{ DataCount = 0 }
        Invoke-Alert
        Get-Data | Should -BeNullOrEmpty
    }

    It 'judges only the newest record of a device that was <Name>' -ForEach @(
        @{ Name = 'reinstalled under the same name'; OldName = 'pc'; NewName = 'PC'; OldId = 'entra-old'; NewId = 'entra-new' }
        @{ Name = 'reinstalled as a server with no Entra id'; OldName = 'srv.contoso.com'; NewName = 'srv.contoso.com'; OldId = $null; NewId = $null }
        @{ Name = 'renamed'; OldName = 'old-name'; NewName = 'new-name'; OldId = 'entra-pc'; NewId = 'entra-pc' }
    ) {
        $Old = New-Machine $OldName $OldId -SeenDaysAgo 30 -Id 'old'
        $New = New-Machine $NewName $NewId -Id 'new'
        foreach ($Order in @($Old, $New), @($New, $Old)) {
            $script:Machines = $Order
            Invoke-Alert
            Get-Data | Should -BeNullOrEmpty
        }
    }

    It 'reports the newest record when that one has the problem' {
        $script:Machines = @(New-Machine 'pc' -SeenDaysAgo 30 -Id 'old'; New-Machine 'pc' -Mode 'Passive' -Id 'new')
        Invoke-Alert
        Get-Finding | Should -Be 'pc|Antivirus not active'
    }

    It 'checks a server that is not in Intune' {
        $script:Machines = @(New-Machine 'srv.contoso.com' -SeenDaysAgo 20)
        $script:Computers = @(New-Computer 'pc' -SyncedDaysAgo 30)
        Invoke-Alert
        Get-Finding | Should -Be 'srv.contoso.com|Silent'
    }

    It 'matches Intune computers to Defender by Entra id, then by name where an id is missing' {
        $script:Machines = @(
            New-Machine 'renamed-in-defender' 'ENTRA-ID-MATCH'
            New-Machine 'noid.contoso.com'
            New-Machine 'intune-has-no-id' 'entra-something'
            New-Machine 'enrolled-again.contoso.com' 'entra-before' -SeenDaysAgo 3
            New-Machine 'wiped' 'entra-wiped-before' -SeenDaysAgo 20
            New-Machine 'discovered' 'entra-discovered' -Onboarding 'CanBeOnboarded'
        )
        $script:Computers = @(
            New-Computer 'id-match' 'entra-id-match'
            New-Computer 'NOID' 'entra-noid'
            New-Computer 'intune-has-no-id' '00000000-0000-0000-0000-000000000000'
            New-Computer 'ENROLLED-AGAIN' 'entra-after' -EnrolledDaysAgo 3
            New-Computer 'wiped' 'entra-wiped-after' -EnrolledDaysAgo 19
            New-Computer 'discovered' 'entra-discovered'
        )
        Invoke-Alert
        Get-Finding | Should -Be @('discovered|Not onboarded', 'wiped|Not onboarded', 'wiped|Silent')
    }

    It 'calls a computer missing only when it is a Windows computer that synced lately and is not new' {
        $script:Machines = @(New-Machine 'fine' 'entra-fine')
        $script:Computers = @(
            New-Computer 'missing'
            New-Computer 'quiet' -SyncedDaysAgo 8
            New-Computer 'new' -EnrolledDaysAgo 1
            New-Computer 'phone' -System 'iOS'
            New-Computer 'hub' -DeviceType 'surfaceHub'
            New-Computer 'headset' -DeviceType 'holoLens'
        )
        Invoke-Alert
        Get-Finding | Should -Be 'missing|Not onboarded'
    }

    It 'reads each cache once however many devices there are' {
        $script:Machines = @(for ($i = 0; $i -lt 50; $i++) { New-Machine "pc$i" "entra-pc$i" -SeenDaysAgo 20 })
        $script:Computers = @(for ($i = 0; $i -lt 50; $i++) { New-Computer "new$i" })
        Invoke-Alert
        @(Get-Data).Count | Should -Be 100
        Should -Invoke New-CIPPDbRequest -Times 2 -Exactly
        Should -Invoke Get-CIPPDbItem -Times 2 -Exactly
        $script:Traces.Count | Should -Be 1
    }

    It 'keeps the same identity from one run to the next, so a finding is not sent again' {
        $script:Machines = @(New-Machine 'pc' 'entra-pc' -SeenDaysAgo 20 -Id 'first')
        $script:Computers = @(New-Computer 'unprotected')
        Invoke-Alert
        $First = @(Get-Data | ForEach-Object { (Get-AlertContentHash -AlertItem $_).ContentHash })

        $script:Collected = [datetime]::UtcNow
        $script:Machines = @(New-Machine 'pc' 'entra-pc' -SeenDaysAgo 25 -Id 'second')
        $script:Computers = @(New-Computer 'unprotected')
        Invoke-Alert
        @(Get-Data | ForEach-Object { (Get-AlertContentHash -AlertItem $_).ContentHash }) | Should -Be $First
        $First.Count | Should -Be 2
        (Get-Data).ForEach({ (Get-AlertContentHash -AlertItem $_).KeyField }) | Should -Be @('Id', 'Id')
    }

    It 'gives every row the same columns, so the email table drops none' {
        $script:Machines = @(New-Machine 'silent' -SeenDaysAgo 20)
        $script:Computers = @(New-Computer 'unprotected')
        Invoke-Alert
        $Columns = @(Get-Data | ForEach-Object { $_.PSObject.Properties.Name -join ',' }) | Select-Object -Unique
        $Columns | Should -Be 'Message,Device,Reason,OperatingSystem,LastSeen,PrimaryUser,Id,Tenant'
        $script:ComputerCount = 'none'
        Invoke-Alert
        @(Get-Data | ForEach-Object { $_.PSObject.Properties.Name -join ',' }) | Select-Object -Unique | Should -Be $Columns
    }

    It 'offers the reasons it knows in the alert form, with the same ones preselected' {
        $Entry = (Get-Content (Join-Path $RepoRoot '../frontend/src/data/alerts.json') -Raw | ConvertFrom-Json).Where({ $_.name -eq 'DefenderDeviceHealth' })
        $Entry.Count | Should -Be 1
        $Entry.inputs.inputName | Should -Be @('DefenderDeviceReasons', 'DefenderDeviceSilentDays', 'DefenderDeviceRetiredDays')
        $Entry.inputs[0].options.value | Should -Be @('Silent', 'SensorUnhealthy', 'AntivirusNotActive', 'SignaturesOutOfDate', 'VersionOutOfDate', 'NotOnboarded')
        $Entry.inputs[0].defaultValue.value | Should -Be @('Silent', 'SensorUnhealthy', 'AntivirusNotActive', 'SignaturesOutOfDate', 'NotOnboarded')
    }
}
