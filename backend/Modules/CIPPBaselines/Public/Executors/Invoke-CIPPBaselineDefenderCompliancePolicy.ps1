function Invoke-CIPPBaselineDefenderCompliancePolicy {
    <#
    .SYNOPSIS
        DefenderCompliancePolicy executor: writes the MDE connector settings.
    .DESCRIPTION
        The classic's write: enable the MDE connector first (nothing else can succeed without
        it), then PATCH it with the FULL settings object - the connector endpoint replaces
        state, not merges it. App-only, as the classic wrote it. A connector that reports
        'unresponsive' or 'error' is not provisioned again: settings that differ are still
        written, and the run fails with what to check.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    $ConnectorDown = $Current.partnerState -in 'unresponsive', 'error'
    if (-not $ConnectorDown) {
        $ConnectorStatus = Enable-CIPPMDEConnector -TenantFilter $TenantFilter
        if (-not $ConnectorStatus.Success) {
            throw "Failed to enable the MDE connector: $($ConnectorStatus.ErrorMessage)"
        }
    }

    $ConnectWindows = [bool]$Remediate.connectWindows
    $ConnectMac = [bool]$Remediate.connectMac
    $SettingsObj = @{
        id                                                  = 'fc780465-2017-40d4-a0c5-307022471b92'
        partnerUnresponsivenessThresholdInDays              = 7
        androidEnabled                                      = [bool]$Remediate.connectAndroid
        iosEnabled                                          = [bool]$Remediate.connectIos
        windowsEnabled                                      = $ConnectWindows
        macEnabled                                          = $ConnectMac
        partnerUnsupportedOsVersionBlocked                  = [bool]$Remediate.blockUnsupportedOS
        allowPartnerToCollectIOSApplicationMetadata         = [bool]$Remediate.appSync
        allowPartnerToCollectIOSPersonalApplicationMetadata = [bool]$Remediate.allowPartnerToCollectIosPersonalApplicationMetadata
        androidDeviceBlockedOnMissingPartnerData            = [bool]$Remediate.androidDeviceBlockedOnMissingPartnerData
        iosDeviceBlockedOnMissingPartnerData                = [bool]$Remediate.iosDeviceBlockedOnMissingPartnerData
        windowsDeviceBlockedOnMissingPartnerData            = $(if ($ConnectWindows) { $true } else { [bool]$Remediate.windowsDeviceBlockedOnMissingPartnerData })
        macDeviceBlockedOnMissingPartnerData                = $(if ($ConnectMac) { $true } else { [bool]$Remediate.macDeviceBlockedOnMissingPartnerData })
        androidMobileApplicationManagementEnabled           = [bool]$Remediate.connectAndroidCompliance
        iosMobileApplicationManagementEnabled               = [bool]$Remediate.connectIosCompliance
        windowsMobileApplicationManagementEnabled           = [bool]$Remediate.windowsMobileApplicationManagementEnabled
        allowPartnerToCollectIosCertificateMetadata         = [bool]$Remediate.allowPartnerToCollectIosCertificateMetadata
        allowPartnerToCollectIosPersonalCertificateMetadata = [bool]$Remediate.allowPartnerToCollectIosPersonalCertificateMetadata
        grantMobileThreatDefensePartnerRole                 = [bool]$Remediate.grantMobileThreatDefensePartnerRole
        microsoftDefenderForEndpointAttachEnabled           = [bool]$Remediate.allowMEMEnforceCompliance
    }
    $Body = $SettingsObj | ConvertTo-Json -Compress

    if (-not $ConnectorDown -or $Current.settingsDiffer) {
        # The connector exists by now (enabled above, or it reported a state), so this is always an update
        $null = New-GraphPostRequest -uri 'https://graph.microsoft.com/beta/deviceManagement/mobileThreatDefenseConnectors/fc780465-2017-40d4-a0c5-307022471b92' -tenantid $TenantFilter -type PATCH -body $Body -AsApp $true
        Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message 'Updated the Defender compliance connector settings.' -Sev 'Info'
    }
    if ($ConnectorDown) {
        throw "The Defender connector reports '$($Current.partnerState)', which writing settings cannot fix. Check the Intune connection in the Microsoft Defender portal (Settings > Endpoints > Advanced features)."
    }
}
