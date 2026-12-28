# Pester tests for Get-CIPPAlertPendingEmailRemediation

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Test-CIPPStandardLicense { param($StandardName, $TenantFilter, $RequiredCapabilities, [switch]$SkipLog) }
    function New-GraphGetRequest { param($uri, $tenantid) }
    function Write-AlertTrace { param($cmdletName, $tenantFilter, $data) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$Exception" } }

    . (Join-Path $RepoRoot 'Modules/CIPPAlerts/Public/Alerts/Get-CIPPAlertPendingEmailRemediation.ps1')

    function New-DefenderAlert {
        param($Id, $State)
        [pscustomobject]@{
            id                 = $Id
            title              = 'Email messages containing malicious URL removed after delivery'
            severity           = 'medium'
            investigationState = $State
            createdDateTime    = '2026-12-20T10:00:00Z'
            incidentId         = '7'
            incidentWebUrl     = 'https://security.microsoft.com/incidents/7'
            description        = 'Subject: Invoice 12'
            evidence           = @([pscustomobject]@{ subject = 'Invoice 12'; p1Sender = 'a@evil.example'; recipientEmailAddress = 'ceo@contoso.com' })
        }
    }
}

Describe 'Get-CIPPAlertPendingEmailRemediation' {
    BeforeEach {
        $script:Data = $null
        Mock Test-CIPPStandardLicense { $true }
        Mock Write-LogMessage {}
        Mock Write-AlertTrace { $script:Data = @($data) }
        Mock New-GraphGetRequest {
            New-DefenderAlert 'a1' 'pendingApproval'
            New-DefenderAlert 'a2' 'successfullyRemediated'
            New-DefenderAlert 'a3' 'queued'
        }
    }

    It 'reports only the alerts waiting for approval, linked to the incident and without mail content' {
        Get-CIPPAlertPendingEmailRemediation -TenantFilter 'contoso.onmicrosoft.com'

        $Data.Id | Should -Be 'a1'
        $Data.IncidentUrl | Should -Be 'https://security.microsoft.com/incidents/7'
        ($Data | ConvertTo-Json) | Should -Not -Match 'Invoice 12|evil\.example|ceo@contoso'
    }

    It 'reads every page of the Defender for Office 365 alerts changed in the last eight days' {
        Get-CIPPAlertPendingEmailRemediation -TenantFilter 'contoso.onmicrosoft.com'

        Should -Invoke New-GraphGetRequest -Times 1 -Exactly -ParameterFilter {
            $uri -notmatch 'top=' -and
            $uri -match "serviceSource eq 'microsoftDefenderForOffice365' and lastUpdateDateTime ge (\S+)$" -and
            [Math]::Abs(([datetimeoffset]::UtcNow - [datetimeoffset]$Matches[1]).TotalDays - 8) -lt 0.01
        }
    }

    It 'records an empty run so an approved or expired action resolves' {
        Mock New-GraphGetRequest { New-DefenderAlert 'a2' 'terminatedBySystem' }

        Get-CIPPAlertPendingEmailRemediation -TenantFilter 'contoso.onmicrosoft.com'

        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter { @($data).Where({ $_ }).Count -eq 0 }
    }

    It 'does not record a run that could not read the alerts' {
        Mock New-GraphGetRequest { throw 'Graph said no' }

        Get-CIPPAlertPendingEmailRemediation -TenantFilter 'contoso.onmicrosoft.com'

        Should -Invoke Write-AlertTrace -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
    }

    It 'asks nothing of a tenant without Plan 2' {
        Mock Test-CIPPStandardLicense { $false }

        Get-CIPPAlertPendingEmailRemediation -TenantFilter 'contoso.onmicrosoft.com'

        Should -Invoke New-GraphGetRequest -Times 0 -Exactly
        Should -Invoke Write-AlertTrace -Times 0 -Exactly
        Should -Invoke Test-CIPPStandardLicense -Times 1 -Exactly -ParameterFilter { ($RequiredCapabilities -join ',') -eq 'THREAT_INTELLIGENCE,THREAT_INTELLIGENCE_GOV' }
    }
}
