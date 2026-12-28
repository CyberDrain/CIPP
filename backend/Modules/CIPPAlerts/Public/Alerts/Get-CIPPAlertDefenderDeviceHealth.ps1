function Get-CIPPAlertDefenderDeviceHealth {
    <#
    .FUNCTIONALITY
        Entrypoint
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [Alias('input')]
        $InputValue,
        $TenantFilter
    )

    $SilentDays = 7
    $RetiredDays = 90
    $Number = 0
    if ([int]::TryParse("$($InputValue.DefenderDeviceSilentDays)", [ref]$Number) -and $Number -gt 0) { $SilentDays = $Number }
    if ([int]::TryParse("$($InputValue.DefenderDeviceRetiredDays)", [ref]$Number) -and $Number -gt 0) { $RetiredDays = $Number }
    if ($RetiredDays -le $SilentDays) { $RetiredDays = $SilentDays * 2 }

    $Reasons = @($InputValue.DefenderDeviceReasons.value).Where({ $_ })
    if ($Reasons.Count -eq 0) { $Reasons = @('Silent', 'SensorUnhealthy', 'AntivirusNotActive', 'SignaturesOutOfDate', 'NotOnboarded') }

    $Labels = @{
        Silent              = 'Silent'
        SensorUnhealthy     = 'Sensor unhealthy'
        AntivirusNotActive  = 'Antivirus not active'
        SignaturesOutOfDate = 'Signatures out of date'
        VersionOutOfDate    = 'Antivirus version out of date'
        NotOnboarded        = 'Not onboarded'
    }
    $SensorStates = @{
        ImpairedCommunication             = 'impaired communication'
        NoSensorData                      = 'no sensor data'
        NoSensorDataImpairedCommunication = 'no sensor data and impaired communication'
    }

    try {
        if (-not (Test-CIPPStandardLicense -StandardName 'DefenderDeviceHealth' -TenantFilter $TenantFilter -Preset DefenderVulnerabilityManagement -SkipLog)) { return }

        $StaleBefore = [datetime]::UtcNow.AddDays(-3)
        $MachineCount = Get-CIPPDbItem -TenantFilter $TenantFilter -Type 'DefenderMachines' -CountsOnly
        $Collected = if ($MachineCount) { ([datetimeoffset]$MachineCount.Timestamp).UtcDateTime }
        if (-not $MachineCount -or $Collected -lt $StaleBefore) {
            $Message = if ($MachineCount) {
                "Devices were not checked: the Defender device data was last synced on $($Collected.ToString('yyyy-MM-dd')). Sync Defender Devices, or check the CIPP logbook for why it stopped."
            } else {
                'Devices were not checked: no Defender device data is stored for this tenant. Defender may not be set up there, or the Defender Devices sync has not run.'
            }
            Write-AlertTrace -cmdletName $MyInvocation.MyCommand -tenantFilter $TenantFilter -Append -data ([PSCustomObject]@{
                    Message = $Message; Device = $null; Reason = 'Not checked'; OperatingSystem = $null; LastSeen = $null; PrimaryUser = $null; Id = 'DefenderDeviceData'; Tenant = $TenantFilter
                })
            return
        }

        $Read = @{ Records = 0 }
        # An unreadable row leaves fewer rows than were counted: such a run closes nothing and calls nothing missing.
        $DefenderIncomplete = $false
        $IntuneIncomplete = $false
        $IntuneUnavailable = $false
        $ByName = @{}
        $OnboardedIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $OnboardedNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $NamesWithoutId = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        if ($MachineCount.DataCount -gt 0) {
            New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'DefenderMachines' -PageSize 1000 -AsDictionary -Fields 'id', 'computerDnsName', 'osPlatform', 'healthStatus', 'onboardingStatus', 'lastSeen', 'aadDeviceId', 'isExcluded', 'avMode', 'avIsSignatureUpToDate', 'avIsEngineUpToDate', 'avIsPlatformUpToDate' | & { process {
                    $Read.Records++
                    if ($_.onboardingStatus -ne 'Onboarded') { return }
                    $Name = if ($_.computerDnsName) { [string]$_.computerDnsName } else { [string]$_.id }
                    $ShortName = $Name.Split('.')[0]
                    $null = $OnboardedNames.Add($ShortName)
                    if ($_.aadDeviceId) { $null = $OnboardedIds.Add($_.aadDeviceId) } else { $null = $NamesWithoutId.Add($ShortName) }
                    $Known = $ByName[$Name]
                    if ($null -eq $Known -or $_.lastSeen -gt $Known.lastSeen) { $ByName[$Name] = $_ }
                } }
            if ($Read.Records -eq 0) { throw 'The stored Defender device data is incomplete. Sync Defender Devices again.' }
            $DefenderIncomplete = $Read.Records -lt $MachineCount.DataCount
        }

        if ($OnboardedNames.Count -eq 0 -and -not $DefenderIncomplete) {
            Write-AlertTrace -cmdletName $MyInvocation.MyCommand -tenantFilter $TenantFilter -data ([PSCustomObject]@{
                    Message = 'Defender is not set up: no device in this tenant is onboarded to Defender for Endpoint.'; Device = $null; Reason = 'Defender not set up'; OperatingSystem = $null; LastSeen = $null; PrimaryUser = $null; Id = 'DefenderNotSetUp'; Tenant = $TenantFilter
                })
            return
        }

        # A reinstall or rename leaves the old Defender record behind: the newest one per name, then per Entra device, counts.
        $NoEntraId = '00000000-0000-0000-0000-000000000000'
        $Devices = @{}
        $RecentNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $SeenSince = $Collected.AddDays(-$SilentDays)
        foreach ($Machine in $ByName.Values) {
            $Seen = $Machine.lastSeen -as [datetime]
            if ($Seen -and $Machine.computerDnsName -and $Seen.ToUniversalTime() -ge $SeenSince) { $null = $RecentNames.Add(([string]$Machine.computerDnsName).Split('.')[0]) }
            $Key = if ($Machine.aadDeviceId -and $Machine.aadDeviceId -ne $NoEntraId) { [string]$Machine.aadDeviceId } else { [string]$Machine.id }
            $Known = $Devices[$Key]
            if ($null -eq $Known -or $Machine.lastSeen -gt $Known.lastSeen) { $Devices[$Key] = $Machine }
        }

        $Computers = [System.Collections.Generic.List[object]]::new()
        $ComputerById = @{}
        $ComputerByName = @{}
        if (($Reasons -contains 'NotOnboarded' -or $Reasons -contains 'Silent') -and (Test-CIPPStandardLicense -StandardName 'DefenderDeviceHealth' -TenantFilter $TenantFilter -Preset Intune -SkipLog)) {
            $ComputerCount = Get-CIPPDbItem -TenantFilter $TenantFilter -Type 'ManagedDevices' -CountsOnly
            if (-not $ComputerCount -or ([datetimeoffset]$ComputerCount.Timestamp).UtcDateTime -lt $StaleBefore) {
                $IntuneUnavailable = $true
            } elseif ($ComputerCount.DataCount -gt 0) {
                $Read.Records = 0
                New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'ManagedDevices' -PageSize 1000 -AsDictionary -Fields 'id', 'deviceName', 'azureADDeviceId', 'operatingSystem', 'deviceType', 'lastSyncDateTime', 'enrolledDateTime', 'userPrincipalName' | & { process {
                        $Read.Records++
                        if ($_.operatingSystem -ne 'Windows' -or $_.deviceType -in 'surfaceHub', 'holoLens') { return }
                        $Synced = $_.lastSyncDateTime -as [datetime]
                        if (-not $Synced -or $Synced.ToUniversalTime() -lt $SeenSince) { return }
                        $Computers.Add($_)
                        if ($_.azureADDeviceId -and $_.azureADDeviceId -ne $NoEntraId) { $ComputerById[[string]$_.azureADDeviceId] = $_ }
                        if ($_.deviceName) { $ComputerByName[[string]$_.deviceName] = $_ }
                    } }
                if ($Read.Records -eq 0) { throw 'The stored Intune device data is incomplete. Sync the managed devices again.' }
                $IntuneIncomplete = $Read.Records -lt $ComputerCount.DataCount
            }
        }

        $InUse = 0
        $ActiveAntivirus = 0
        $OtherAntivirus = [System.Collections.Generic.List[object]]::new()
        $AlertData = @(
            foreach ($Machine in $Devices.Values) {
                $Name = if ($Machine.computerDnsName) { [string]$Machine.computerDnsName } else { [string]$Machine.id }
                $Computer = if ($Machine.aadDeviceId) { $ComputerById[[string]$Machine.aadDeviceId] }
                if (-not $Computer) { $Computer = $ComputerByName[$Name.Split('.')[0]] }
                $Seen = $Machine.lastSeen -as [datetime]
                $Age = if ($Seen) { [Math]::Floor(($Collected - $Seen.ToUniversalTime()).TotalDays) }
                if ($Age -gt $RetiredDays -and -not $Computer) { continue }
                $InUse++
                if ($Machine.isExcluded -eq $true) { continue }

                $Problems = [ordered]@{}
                if ($Age -gt $SilentDays) {
                    # The other fields of a silent device are as old as its last report.
                    if ($Reasons -contains 'Silent') {
                        $StillInIntune = if ($Computer) { ' It is still syncing with Intune.' }
                        $Problems['Silent'] = "$Name has not reported to Defender for $Age days.$StillInIntune"
                    }
                } else {
                    if ($Machine.avMode -eq 'Active') { $ActiveAntivirus++ }
                    if ($Reasons -contains 'SensorUnhealthy' -and $Machine.healthStatus -and $SensorStates.ContainsKey([string]$Machine.healthStatus)) {
                        $Problems['SensorUnhealthy'] = "The Defender sensor on $Name is unhealthy: $($SensorStates[[string]$Machine.healthStatus])."
                    }
                    if ($Reasons -contains 'AntivirusNotActive' -and $Machine.avMode -in 'Disabled', 'Passive', 'EDR Blocked', 'Passive Audit') {
                        $Problems['AntivirusNotActive'] = "Microsoft Defender Antivirus is not the active antivirus on $Name (mode: $($Machine.avMode))."
                    }
                    if ($Reasons -contains 'SignaturesOutOfDate' -and "$($Machine.avIsSignatureUpToDate)" -eq 'False') {
                        $Problems['SignaturesOutOfDate'] = "Antivirus signatures on $Name are out of date."
                    }
                    if ($Reasons -contains 'VersionOutOfDate' -and ("$($Machine.avIsEngineUpToDate)" -eq 'False' -or "$($Machine.avIsPlatformUpToDate)" -eq 'False')) {
                        $Problems['VersionOutOfDate'] = "The antivirus engine or platform on $Name is behind the latest release."
                    }
                }
                foreach ($Problem in $Problems.Keys) {
                    $Finding = [PSCustomObject]@{
                        Message         = $Problems[$Problem]
                        Device          = $Name
                        Reason          = $Labels[$Problem]
                        OperatingSystem = $Machine.osPlatform
                        LastSeen        = $Machine.lastSeen
                        PrimaryUser     = $Computer.userPrincipalName
                        Id              = "$Name|$Problem"
                        Tenant          = $TenantFilter
                    }
                    if ($Problem -eq 'AntivirusNotActive') { $OtherAntivirus.Add($Finding) } else { $Finding }
                }
            }

            # A tenant that runs another antivirus everywhere gets one line, not one per device.
            if ($ActiveAntivirus -eq 0 -and $OtherAntivirus.Count -gt 1) {
                [PSCustomObject]@{
                    Message = "Microsoft Defender Antivirus is not the active antivirus on any device that reports to Defender ($($OtherAntivirus.Count) devices). Another antivirus is probably in use."; Device = $null; Reason = $Labels['AntivirusNotActive']; OperatingSystem = $null; LastSeen = $null; PrimaryUser = $null; Id = 'AntivirusNotActive'; Tenant = $TenantFilter
                }
            } else {
                $OtherAntivirus
            }

            if ($DefenderIncomplete) {
                [PSCustomObject]@{
                    Message = 'Some devices were not checked: the stored Defender device data is incomplete. Sync Defender Devices again.'; Device = $null; Reason = 'Not checked'; OperatingSystem = $null; LastSeen = $null; PrimaryUser = $null; Id = 'DefenderDeviceData'; Tenant = $TenantFilter
                }
            } elseif ($InUse -eq 0) {
                [PSCustomObject]@{
                    Message = "Defender is not in use: no onboarded device has reported to Defender in the last $RetiredDays days."; Device = $null; Reason = 'Defender not set up'; OperatingSystem = $null; LastSeen = $null; PrimaryUser = $null; Id = 'DefenderNotSetUp'; Tenant = $TenantFilter
                }
            } elseif ($Reasons -contains 'NotOnboarded') {
                # Devices enrolled in the last two days may not have reported to Defender yet.
                $EnrolledBefore = $Collected.AddDays(-2)
                foreach ($Computer in $Computers) {
                    $EntraId = [string]$Computer.azureADDeviceId
                    $Name = [string]$Computer.deviceName
                    if ($EntraId -and $EntraId -ne $NoEntraId) {
                        # A computer that was enrolled again has a new Entra id, while Defender keeps the old one.
                        if ($OnboardedIds.Contains($EntraId) -or $NamesWithoutId.Contains($Name) -or $RecentNames.Contains($Name)) { continue }
                    } elseif ($OnboardedNames.Contains($Name)) { continue }
                    $Enrolled = $Computer.enrolledDateTime -as [datetime]
                    if ($Enrolled -and $Enrolled.ToUniversalTime() -gt $EnrolledBefore) { continue }
                    [PSCustomObject]@{
                        Message         = "$Name is managed by Intune and still syncing, but is not onboarded to Defender."
                        Device          = $Name
                        Reason          = $Labels['NotOnboarded']
                        OperatingSystem = $Computer.operatingSystem
                        LastSeen        = $Computer.lastSyncDateTime
                        PrimaryUser     = $Computer.userPrincipalName
                        Id              = "$Name|NotOnboarded|$EntraId"
                        Tenant          = $TenantFilter
                    }
                }
            }

            if ($IntuneUnavailable -and $Reasons -contains 'NotOnboarded') {
                [PSCustomObject]@{
                    Message = 'Computers missing from Defender were not checked: the Intune device data is old or not stored.'; Device = $null; Reason = 'Not checked'; OperatingSystem = $null; LastSeen = $null; PrimaryUser = $null; Id = 'IntuneDeviceData'; Tenant = $TenantFilter
                }
            }
        )

        # -Append resolves nothing by absence, so a run that could not read everything keeps what is open.
        Write-AlertTrace -cmdletName $MyInvocation.MyCommand -tenantFilter $TenantFilter -data @($AlertData | Sort-Object -Property Device, Reason) -Append:($DefenderIncomplete -or $IntuneIncomplete -or $IntuneUnavailable)
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -API 'Alerts' -tenant $TenantFilter -message "Failed to check Defender devices for $($TenantFilter): $($ErrorMessage.NormalizedError)" -sev Error -LogData $ErrorMessage
    }
}
