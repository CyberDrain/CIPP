import { SvgIcon } from '@mui/material'
import { CippIcons } from '../utils/icon-registry'

export const nativeMenuItems = [
  {
    title: 'Dashboard',
    path: '/',
    icon: (
      <SvgIcon>
        <CippIcons.HomeIcon />
      </SvgIcon>
    ),
    permissions: ['CIPP.Core.*'],
  },
  {
    title: 'Identity',
    type: 'header',
    icon: (
      <SvgIcon>
        <CippIcons.UsersIcon />
      </SvgIcon>
    ),
    permissions: ['Identity.*'],
    items: [
      {
        title: 'Users',
        permissions: ['Identity.User.*'],
        items: [
          {
            title: 'Users',
            path: '/identity/administration/users',
            permissions: ['Identity.User.*'],
          },
          {
            title: 'Guest Users',
            path: '/identity/administration/guest-users',
            permissions: ['Identity.User.*'],
          },
          {
            title: 'Deleted Items',
            path: '/identity/administration/deleted-items',
            permissions: ['Identity.User.*'],
          },
          {
            title: 'Vacation Mode',
            path: '/identity/administration/vacation-mode',
            permissions: ['Identity.User.*'],
          },
          {
            title: 'Onboarding Wizard',
            path: '/identity/administration/onboarding-wizard',
            permissions: ['Identity.User.*'],
          },
          {
            title: 'Offboarding Wizard',
            path: '/identity/administration/offboarding-wizard',
            permissions: ['Identity.User.*'],
          },
        ],
      },
      {
        title: 'Groups and roles',
        permissions: ['Identity.Group.*', 'Identity.Role.*'],
        items: [
          {
            title: 'Groups',
            path: '/identity/administration/groups',
            permissions: ['Identity.Group.*'],
          },
          {
            title: 'Administrative Units',
            path: '/identity/administration/administrative-units',
            permissions: ['Identity.Role.*'],
          },
          {
            title: 'Roles & PIM',
            path: '/identity/administration/roles',
            permissions: ['Identity.Role.*'],
          },
          {
            title: 'JIT Admin',
            path: '/identity/administration/jit-admin',
            permissions: ['Identity.Role.*'],
          },
        ],
      },
      {
        title: 'Reports',
        permissions: ['Identity.Group.*', 'Identity.User.*', 'Identity.Role.*'],
        items: [
          {
            title: 'Group Usage Report',
            path: '/identity/reports/group-usage',
            permissions: ['Identity.Group.*'],
          },
          {
            title: 'Inactive Users',
            path: '/identity/reports/inactive-users-report',
            permissions: ['Identity.User.*'],
          },
          {
            title: 'MFA Report',
            path: '/identity/reports/mfa-report',
            permissions: ['Identity.User.*'],
          },
          {
            title: 'Microsoft Entra Connect Report',
            path: '/identity/reports/azure-ad-connect-report',
            permissions: ['Identity.User.*'],
          },
          {
            title: 'Privilege Escalation Paths',
            path: '/identity/reports/privilege-escalation-paths',
            permissions: ['Identity.Role.*'],
          },
          {
            title: 'Privileged Access Report',
            path: '/identity/reports/privileged-access',
            permissions: ['Identity.Role.*'],
          },
          {
            title: 'Sign-in Report',
            path: '/identity/reports/signin-report',
            permissions: ['Identity.User.*'],
          },
        ],
      },
    ],
  },
  {
    title: 'Tenant',
    type: 'header',
    icon: (
      <SvgIcon>
        <CippIcons.BuildingOfficeIcon />
      </SvgIcon>
    ),
    permissions: ['Tenant.*', 'Identity.AuditLog.*'],
    items: [
      {
        title: 'Manage',
        permissions: ['Tenant.Administration.*', 'Tenant.Relationship.*'],
        items: [
          {
            title: 'Tenants',
            path: '/tenant/administration/tenants',
            permissions: ['Tenant.Administration.*'],
            scope: 'global',
          },
          {
            title: 'GDAP Management',
            path: '/tenant/gdap-management',
            permissions: ['Tenant.Relationship.*'],
            scope: 'global',
          },
        ],
      },
      {
        title: 'Baselines and alerts',
        permissions: [
          'Tenant.Baselines.*',
          'Tenant.Standards.*',
          'Tenant.Alert.*',
        ],
        items: [
          // Flag-gated swap: the Baselines feature flag lists this path in its Pages
          // (hidden while the flag is off) and the classic Standards/Drift paths in
          // HidesPages (hidden while it is on) - the two never show together.
          {
            title: 'Baselines',
            path: '/tenant/baselines',
            permissions: ['Tenant.Baselines.*'],
            scope: 'global',
          },
          {
            title: 'Standards & Drift',
            path: '/tenant/standards/alignment',
            permissions: ['Tenant.Standards.*'],
            scope: 'global',
          },
          {
            title: 'CIPP Alerts',
            path: '/tenant/administration/alert-configuration',
            permissions: ['Tenant.Alert.*'],
            scope: 'global',
          },
        ],
      },
      {
        title: 'Tenant settings',
        permissions: [
          'Tenant.Administration.*',
          'Tenant.Relationship.*',
          'Identity.AuditLog.*',
        ],
        items: [
          {
            title: 'Manage Tenant',
            path: '/tenant/manage/edit',
            permissions: ['Tenant.Administration.*'],
          },
          {
            title: 'Authentication Methods',
            path: '/tenant/administration/authentication-methods',
            permissions: ['Tenant.Administration.*'],
          },
          {
            title: 'Cross-Tenant Access',
            path: '/tenant/administration/cross-tenant-access',
            permissions: ['Tenant.Administration.*'],
          },
          {
            title: 'Partner Relationships',
            path: '/tenant/administration/partner-relationships',
            permissions: ['Tenant.Relationship.*'],
          },
          {
            title: 'Audit Logs',
            path: '/tenant/administration/audit-logs',
            permissions: ['Identity.AuditLog.*'],
          },
          {
            title: 'Service Health',
            path: '/tenant/administration/service-health',
            permissions: ['Tenant.Administration.*'],
          },
        ],
      },
      {
        title: 'Domains',
        permissions: [
          'Tenant.Administration.*',
          'Tenant.DomainAnalyser.*',
          'Tenant.DomainMigration.*',
        ],
        items: [
          {
            title: 'Domains',
            path: '/tenant/administration/domains',
            permissions: ['Tenant.Administration.*'],
          },
          {
            title: 'Domains Analyser',
            path: '/tenant/standards/domains-analyser',
            permissions: ['Tenant.DomainAnalyser.*'],
            scope: 'global',
          },
          {
            title: 'Individual Domain Check',
            path: '/tenant/tools/individual-domains',
            docsPath: 'tools/tenant-tools/individual-domains',
            permissions: ['Tenant.DomainAnalyser.*'],
            scope: 'global',
          },
          {
            title: 'Domain Migration',
            path: '/tenant/tools/domain-migration',
            docsPath: 'tools/tenant-tools/domain-migration',
            permissions: ['Tenant.DomainMigration.*'],
          },
        ],
      },
      {
        title: 'Applications',
        permissions: ['Tenant.Application.*', 'Tenant.IntegratedApps.*'],
        items: [
          {
            title: 'Enterprise Applications',
            path: '/tenant/administration/applications/enterprise-apps',
            permissions: ['Tenant.Application.*'],
          },
          {
            title: 'App Consent Requests',
            path: '/tenant/administration/app-consent-requests',
            permissions: ['Tenant.Application.*'],
          },
          {
            title: 'Application Approval',
            path: '/tenant/tools/appapproval',
            docsPath: 'tools/tenant-tools/appapproval',
            permissions: ['Tenant.Application.*'],
          },
          {
            title: 'Consented Applications',
            path: '/tenant/reports/application-consent',
            permissions: ['Tenant.Application.*'],
          },
          {
            title: 'Integrated Apps',
            path: '/tenant/administration/integrated-apps',
            permissions: ['Tenant.IntegratedApps.*'],
          },
        ],
      },
      {
        title: 'Licences and usage',
        permissions: [
          'Tenant.Administration.*',
          'Tenant.Directory.*',
          'Tenant.Reports.*',
        ],
        items: [
          {
            title: 'Licence Report',
            path: '/tenant/reports/list-licenses',
            permissions: ['Tenant.Administration.*'],
          },
          {
            title: 'CSP License Management',
            path: '/tenant/administration/csp-license-management',
            permissions: ['Tenant.Directory.*'],
          },
          {
            title: 'Graph / Office Reports',
            path: '/tenant/reports/graph-office-reports',
            permissions: ['Tenant.Reports.*'],
          },
        ],
      },
    ],
  },
  {
    title: 'Security',
    type: 'header',
    icon: (
      <SvgIcon>
        <CippIcons.ShieldOutlined />
      </SvgIcon>
    ),
    permissions: ['Security.*', 'Identity.User.*', 'Tenant.*'],
    items: [
      {
        title: 'Incidents and alerts',
        permissions: ['Security.Incident.*', 'Security.Alert.*'],
        items: [
          {
            title: 'Incidents',
            path: '/security/incidents/list-incidents',
            permissions: ['Security.Incident.*'],
          },
          {
            title: 'Alerts',
            path: '/security/incidents/list-alerts',
            permissions: ['Security.Alert.*'],
          },
          {
            title: 'Defender Alerts',
            path: '/security/incidents/list-mdo-alerts',
            permissions: ['Security.Alert.*'],
          },
          {
            title: 'Check Alerts',
            path: '/security/incidents/list-check-alerts',
            permissions: ['Security.Alert.*'],
          },
        ],
      },
      {
        title: 'Identity protection',
        permissions: ['Identity.User.*', 'Tenant.Application.*'],
        items: [
          {
            title: 'Risky Users',
            path: '/identity/administration/risky-users',
            permissions: ['Identity.User.*'],
          },
          {
            title: 'Risk Detections',
            path: '/identity/reports/risk-detections',
            permissions: ['Identity.User.*'],
          },
          {
            title: 'Business Email Compromise',
            path: '/identity/administration/bec',
            permissions: ['Identity.User.*'],
          },
          {
            title: 'NHI Compromise',
            path: '/tenant/administration/nhi',
            permissions: ['Tenant.Application.*'],
          },
        ],
      },
      {
        title: 'Conditional Access',
        permissions: ['Tenant.ConditionalAccess.*'],
        items: [
          {
            title: 'CA Policies',
            path: '/tenant/conditional/list-policies',
            permissions: ['Tenant.ConditionalAccess.*'],
          },
          {
            title: 'Named Locations',
            path: '/tenant/conditional/list-named-locations',
            permissions: ['Tenant.ConditionalAccess.*'],
          },
        ],
      },
      {
        title: 'Global Secure Access',
        permissions: ['Tenant.GlobalSecureAccess.*'],
        items: [
          {
            title: 'Filtering Policies',
            path: '/tenant/gsa/filtering-policies',
            permissions: ['Tenant.GlobalSecureAccess.*'],
          },
          {
            title: 'Security Profiles',
            path: '/tenant/gsa/security-profiles',
            permissions: ['Tenant.GlobalSecureAccess.*'],
          },
          {
            title: 'Traffic Forwarding',
            path: '/tenant/gsa/traffic-forwarding',
            permissions: ['Tenant.GlobalSecureAccess.*'],
          },
        ],
      },
      {
        title: 'Defender',
        permissions: ['Security.Alert.*', 'Security.Defender.*'],
        items: [
          {
            title: 'Defender Status',
            path: '/security/defender/list-defender',
            permissions: ['Security.Alert.*'],
          },
          {
            title: 'Defender Devices',
            path: '/security/defender/devices',
            permissions: ['Security.Defender.*'],
          },
          {
            title: 'Defender Web Content Filtering',
            path: '/security/defender/web-content-filtering',
            permissions: ['Security.Defender.*'],
          },
          {
            title: 'Defender Indicators',
            path: '/security/defender/indicators',
            permissions: ['Security.Defender.*'],
          },
          {
            title: 'Indicator Templates',
            path: '/security/defender/indicator-templates',
            permissions: ['Security.Defender.*'],
          },
          {
            title: 'Defender Deployment',
            path: '/security/defender/deployment',
            permissions: ['Security.Alert.*'],
          },
          {
            title: 'Custom Detections',
            path: '/security/defender/detection-rules',
            permissions: ['Security.Defender.*'],
          },
          {
            title: 'Custom Detection Templates',
            path: '/security/defender/detection-rule-templates',
            permissions: ['Security.Defender.*'],
          },
          {
            title: 'Vulnerabilities',
            path: '/security/defender/list-defender-tvm',
            permissions: ['Security.Alert.*'],
          },
          {
            title: 'CVE Management',
            path: '/security/defender/defender-cve-exceptions',
            permissions: ['Security.Alert.*'],
          },
          {
            title: 'MDE Onboarding',
            path: '/security/reports/mde-onboarding',
            permissions: ['Security.Defender.*'],
          },
          {
            title: 'Vulnerability Report',
            path: '/security/reports/cve-report',
            permissions: ['Security.Defender.*'],
          },
        ],
      },
      {
        title: 'Posture',
        permissions: [
          'Tenant.Administration.*',
          'Tenant.SecuritySimulations.*',
          'Tenant.Reports.*',
        ],
        items: [
          {
            title: 'Secure Score',
            path: '/tenant/administration/securescore',
            permissions: ['Tenant.Administration.*'],
          },
          {
            title: 'Security Simulations',
            path: '/tenant/security-simulator',
            permissions: ['Tenant.SecuritySimulations.*'],
          },
          {
            title: 'Cyber Insurance Report',
            path: '/tenant/reports/cyber-insurance',
            permissions: ['Tenant.Reports.*'],
          },
          {
            title: 'Custom Test Report',
            path: '/tenant/reports/custom-test-report',
            permissions: ['Tenant.Reports.*'],
          },
        ],
      },
    ],
  },
  {
    title: 'Compliance',
    type: 'header',
    icon: (
      <SvgIcon>
        <CippIcons.Gavel />
      </SvgIcon>
    ),
    permissions: [
      'Security.DlpCompliancePolicy.*',
      'Security.RetentionCompliancePolicy.*',
      'Security.SensitivityLabel.*',
      'Security.SensitiveInfoType.*',
    ],
    items: [
      {
        title: 'DLP Policies',
        path: '/security/compliance/dlp',
        permissions: ['Security.DlpCompliancePolicy.*'],
      },
      {
        title: 'Retention Policies',
        path: '/security/compliance/retention',
        permissions: ['Security.RetentionCompliancePolicy.*'],
      },
      {
        title: 'Sensitivity Labels',
        path: '/security/compliance/labels',
        permissions: ['Security.SensitivityLabel.*'],
      },
      {
        title: 'Sensitivity Label Policies',
        path: '/security/compliance/label-policies',
        permissions: ['Security.SensitivityLabel.*'],
      },
      {
        title: 'Auto-labeling Policies',
        path: '/security/compliance/auto-label-policies',
        permissions: ['Security.SensitivityLabel.*'],
      },
      {
        title: 'Sensitive Information Types',
        path: '/security/compliance/sit',
        permissions: ['Security.SensitiveInfoType.*'],
      },
    ],
  },
  {
    title: 'Endpoint',
    type: 'header',
    icon: (
      <SvgIcon>
        <CippIcons.Laptop />
      </SvgIcon>
    ),
    permissions: [
      'Endpoint.*',
      'Identity.Device.*',
      'Tenant.DeviceCompliance.*',
    ],
    items: [
      {
        title: 'Devices',
        permissions: [
          'Endpoint.Device.*',
          'Identity.Device.*',
          'Endpoint.MEM.*',
          'Tenant.DeviceCompliance.*',
        ],
        items: [
          {
            title: 'Intune Devices',
            path: '/endpoint/MEM/devices',
            docsPath: 'endpoint/mem/devices',
            permissions: ['Endpoint.Device.*'],
          },
          {
            title: 'Windows 365',
            path: '/endpoint/MEM/cloud-pcs',
            docsPath: 'endpoint/mem/cloud-pcs',
            permissions: ['Endpoint.MEM.*'],
          },
          {
            title: 'Entra Devices',
            path: '/identity/administration/devices',
            permissions: ['Identity.Device.*'],
          },
          {
            title: 'Non-Compliant Devices',
            path: '/endpoint/MEM/non-compliant-devices',
            docsPath: 'endpoint/mem/non-compliant-devices',
            permissions: ['Endpoint.MEM.*'],
          },
          {
            title: 'Device Compliance',
            path: '/security/reports/list-device-compliance',
            permissions: ['Tenant.DeviceCompliance.*'],
          },
          {
            title: 'BitLocker Key Search',
            path: '/endpoint/MEM/bitlocker-search',
            docsPath: 'endpoint/mem/bitlocker-search',
            permissions: ['Endpoint.Device.*'],
          },
          {
            title: 'MAA Requests',
            path: '/endpoint/MEM/approval-requests',
            docsPath: 'endpoint/mem/approval-requests',
            permissions: ['Endpoint.MEM.*'],
          },
        ],
      },
      {
        title: 'Policies',
        permissions: ['Endpoint.MEM.*'],
        items: [
          {
            title: 'Configuration Policies',
            path: '/endpoint/MEM/list-policies',
            docsPath: 'endpoint/mem/list-policies',
            permissions: ['Endpoint.MEM.*'],
          },
          {
            title: 'Compliance Policies',
            path: '/endpoint/MEM/list-compliance-policies',
            docsPath: 'endpoint/mem/list-compliance-policies',
            permissions: ['Endpoint.MEM.*'],
          },
          {
            title: 'App Policies',
            path: '/endpoint/MEM/list-appprotection-policies',
            docsPath: 'endpoint/mem/list-appprotection-policies',
            permissions: ['Endpoint.MEM.*'],
          },
          {
            title: 'Policy Failures',
            path: '/endpoint/MEM/policy-failures',
            docsPath: 'endpoint/mem/policy-failures',
            permissions: ['Endpoint.MEM.*'],
          },
          {
            title: 'Reusable Settings',
            path: '/endpoint/MEM/reusable-settings',
            docsPath: 'endpoint/mem/reusable-settings',
            permissions: ['Endpoint.MEM.*'],
          },
          {
            title: 'Assignment Filters',
            path: '/endpoint/MEM/assignment-filters',
            docsPath: 'endpoint/mem/assignment-filters',
            permissions: ['Endpoint.MEM.*'],
          },
          {
            title: 'Scripts',
            path: '/endpoint/MEM/list-scripts',
            docsPath: 'endpoint/mem/list-scripts',
            permissions: ['Endpoint.MEM.*'],
          },
        ],
      },
      {
        title: 'Applications',
        permissions: ['Endpoint.Application.*'],
        items: [
          {
            title: 'Applications',
            path: '/endpoint/applications/list',
            permissions: ['Endpoint.Application.*'],
          },
          {
            title: 'App Install Failures',
            path: '/endpoint/applications/install-failures',
            permissions: ['Endpoint.Application.*'],
          },
        ],
      },
      {
        title: 'Enrollment',
        permissions: ['Endpoint.Autopilot.*'],
        items: [
          {
            title: 'Autopilot Devices',
            path: '/endpoint/autopilot/list-devices',
            permissions: ['Endpoint.Autopilot.*'],
          },
          {
            title: 'Add Autopilot Device',
            path: '/endpoint/autopilot/add-device',
            permissions: ['Endpoint.Autopilot.*'],
          },
          {
            title: 'Enrollment Profiles',
            path: '/endpoint/autopilot/enrollment-profiles',
            permissions: ['Endpoint.Autopilot.*'],
          },
          {
            title: 'Enrollment Restrictions',
            path: '/endpoint/autopilot/enrollment-restrictions',
            permissions: ['Endpoint.Autopilot.*'],
          },
          {
            title: 'Status Pages',
            path: '/endpoint/autopilot/list-status-pages',
            permissions: ['Endpoint.Autopilot.*'],
          },
        ],
      },
      {
        title: 'Troubleshooting',
        permissions: ['Endpoint.MEM.*'],
        items: [
          {
            title: 'Policy Conflict Check',
            path: '/endpoint/MEM/conflict-check',
            docsPath: 'tools/intune-tools/conflict-check',
            permissions: ['Endpoint.MEM.*'],
          },
          {
            title: 'Setting Search',
            path: '/endpoint/MEM/setting-search',
            docsPath: 'tools/intune-tools/setting-search',
            permissions: ['Endpoint.MEM.*'],
          },
          {
            title: 'Compare Policies',
            path: '/endpoint/MEM/compare-policies',
            docsPath: 'tools/intune-tools/compare-policies',
            permissions: ['Endpoint.MEM.*'],
            scope: 'global',
          },
        ],
      },
      {
        title: 'Reports',
        permissions: [
          'Endpoint.Device.*',
          'Endpoint.Autopilot.*',
          'Endpoint.MEM.*',
        ],
        items: [
          {
            title: 'Analytics Device Score',
            path: '/endpoint/reports/analyticsdevicescore',
            permissions: ['Endpoint.Device.*'],
          },
          {
            title: 'Autopilot Deployments',
            path: '/endpoint/reports/autopilot-deployment',
            permissions: ['Endpoint.Autopilot.*'],
          },
          {
            title: 'Discovered Apps',
            path: '/endpoint/reports/detected-apps',
            permissions: ['Endpoint.MEM.*'],
          },
          {
            title: 'Work from Anywhere',
            path: '/endpoint/reports/workfromanywhere',
            docsPath: 'endpoint/reports/work-from-anywhere',
            permissions: ['Endpoint.Device.*'],
          },
        ],
      },
    ],
  },
  {
    title: 'Teams and SharePoint',
    type: 'header',
    icon: (
      <SvgIcon>
        <CippIcons.CloudOutlined />
      </SvgIcon>
    ),
    permissions: ['Sharepoint.*', 'Teams.*', 'Identity.OneDrive.*'],
    items: [
      {
        title: 'SharePoint',
        permissions: ['Sharepoint.Admin.*', 'Sharepoint.Site.*'],
        items: [
          {
            title: 'SharePoint',
            path: '/teams-share/sharepoint',
            permissions: ['Sharepoint.Admin.*'],
          },
          {
            title: 'Deleted Sites',
            path: '/teams-share/deleted-sites',
            permissions: ['Sharepoint.Admin.*'],
          },
          {
            title: 'External Users',
            path: '/teams-share/external-users',
            permissions: ['Sharepoint.Site.*'],
          },
        ],
      },
      {
        title: 'OneDrive',
        permissions: ['Sharepoint.Site.*', 'Identity.OneDrive.*'],
        items: [
          {
            title: 'OneDrive',
            path: '/teams-share/onedrive',
            permissions: ['Sharepoint.Site.*'],
          },
          {
            title: 'OneDrive Copies',
            path: '/teams-share/onedrive-copies',
            permissions: ['Identity.OneDrive.*'],
          },
        ],
      },
      {
        title: 'Teams',
        permissions: ['Teams.Group.*', 'Teams.Voice.*'],
        items: [
          {
            title: 'Teams',
            path: '/teams-share/teams/list-team',
            permissions: ['Teams.Group.*'],
          },
          {
            title: 'Business Voice',
            path: '/teams-share/teams/business-voice',
            permissions: ['Teams.Voice.*'],
          },
        ],
      },
      {
        title: 'Reports',
        permissions: ['Sharepoint.Site.*', 'Teams.Activity.*'],
        items: [
          {
            title: 'Access Reports',
            path: '/teams-share/reports/access-reports',
            permissions: ['Sharepoint.Site.*'],
          },
          {
            title: 'Permissions Report',
            path: '/teams-share/reports/permissions-report',
            permissions: ['Sharepoint.Site.*'],
          },
          {
            title: 'Sharing Report',
            path: '/teams-share/reports/sharing-report',
            permissions: ['Sharepoint.Site.*'],
          },
          {
            title: 'Storage Report',
            path: '/teams-share/reports/storage-report',
            permissions: ['Sharepoint.Site.*'],
          },
          {
            title: 'Teams Activity',
            path: '/teams-share/reports/teams-activity',
            permissions: ['Teams.Activity.*'],
          },
        ],
      },
    ],
  },
  {
    title: 'Email',
    type: 'header',
    icon: (
      <SvgIcon>
        <CippIcons.MailOutlined />
      </SvgIcon>
    ),
    permissions: ['Exchange.*', 'Security.SafeLinksPolicy.*'],
    items: [
      {
        title: 'Mailboxes',
        permissions: [
          'Exchange.Mailbox.*',
          'Exchange.Contact.*',
          'Exchange.RetentionPolicies.*',
          'Tenant.Application.*',
        ],
        items: [
          {
            title: 'Mailboxes',
            path: '/email/administration/mailboxes',
            permissions: ['Exchange.Mailbox.*'],
          },
          {
            title: 'HVE Accounts',
            path: '/email/administration/hve-accounts',
            permissions: ['Exchange.Mailbox.*'],
          },
          {
            title: 'Deleted Mailboxes',
            path: '/email/administration/deleted-mailboxes',
            permissions: ['Exchange.Mailbox.*'],
          },
          {
            title: 'Mailbox Rules',
            path: '/email/administration/mailbox-rules',
            permissions: ['Exchange.Mailbox.*'],
          },
          {
            title: 'Contacts',
            path: '/email/administration/contacts',
            permissions: ['Exchange.Contact.*'],
          },
          {
            title: 'Restricted Users',
            path: '/email/administration/restricted-users',
            permissions: ['Exchange.Mailbox.*'],
          },
          {
            title: 'Retention Policies & Tags',
            path: '/email/administration/exchange-retention/policies',
            permissions: ['Exchange.RetentionPolicies.*'],
          },
          {
            title: 'App Mailbox Access',
            path: '/email/administration/app-mailbox-access/roles',
            permissions: ['Tenant.Application.*'],
          },
        ],
      },
      {
        title: 'Mail flow',
        permissions: [
          'Exchange.TransportRule.*',
          'Exchange.Connector.*',
          'Exchange.RemoteDomain.*',
          'Exchange.Mailbox.*',
        ],
        items: [
          {
            title: 'Transport Rules',
            path: '/email/transport/list-rules',
            permissions: ['Exchange.TransportRule.*'],
          },
          {
            title: 'Connectors',
            path: '/email/transport/list-connectors',
            permissions: ['Exchange.Connector.*'],
          },
          {
            title: 'Remote Domains',
            path: '/email/transport/list-remote-domains',
            permissions: ['Exchange.RemoteDomain.*'],
          },
          {
            title: 'Message Encryption',
            path: '/email/tools/message-encryption',
            docsPath: 'tools/email-tools/message-encryption',
            permissions: ['Exchange.Mailbox.*'],
          },
        ],
      },
      {
        title: 'Protection',
        permissions: [
          'Exchange.SpamFilter.*',
          'Exchange.ConnectionFilter.*',
          'Security.SafeLinksPolicy.*',
        ],
        items: [
          {
            title: 'Quarantine',
            path: '/email/administration/quarantine',
            permissions: ['Exchange.SpamFilter.*'],
          },
          {
            title: 'Quarantine Policies',
            path: '/email/spamfilter/list-quarantine-policies',
            permissions: ['Exchange.SpamFilter.*'],
          },
          {
            title: 'Spamfilter',
            path: '/email/spamfilter/list-spamfilter',
            permissions: ['Exchange.SpamFilter.*'],
          },
          {
            title: 'Connection Filter',
            path: '/email/spamfilter/list-connectionfilter',
            permissions: ['Exchange.ConnectionFilter.*'],
          },
          {
            title: 'Tenant Allow/Block Lists',
            path: '/email/administration/tenant-allow-block-lists',
            permissions: ['Exchange.SpamFilter.*'],
          },
          {
            title: 'Safe Links Policies',
            path: '/security/safelinks/safelinks',
            permissions: ['Security.SafeLinksPolicy.*'],
          },
        ],
      },
      {
        title: 'Rooms and equipment',
        permissions: ['Exchange.Room.*', 'Exchange.Equipment.*'],
        items: [
          {
            title: 'Rooms',
            path: '/email/resources/management/list-rooms',
            permissions: ['Exchange.Room.*'],
          },
          {
            title: 'Room Lists',
            path: '/email/resources/management/room-lists',
            permissions: ['Exchange.Room.*'],
          },
          {
            title: 'Equipment',
            path: '/email/resources/management/equipment',
            permissions: ['Exchange.Equipment.*'],
          },
        ],
      },
      {
        title: 'Troubleshooting',
        permissions: ['Exchange.Mailbox.*', 'Exchange.TransportRule.*'],
        items: [
          {
            title: 'Message Trace',
            path: '/email/tools/message-trace',
            docsPath: 'tools/email-tools/message-trace',
            permissions: ['Exchange.Mailbox.*'],
          },
          {
            title: 'Message Viewer',
            path: '/email/tools/message-viewer',
            docsPath: 'tools/email-tools/message-viewer',
            permissions: ['Exchange.Mailbox.*'],
          },
          {
            title: 'Test Mail Flow Rules',
            path: '/email/tools/test-message',
            docsPath: 'tools/email-tools/test-message',
            permissions: ['Exchange.TransportRule.*'],
          },
          {
            title: 'Mailbox Restores',
            path: '/email/tools/mailbox-restores',
            docsPath: 'tools/email-tools/mailbox-restores',
            permissions: ['Exchange.Mailbox.*'],
          },
        ],
      },
      {
        title: 'Reports',
        permissions: [
          'Exchange.Mailbox.*',
          'Exchange.SpamFilter.*',
          'Exchange.Group.*',
          'Exchange.SafeLinks.*',
        ],
        items: [
          {
            title: 'ActiveSync Devices',
            path: '/email/reports/activesync-devices',
            permissions: ['Exchange.Mailbox.*'],
          },
          {
            title: 'Anti-Phishing Filters',
            path: '/email/reports/antiphishing-filters',
            permissions: ['Exchange.SpamFilter.*'],
          },
          {
            title: 'Calendar Permissions',
            path: '/email/reports/calendar-permissions',
            permissions: ['Exchange.Mailbox.*'],
          },
          {
            title: 'Global Address List',
            path: '/email/reports/global-address-list',
            permissions: ['Exchange.Group.*'],
          },
          {
            title: 'Mail Flow Statistics',
            path: '/email/reports/mail-flow-statistics',
            permissions: ['Exchange.Mailbox.*'],
          },
          {
            title: 'Mailbox Activity',
            path: '/email/reports/mailbox-activity',
            permissions: ['Exchange.Mailbox.*'],
          },
          {
            title: 'Mailbox Client Access Settings',
            path: '/email/reports/mailbox-cas-settings',
            permissions: ['Exchange.Mailbox.*'],
          },
          {
            title: 'Mailbox Forwarding',
            path: '/email/reports/mailbox-forwarding',
            permissions: ['Exchange.Mailbox.*'],
          },
          {
            title: 'Mailbox Permissions',
            path: '/email/reports/mailbox-permissions',
            permissions: ['Exchange.Mailbox.*'],
          },
          {
            title: 'Mailbox Statistics',
            path: '/email/reports/mailbox-statistics',
            permissions: ['Exchange.Mailbox.*'],
          },
          {
            title: 'Malware Filters',
            path: '/email/reports/malware-filters',
            permissions: ['Exchange.SpamFilter.*'],
          },
          {
            title: 'Safe Attachments Filters',
            path: '/email/reports/safeattachments-filters',
            permissions: ['Exchange.SafeLinks.*'],
          },
          {
            title: 'Shared Mailbox with Enabled Account',
            path: '/email/reports/SharedMailboxEnabledAccount',
            docsPath: 'email/reports/sharedmailboxenabledaccount',
            permissions: ['Exchange.Mailbox.*'],
          },
        ],
      },
    ],
  },
  {
    title: 'Copilot and AI',
    type: 'header',
    icon: (
      <SvgIcon>
        <CippIcons.SparklesIcon />
      </SvgIcon>
    ),
    permissions: ['Tenant.AI.*'],
    items: [
      {
        title: 'Copilot and agents',
        permissions: ['Tenant.AI.*'],
        items: [
          {
            title: 'Copilot Settings',
            path: '/copilot/settings',
            permissions: ['Tenant.AI.*'],
          },
          {
            title: 'Shadow AI Discovery',
            path: '/copilot/shadow-ai',
            permissions: ['Tenant.AI.*'],
          },
          {
            title: 'Agent365 Packages',
            path: '/copilot/agent365/packages',
            permissions: ['Tenant.AI.*'],
          },
          {
            title: 'Agent Identities',
            path: '/copilot/agent-identities',
            permissions: ['Tenant.AI.*'],
          },
          {
            title: 'Cost Management',
            path: '/copilot/cost-management',
            permissions: ['Tenant.AI.*'],
          },
        ],
      },
      {
        title: 'Reports',
        permissions: ['Tenant.AI.*'],
        items: [
          {
            title: 'Copilot Adoption',
            path: '/copilot/reports/copilot-adoption',
            permissions: ['Tenant.AI.*'],
          },
          {
            title: 'Copilot Usage Trend',
            path: '/copilot/reports/copilot-trend',
            permissions: ['Tenant.AI.*'],
          },
          {
            title: 'Copilot User Activity',
            path: '/copilot/reports/copilot-usage',
            permissions: ['Tenant.AI.*'],
          },
        ],
      },
    ],
  },
  {
    title: 'Tools',
    type: 'header',
    icon: (
      <SvgIcon>
        <CippIcons.HomeRepairService />
      </SvgIcon>
    ),
    permissions: [
      'CIPP.*',
      'Tenant.Administration.*',
      'Tenant.ConditionalAccess.*',
    ],
    items: [
      {
        title: 'General',
        permissions: [
          'Tenant.Administration.*',
          'CIPP.Scheduler.*',
          'CIPP.ReportBuilder.*',
          'CIPP.Tests.*',
          'Tenant.ConditionalAccess.*',
        ],
        items: [
          {
            title: 'Graph Explorer',
            path: '/tenant/tools/graph-explorer',
            docsPath: 'tools/tenant-tools/graph-explorer',
            permissions: ['Tenant.Administration.*'],
          },
          {
            title: 'Scheduler',
            path: '/cipp/scheduler',
            docsPath: 'tools/scheduler',
            permissions: ['CIPP.Scheduler.*'],
          },
          {
            title: 'Report Builder',
            path: '/tools/report-builder/generated',
            permissions: ['CIPP.ReportBuilder.*'],
            scope: 'global',
          },
          {
            title: 'Custom Tests',
            path: '/tools/custom-tests',
            permissions: ['CIPP.Tests.*'],
            scope: 'global',
          },
          {
            title: 'Compare CA Policies',
            path: '/tenant/tools/compare-ca-policies',
            docsPath: 'tools/tenant-tools/compare-ca-policies',
            permissions: ['Tenant.ConditionalAccess.*'],
            scope: 'global',
          },
        ],
      },
      {
        title: 'Template Tools',
        permissions: [
          'CIPP.TemplateLibrary.*',
          'Tenant.ConditionalAccess.*',
          'Endpoint.MEM.*',
        ],
        items: [
          {
            title: 'Template Library',
            path: '/tools/templatelib',
            permissions: ['CIPP.TemplateLibrary.*'],
            scope: 'global',
          },
          {
            title: 'Catalog',
            path: '/tools/community-repos',
            permissions: ['CIPP.TemplateLibrary.*'],
            scope: 'global',
          },
          {
            title: 'Template Package Manager',
            path: '/tools/template-packages',
            permissions: ['Tenant.ConditionalAccess.*', 'Endpoint.MEM.*'],
            scope: 'global',
          },
        ],
      },
      {
        title: 'Lookups',
        permissions: [
          'CIPP.BreachLookup.*',
          'CIPP.IPDatabase.*',
          'Identity.User.*',
          'Tenant.Administration.*',
        ],
        items: [
          {
            title: 'Breach Lookup',
            path: '/tools/breachlookup',
            docsPath: 'tools/dark-web-tools/breach-lookup',
            permissions: ['CIPP.BreachLookup.*'],
            scope: 'global',
          },
          {
            title: 'IP Database',
            path: '/tenant/tools/geoiplookup',
            docsPath: 'tools/tenant-tools/geoiplookup',
            permissions: ['CIPP.IPDatabase.*'],
            scope: 'global',
          },
          {
            title: 'IOC Lookup',
            path: '/tools/ioc-lookup',
            docsPath: 'tools/tenant-tools/ioc-lookup',
            permissions: ['Identity.User.*'],
            scope: 'global',
          },
          {
            title: 'Tenant Breach Lookup',
            path: '/tools/tenantbreachlookup',
            docsPath: 'tools/dark-web-tools/tenant-breach-lookup',
            permissions: ['CIPP.BreachLookup.*'],
            scope: 'global',
          },
          {
            title: 'Tenant Lookup',
            path: '/tenant/tools/tenantlookup',
            docsPath: 'tools/tenant-tools/tenantlookup',
            permissions: ['Tenant.Administration.*'],
            scope: 'global',
          },
        ],
      },
    ],
  },
  {
    title: 'CIPP',
    type: 'header',
    icon: (
      <SvgIcon>
        <CippIcons.WrenchIcon />
      </SvgIcon>
    ),
    permissions: ['CIPP.*'],
    items: [
      {
        title: 'Settings',
        permissions: ['CIPP.AppSettings.*', 'CIPP.Extension.*', 'CIPP.Logs.*'],
        items: [
          {
            title: 'Application Settings',
            path: '/cipp/settings',
            permissions: ['CIPP.AppSettings.*'],
            scope: 'global',
          },
          {
            title: 'Integrations',
            path: '/cipp/integrations',
            permissions: ['CIPP.Extension.*'],
            scope: 'global',
          },
          {
            title: 'Custom Data',
            path: '/cipp/custom-data/directory-extensions',
            permissions: ['CIPP.AppSettings.*'],
            scope: 'global',
          },
          {
            title: 'Logbook',
            path: '/cipp/logs',
            permissions: ['CIPP.Logs.*'],
            scope: 'global',
          },
          {
            title: 'Setup Wizard',
            path: '/onboardingv2',
            docsPath: 'cipp/sam-setup-wizard',
            permissions: ['CIPP.AppSettings.*'],
            scope: 'global',
          },
        ],
      },
      {
        title: 'Advanced',
        permissions: ['CIPP.SuperAdmin.*'],
        items: [
          // Lands on cipp-roles, not cipp-users: cipp-users is gated by the
          // SuperAdminNG feature flag, and the nav filter drops any item whose
          // path is in a disabled flag's Pages list - pointing here at cipp-users
          // would hide the whole Authentication group (including the ungated
          // SSO and SAM App pages) on non-NG instances.
          {
            title: 'Authentication',
            path: '/cipp/advanced/authentication/cipp-roles',
            permissions: ['CIPP.SuperAdmin.*'],
            scope: 'global',
          },
          {
            title: 'CIPPDB Cache',
            path: '/cipp/advanced/cippdb-cache',
            permissions: ['CIPP.SuperAdmin.*'],
            scope: 'global',
          },
          {
            title: 'Container Management',
            path: '/cipp/advanced/container-management/status',
            permissions: ['CIPP.SuperAdmin.*'],
            scope: 'global',
          },
          {
            title: 'Diagnostics',
            path: '/cipp/advanced/diagnostics',
            permissions: ['CIPP.SuperAdmin.*'],
            scope: 'global',
          },
          {
            title: 'Exchange Cmdlets',
            path: '/cipp/advanced/exchange-cmdlets',
            permissions: ['CIPP.SuperAdmin.*'],
            scope: 'global',
          },
          {
            title: 'Super Admin',
            path: '/cipp/advanced/super-admin/tenant-mode',
            permissions: ['CIPP.SuperAdmin.*'],
            scope: 'global',
          },
          {
            title: 'Table Maintenance',
            path: '/cipp/advanced/table-maintenance',
            permissions: ['CIPP.SuperAdmin.*'],
            scope: 'global',
          },
          {
            title: 'Timers',
            path: '/cipp/advanced/timers',
            permissions: ['CIPP.SuperAdmin.*'],
            scope: 'global',
          },
        ],
      },
    ],
  },
]
