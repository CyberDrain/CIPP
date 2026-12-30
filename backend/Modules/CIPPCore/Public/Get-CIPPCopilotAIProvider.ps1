function Get-CIPPCopilotAIProvider {
    <#
    .SYNOPSIS
        Reads who can use each AI provider in Copilot, where Anthropic models are hosted, and whether flex routing is allowed.
    .DESCRIPTION
        These settings only exist in the Microsoft 365 admin center API, which refuses app-only tokens.
        anthropicHosting and flexRouting are 'notApplicable' on tenants outside the EU Data Boundary, and a provider
        Microsoft does not offer the tenant is 'notApplicable'.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter
    )

    $Request = @{ tenantid = $TenantFilter; scope = 'https://admin.microsoft.com/.default'; NoPagination = $true }
    $Providers = (New-GraphGetRequest @Request -uri 'https://admin.microsoft.com/admin/api/settings/company/copilotpolicy/copilot3pmodels').CopilotModelsSettings
    if (-not $Providers) { throw 'Microsoft did not return the Copilot AI provider settings for this tenant.' }
    $Anthropic = @($Providers).Where({ $_.Identifier -eq 'P_bbef1ffa-25db-4bb9-870d-afb22f41a4e9' }, 'First')[0]

    $FlexRouting = try {
        $Flex = New-GraphGetRequest @Request -uri 'https://admin.microsoft.com/admin/api/settings/euflex'
        if ($Flex.effectiveValue -eq $true) { 'allowed' } elseif ($Flex.effectiveValue -eq $false) { 'blocked' } else { 'unreadable' }
    } catch {
        # Tenants outside the EU answer 400; a missing role answers 403.
        if ($_.Exception.Message -like '*: 400*') { 'notApplicable' } else {
            Write-LogMessage -API 'CopilotSettings' -tenant $TenantFilter -message "Could not read the Copilot flex routing setting: $($_.Exception.Message)" -Sev 'Warning'
            'unreadable'
        }
    }

    $State = [ordered]@{
        # A fixed id keeps one cache row per tenant; without it the re-check after a fix reads the old row.
        id               = 'CopilotAIProviders'
        anthropicHosting = if (-not $Anthropic -or $null -eq $Anthropic.AllowAllAnthropicModels) { 'notApplicable' } elseif ($Anthropic.AllowAllAnthropicModels) { 'withinAndOutsideEU' } else { 'withinEU' }
        flexRouting      = $FlexRouting
    }
    foreach ($Entry in Get-CIPPCopilotAIProviderCatalog) {
        $Provider = @($Providers).Where({ $_.Identifier -eq $Entry.Id }, 'First')[0]
        $Entities = @(@($Provider.Entities).Where({ $_ }))
        $State[$Entry.Key] = if (-not $Provider) { 'notApplicable' } elseif ($Provider.EnabledForAllUsers -eq $true) { 'allUsers' } elseif ($Entities.Count -gt 0) { 'selectedUsers' } else { 'noUsers' }
        # The selected users and groups: entityId and entityType (User or Group)
        $State["$($Entry.Key)Entities"] = $Entities
    }
    [PSCustomObject]$State
}
