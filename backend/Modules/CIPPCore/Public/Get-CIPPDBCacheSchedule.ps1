function Get-CIPPDBCacheSchedule {
    <#
    .SYNOPSIS
        What the nightly cache run collects, in run order, with the license preset each entry needs
    .DESCRIPTION
        An entry with Types is a collection group run by Invoke-CIPPDBCacheCollection; one without is a
        collector (Set-CIPPDBCache<Name>) run as its own task. License is a Test-CIPPStandardLicense preset.
        Service is the Get-CIPPTokenPrewarm service the entry needs (Graph when not set).
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param()
    [ordered]@{
        CopilotUsage                     = @{
            Types = @(
                'CopilotUsageUserDetail'
                'CopilotUserCountSummary'
                'CopilotUserCountTrend'
                'CopilotReadinessActivity'
            )
        }
        Graph                            = @{
            Types = @(
                'Users'
                'Groups'
                'Guests'
                'ServicePrincipals'
                'Apps'
                'AppFederatedCredentials'
                'AgentBlueprints'
                'Devices'
                'Organization'
                'Roles'
                'RoleDefinitions'
                'RoleAssignments'
                'GDAPAccessAssignments'
                'AdministrativeUnits'
                'AdminConsentRequestPolicy'
                'AuthorizationPolicy'
                'AuthenticationMethodsPolicy'
                'SecurityDefaults'
                'DirectoryRecommendations'
                'DirectoryRecommendationConfiguration'
                'CrossTenantAccessPolicy'
                'ExternalIdentitiesPolicy'
                'EntitlementManagementSettings'
                'CrossTenantPartners'
                'DefaultAppManagementPolicy'
                'ActivityBasedTimeoutPolicy'
                'GroupLifecyclePolicy'
                'Settings'
                'SecureScore'
                'PIMSettings'
                'Domains'
                'B2BManagementPolicy'
                'DeviceRegistrationPolicy'
                'OAuth2PermissionGrants'
                'AppRoleAssignments'
                'LicenseOverview'
                'ActiveUserDetail'
                'M365AppUserDetail'
                'BitlockerKeys'
                'AdminReportSettings'
                'PeopleInsights'
                'Pronouns'
                'NamePronunciation'
                'PhotoUpdateSettings'
                'OrganizationBranding'
                'HomeRealmDiscoveryPolicy'
                'MobileDeviceManagementPolicies'
                'PermissionGrantPolicies'
                'CopilotAdminSettings'
                'CopilotPolicySettings'
                'CopilotAIProviders'
                'CopilotSpendingPolicies'
                'SelfServicePurchaseProducts'
                'IntegratedApps'
                'MoeraDmarc'
                'DomainAnalyser'
                'ServiceHealthOverviews'
                'ServiceHealthIssues'
                'MessageCenterMessages'
            )
        }
        MFAState                         = @{}
        ExchangeConfig                   = @{
            License = 'Exchange'
            Service = 'Exchange'
            Types   = @(
                'ExoAntiPhishPolicies'
                'ExoMalwareFilterPolicies'
                'ExoTransportRules'
                'ExoDkimSigningConfig'
                'ExoOrganizationConfig'
                'ExoActiveSyncOrganizationSettings'
                'ExoAcceptedDomains'
                'ExoHostedContentFilterPolicy'
                'ExoHostedOutboundSpamFilterPolicy'
                'ExoQuarantinePolicy'
                'ExoRemoteDomain'
                'ExoSharingPolicy'
                'ExoOrganizationRelationship'
                'ExoAdminAuditLogConfig'
                'ExoPresetSecurityPolicy'
                'ExoTenantAllowBlockList'
                'ExoInboundConnector'
                'ExoProtectionAlert'
                'ExoEmailTenantSettings'
                'OwaMailboxPolicy'
                'ReportSubmissionPolicy'
                'ReportSubmissionRule'
                'ExoTransportConfig'
                'ExoHostedConnectionFilterPolicy'
                'ExoExternalInOutlook'
                'ExoOutboundConnector'
                'ExoRoleAssignmentPolicy'
                'ExoAppRoleAssignments'
                'ExoApplicationAccessPolicies'
                'ExoGlobalQuarantinePolicy'
                'ExoOMEConfiguration'
                'ExoIRMConfiguration'
                'ExoMailboxPlans'
                'ExoCASMailboxPlans'
                'ExoRetentionPolicyTags'
                'ExoRetentionPolicies'
                'ExoDynamicDistributionGroup'
                'ExoMailContacts'
                'ExoTenantAllowBlockListSpoofItems'
                'ExoPhishSimConfig'
                'ExoSecOpsConfig'
            )
        }
        ExchangeData                     = @{
            License = 'Exchange'
            Service = 'Exchange'
            Types   = @(
                'CASMailboxes'
                'ExoMailboxAuditBypass'
                'MailboxUsage'
                'MailTrafficSummary'
                'OfficeActivations'
                'HVEAccounts'
                'MobileDevices'
            )
        }
        Mailboxes                        = @{ License = 'Exchange'; Service = 'Exchange' }
        ConditionalAccess                = @{
            License = 'Entra'
            Types   = @(
                'ConditionalAccessPolicies'
                'UserRegistrationDetails'
                'AppCredentialChanges'
                'ServicePrincipalRoleChanges'
                'DelegatedGrantChanges'
                'LicenseChanges'
                'NetworkAccess'
                'NetworkAccessFiltering'
            )
        }
        ServicePrincipalSignInActivities = @{ License = 'Entra' }
        AppCredentialSignInActivities    = @{ License = 'Entra' }
        IdentityProtection               = @{
            License = 'EntraP2'
            Types   = @(
                'RiskyUsers'
                'RiskyServicePrincipals'
                'ServicePrincipalRiskDetections'
                'RiskDetections'
            )
        }
        PIM                              = @{
            License = 'PIM'
            Types   = @(
                'RoleEligibilitySchedules'
                'RoleAssignmentScheduleInstances'
                'RoleManagementPolicies'
                'PIMGroupEligibilitySchedules'
                'AccessReviewDefinitions'
            )
        }
        Intune                          = @{
            License = 'Intune'
            Types   = @(
                'ManagedDevices'
                'IntunePolicies'
                'IntuneApplications'
                'IntuneAssignmentFilters'
                'ManagedDeviceEncryptionStates'
                'ManagedDeviceProtectionStates'
                'IntuneAppProtectionPolicies'
                'IntuneScripts'
                'IntuneReusableSettings'
                'MDEOnboarding'
                'AutopilotDeploymentProfiles'
                'Windows365ProvisioningPolicies'
                'Windows365UserSettings'
                'AutopilotDeviceModels'
                'DeviceEnrollmentConfigurations'
                'IntuneEnrollmentNotifications'
                'IntuneDeviceManagementSettings'
                'IntuneDataProcessorOnboarding'
                'IntuneRemoteAssistanceSettings'
                'IntuneBrandingProfile'
                'ManagedDeviceCleanupRules'
                'DetectedApps'
                'IntuneAppInstallStatus'
                'IntuneNonCompliantSettings'
                'DefenderThreats'
            )
        }
        Compliance                       = @{
            License = 'Compliance'
            Types   = @(
                'SensitivityLabels'
                'DlpCompliancePolicies'
                'ComplianceRetentionPolicies'
                'ComplianceRetentionRules'
                'ExoDlpSensitiveInfoTypes'
                'ExoLabels'
                'CompliancePolicyConfig'
                'ExoAutoLabelPolicies'
            )
        }
        Defender                         = @{
            License = 'DefenderVulnerabilityManagement'
            Types   = @(
                'DefenderCVEs'
                'DefenderMachines'
            )
        }
        DefenderIndicators               = @{ License = 'DefenderForEndpoint' }
        DefenderForOffice365             = @{
            License = 'DefenderForOffice365'
            Service = 'Exchange'
            Types   = @(
                'ExoSafeLinksPolicies'
                'ExoSafeAttachmentPolicies'
                'ExoAtpPolicyForO365'
                'ExoTeamsProtectionPolicy'
                'ExoTeamsProtectionPolicyRule'
            )
        }
        DefenderDetectionRules           = @{ License = 'DefenderXDR' }
        SharePoint                       = @{
            License = 'SharePoint'
            Service = 'SharePoint'
            Types   = @(
                'SPOTenant'
                'SharePointAdminSettings'
                'SharePointUsageReport'
                'SiteActivity'
                'OneDriveUsage'
            )
        }
        ComplianceAuditLogRetentionPolicies = @{ License = 'AuditPremium' }
        SPOSites                         = @{ License = 'SharePoint'; Service = 'SharePoint' }
        SharePointSiteUsage              = @{ License = 'SharePoint'; Service = 'SharePoint' }
        Teams                            = @{
            License = 'Teams'
            Types   = @(
                'CsTeamsMeetingPolicy'
                'CsTeamsCallingPolicy'
                'CsTeamsClientConfiguration'
                'CsExternalAccessPolicy'
                'CsTenantFederationConfiguration'
                'CsTeamsMessagingPolicy'
                'CsTeamsFilesPolicy'
                'CsTeamsMessagingConfiguration'
                'CsTeamsGuestCallingConfiguration'
                'CsTeamsGuestMeetingConfiguration'
                'CsTeamsGuestMessagingConfiguration'
                'CsTeamsChannelsPolicy'
                'CsTeamsMeetingConfiguration'
                'CsTeamsEnhancedEncryptionPolicy'
                'CsOnlineVoicemailPolicy'
                'CsTeamsAppPermissionPolicy'
                'Teams'
                'TeamsActivity'
                'TeamsVoice'
                'TeamsResourceAccounts'
            )
        }
    }
}
