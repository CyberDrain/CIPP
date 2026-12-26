function Get-CIPPBaselineDefenderCompliancePolicyState {
    <#
    .SYNOPSIS
        Prepare hook for DefenderCompliancePolicy: the MDE mobile threat defense connector.
    .DESCRIPTION
        Reads the connector from the MDEOnboarding cache. A tenant with no connector grades every
        surface false; a cache that holds no answer (never collected, or a failed read) gives no
        current value. partnerState grades the connection itself: Microsoft calls 'available'
        (set up, no platform switched on) and 'enabled' working. Two rules are load-bearing:
        connecting Windows forces the Windows partner-data block on, connecting macOS forces the
        macOS partner-data block on (Microsoft enforces both server-side).
        microsoftDefenderForEndpointAttachEnabled follows the AllowMEMEnforceCompliance switch
        like any other surface.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $ConnectorState = @(New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'MDEOnboarding') | Select-Object -First 1
    $ReadFailed = -not $ConnectorState -or ($ConnectorState.partnerState -eq 'unavailable' -and -not $ConnectorState.id)

    $V = $Item.Variables
    $Keys = @(
        'androidEnabled', 'iosEnabled', 'windowsEnabled', 'macEnabled', 'partnerUnsupportedOsVersionBlocked'
        'allowPartnerToCollectIOSApplicationMetadata', 'allowPartnerToCollectIOSPersonalApplicationMetadata'
        'androidDeviceBlockedOnMissingPartnerData', 'iosDeviceBlockedOnMissingPartnerData'
        'windowsDeviceBlockedOnMissingPartnerData', 'macDeviceBlockedOnMissingPartnerData'
        'androidMobileApplicationManagementEnabled', 'iosMobileApplicationManagementEnabled'
        'windowsMobileApplicationManagementEnabled', 'allowPartnerToCollectIosCertificateMetadata'
        'allowPartnerToCollectIosPersonalCertificateMetadata', 'grantMobileThreatDefensePartnerRole'
        'microsoftDefenderForEndpointAttachEnabled'
    )
    $Expected = [PSCustomObject]@{
        androidEnabled                                      = [bool]$V.ConnectAndroid
        iosEnabled                                          = [bool]$V.ConnectIos
        windowsEnabled                                      = [bool]$V.ConnectWindows
        macEnabled                                          = [bool]$V.ConnectMac
        partnerUnsupportedOsVersionBlocked                  = [bool]$V.BlockunsupportedOS
        allowPartnerToCollectIOSApplicationMetadata         = [bool]$V.appSync
        allowPartnerToCollectIOSPersonalApplicationMetadata = [bool]$V.allowPartnerToCollectIosPersonalApplicationMetadata
        androidDeviceBlockedOnMissingPartnerData            = [bool]$V.androidDeviceBlockedOnMissingPartnerData
        iosDeviceBlockedOnMissingPartnerData                = [bool]$V.iosDeviceBlockedOnMissingPartnerData
        windowsDeviceBlockedOnMissingPartnerData            = $(if ([bool]$V.ConnectWindows) { $true } else { [bool]$V.windowsDeviceBlockedOnMissingPartnerData })
        macDeviceBlockedOnMissingPartnerData                = $(if ([bool]$V.ConnectMac) { $true } else { [bool]$V.macDeviceBlockedOnMissingPartnerData })
        androidMobileApplicationManagementEnabled           = [bool]$V.ConnectAndroidCompliance
        iosMobileApplicationManagementEnabled               = [bool]$V.ConnectIosCompliance
        windowsMobileApplicationManagementEnabled           = [bool]$V.windowsMobileApplicationManagementEnabled
        allowPartnerToCollectIosCertificateMetadata         = [bool]$V.allowPartnerToCollectIosCertificateMetadata
        allowPartnerToCollectIosPersonalCertificateMetadata = [bool]$V.allowPartnerToCollectIosPersonalCertificateMetadata
        grantMobileThreatDefensePartnerRole                 = [bool]$V.grantMobileThreatDefensePartnerRole
        microsoftDefenderForEndpointAttachEnabled           = [bool]$V.AllowMEMEnforceCompliance
    }
    $Current = [PSCustomObject]@{}
    foreach ($Key in $Keys) {
        $Current.PSObject.Properties.Remove($Key); $Current.PSObject.Properties.Add([psnoteproperty]::new($Key, ([bool]$ConnectorState.$Key)))
    }
    # Graded so a missing connector is created even when every switch is off.
    $Expected.PSObject.Properties.Remove('connectorExists'); $Expected.PSObject.Properties.Add([psnoteproperty]::new('connectorExists', $true))
    $Current.PSObject.Properties.Remove('connectorExists'); $Current.PSObject.Properties.Add([psnoteproperty]::new('connectorExists', (-not [string]::IsNullOrEmpty($ConnectorState.id))))

    # Carried for the executor: whether anything besides the connection itself differs.
    $SettingsDiffer = $false
    foreach ($Key in $Keys) { if ($Expected.$Key -ne $Current.$Key) { $SettingsDiffer = $true; break } }
    $Current.PSObject.Properties.Add([psnoteproperty]::new('settingsDiffer', $SettingsDiffer))

    $State = "$($ConnectorState.partnerState)"
    $Expected.PSObject.Properties.Add([psnoteproperty]::new('partnerState', $(if ($State -in 'available', 'enabled') { $State } else { 'enabled' })))
    $Current.PSObject.Properties.Add([psnoteproperty]::new('partnerState', $State))

    @{ Expected = $Expected; Current = $(if (-not $ReadFailed) { $Current }) }
}
