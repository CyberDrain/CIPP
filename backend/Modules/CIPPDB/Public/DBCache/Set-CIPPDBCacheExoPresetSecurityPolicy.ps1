function Set-CIPPDBCacheExoPresetSecurityPolicy {
    <#
    .SYNOPSIS
        Caches Exchange Online Preset Security Policies (EOP and ATP Protection Policy Rules)

    .PARAMETER TenantFilter
        The tenant to cache preset security policies for

    .PARAMETER QueueId
        The queue ID to update with total tasks (optional)
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        [string]$QueueId
    )

    try {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Caching Exchange Preset Security Policies' -sev Debug

        $null = Get-CIPPTenantCapabilities -TenantFilter $TenantFilter
        $MDOLicensed = Test-CIPPStandardLicense -StandardName 'ExoPresetSecurityPolicy' -TenantFilter $TenantFilter -Preset DefenderForOffice365 -SkipLog

        $EOPRules = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-EOPProtectionPolicyRule'
        # The ATP cmdlet is refused without Defender for Office 365
        $ATPRules = if ($MDOLicensed) { New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-ATPProtectionPolicyRule' }

        # EOP and ATP rules share an Identity, so each row gets its own id and a RuleType
        $RuleSets = @(
            @{ RuleType = 'EOP'; Rules = $EOPRules }
            @{ RuleType = 'ATP'; Rules = $ATPRules }
        )
        $AllRules = [System.Collections.Generic.List[object]]::new()
        foreach ($RuleSet in $RuleSets) {
            foreach ($Rule in $RuleSet.Rules) {
                $AllRules.Add(($Rule | Select-Object -Property *, @{ n = 'RuleType'; e = { $RuleSet.RuleType } }, @{ n = 'id'; e = { "$($RuleSet.RuleType)-$($Rule.Identity)" } }))
            }
        }

        if ($AllRules.Count -gt 0) {
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'ExoPresetSecurityPolicy' -Data $AllRules -AddCount
            Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Cached $($AllRules.Count) Preset Security Policy rules" -sev Debug
        } else {
            # The cmdlets succeeded with nothing returned: write the authoritative empty set so the
            # Count marker records a completed collection and stale rows are cleared.
            Add-CIPPDbItem -TenantFilter $TenantFilter -Type 'ExoPresetSecurityPolicy' -Data @() -AddCount -ClearOnEmpty
            Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message 'Cached 0 Preset Security Policy rules (none found)' -sev Debug
        }
        $EOPRules = $null
        $ATPRules = $null
        $AllRules = $null

    } catch {
        Write-LogMessage -API 'CIPPDBCache' -tenant $TenantFilter -message "Failed to cache Preset Security Policies: $($_.Exception.Message)" -sev Error
    }
}
