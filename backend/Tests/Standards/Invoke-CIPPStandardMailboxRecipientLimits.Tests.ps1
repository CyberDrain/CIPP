# The standard compares every returned mailbox with the wanted limit. An error record has no limit, so it
# must stop the run instead of being counted as a mailbox to update.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPStandards/Public/Standards/Invoke-CIPPStandardMailboxRecipientLimits.ps1')

    function Test-CIPPStandardLicense { param($StandardName, $TenantFilter, $Preset, $RequiredCapabilities) $true }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams) }
    function New-ExoBulkRequest { param($tenantid, $cmdletArray) }
    function Write-LogMessage { param($API, $Tenant, $Message, $Sev, $LogData) }
    function Write-StandardsAlert { param($message, $object, $tenant, $standardName, $standardId) }
    function Get-NormalizedError { param($Message) $Message }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
    function Set-CIPPStandardsCompareField { param($FieldName, $CurrentValue, $ExpectedValue, $Tenant) }
}

Describe 'Invoke-CIPPStandardMailboxRecipientLimits' {
    It 'stops with a logged error when the mailboxes cannot be read' {
        Mock New-ExoBulkRequest { [pscustomobject]@{ error = 'Exchange batch request failed (HTTP 401)'; target = $null } }
        Mock Write-LogMessage {}
        Mock Write-StandardsAlert {}
        Mock Set-CIPPStandardsCompareField {}
        Invoke-CIPPStandardMailboxRecipientLimits -Tenant 'contoso.com' -Settings @{ RecipientLimit = 500; remediate = $true; alert = $true; report = $true }
        Should -Invoke New-ExoBulkRequest -Times 1 -Exactly
        Should -Invoke Write-StandardsAlert -Times 0
        Should -Invoke Set-CIPPStandardsCompareField -Times 0
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' -and $Message -like '*HTTP 401*' }
    }

    # The bulk helper indexes what it gets, and indexing a lone hashtable sends a request without a cmdlet.
    It 'sends the update as a list when exactly one mailbox needs it' {
        Mock New-ExoBulkRequest { [pscustomobject]@{ UserPrincipalName = 'one@contoso.com'; Identity = 'one'; RecipientLimits = '400' } } -ParameterFilter { $cmdletArray[0].CmdletInput.CmdletName -eq 'Get-Mailbox' }
        Mock New-ExoBulkRequest {}
        Invoke-CIPPStandardMailboxRecipientLimits -Tenant 'contoso.com' -Settings @{ RecipientLimit = 500; remediate = $true }
        Should -Invoke New-ExoBulkRequest -Times 1 -Exactly -ParameterFilter {
            $cmdletArray[0].CmdletInput.CmdletName -eq 'Set-Mailbox' -and $cmdletArray[0].CmdletInput.Parameters.Identity -eq 'one'
        }
    }
}
