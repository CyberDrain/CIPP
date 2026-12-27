# Phone-only MFA alert: users who would lose MFA when Microsoft-provided SMS and voice retire.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPMFAStateReport { param($TenantFilter) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
    function Write-LogMessage { param($message, $API, $tenant, $sev, $LogData) }
    function Write-AlertTrace { param($cmdletName, $tenantFilter, $data) }

    . (Join-Path $RepoRoot 'Modules/CIPPAlerts/Public/Alerts/Get-CIPPAlertPhoneOnlyMFA.ps1')

    function New-Row {
        param ($Upn, $PhoneMFA = 'Phone only', $Provider = 'None', [bool]$IsAdmin = $false, [bool]$Enabled = $true, $UserType = 'Member')
        @{ UPN = $Upn; DisplayName = $Upn; PhoneMFA = $PhoneMFA; DefaultMethod = 'sms'; SmsVoiceProvider = $Provider; IsAdmin = $IsAdmin; AccountEnabled = $Enabled; UserType = $UserType }
    }
}

Describe 'Get-CIPPAlertPhoneOnlyMFA' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock Write-AlertTrace { }
        Mock Get-CIPPMFAStateReport { }
    }

    It 'reports phone-only users when no provider is set up' {
        Mock Get-CIPPMFAStateReport { New-Row 'user@contoso.com' }
        Get-CIPPAlertPhoneOnlyMFA -TenantFilter 'contoso.com'
        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter {
            $data.Count -eq 1 -and $data[0].UserPrincipalName -eq 'user@contoso.com' -and $data[0].PhoneMFA -eq 'Phone only' -and $data[0].SmsVoiceProvider -eq 'None' -and $data[0].DefaultMethod -eq 'sms'
        }
    }

    It 'treats evaluation, partial and unknown providers as not live' {
        Mock Get-CIPPMFAStateReport { New-Row 'a@contoso.com' -Provider 'Evaluation'; New-Row 'b@contoso.com' -Provider 'Partial (50%)'; New-Row 'c@contoso.com' -Provider $null }
        Get-CIPPAlertPhoneOnlyMFA -TenantFilter 'contoso.com'
        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter { $data.Count -eq 3 }
    }

    It 'writes an empty result when the provider is live or SMS and voice are off' {
        Mock Get-CIPPMFAStateReport { New-Row 'a@contoso.com' -Provider 'Live'; New-Row 'b@contoso.com' -Provider 'SMS and voice off' }
        Get-CIPPAlertPhoneOnlyMFA -TenantFilter 'contoso.com'
        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter { $data.Count -eq 0 }
    }

    It 'leaves out guests, disabled accounts and phone-preferred users by default' {
        Mock Get-CIPPMFAStateReport {
            New-Row 'guest@contoso.com' -UserType 'Guest'
            New-Row 'off@contoso.com' -Enabled $false
            New-Row 'pref@contoso.com' -PhoneMFA 'Phone preferred'
            New-Row 'fine@contoso.com' -PhoneMFA 'Not affected'
        }
        Get-CIPPAlertPhoneOnlyMFA -TenantFilter 'contoso.com'
        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter { $data.Count -eq 0 }
    }

    It 'adds phone-preferred users when the switch is on' -ForEach @(
        @{ Value = $true }
        @{ Value = 'true' }
        @{ Value = [pscustomobject]@{ IncludePhonePreferred = $true } }
    ) {
        Mock Get-CIPPMFAStateReport { New-Row 'pref@contoso.com' -PhoneMFA 'Phone preferred'; New-Row 'fine@contoso.com' -PhoneMFA 'Not affected' }
        Get-CIPPAlertPhoneOnlyMFA -TenantFilter 'contoso.com' -InputValue $Value
        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter { $data.Count -eq 1 -and $data[0].UserPrincipalName -eq 'pref@contoso.com' }
    }

    It 'lists admins first' {
        Mock Get-CIPPMFAStateReport { New-Row 'user@contoso.com'; New-Row 'admin@contoso.com' -IsAdmin $true }
        Get-CIPPAlertPhoneOnlyMFA -TenantFilter 'contoso.com'
        Should -Invoke Write-AlertTrace -Times 1 -Exactly -ParameterFilter {
            $data.Count -eq 2 -and $data[0].UserPrincipalName -eq 'admin@contoso.com' -and $data[0].IsAdmin -eq $true -and $data[1].UserPrincipalName -eq 'user@contoso.com'
        }
    }

    It 'logs and does not clear open alerts when the report cannot be read' {
        Mock Get-CIPPMFAStateReport { throw 'No MFA state data found in reporting database. Sync the report data first.' }
        Get-CIPPAlertPhoneOnlyMFA -TenantFilter 'contoso.com'
        Should -Invoke Write-AlertTrace -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Error' }
    }
}
