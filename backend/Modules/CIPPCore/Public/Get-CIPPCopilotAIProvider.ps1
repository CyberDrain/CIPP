function Get-CIPPCopilotAIProvider {
    <#
    .SYNOPSIS
        Reads who can use Anthropic and OpenAI models in Copilot, where Anthropic models are hosted, and whether flex routing is allowed.
    .DESCRIPTION
        These settings only exist in the Microsoft 365 admin center API, which refuses app-only tokens.
        anthropicHosting and flexRouting are 'notApplicable' on tenants outside the EU Data Boundary.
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
    $Anthropic = @($Providers).Where({ $_.Identifier -eq 'P_bbef1ffa-25db-4bb9-870d-afb22f41a4e9' }, 'First')[0]
    if (-not $Anthropic) { throw 'Microsoft did not return the Anthropic setting for this tenant.' }
    $OpenAI = @($Providers).Where({ $_.Identifier -eq 'P_f3b6cc45-2449-496f-b679-29bd6d01ee82' }, 'First')[0]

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

    $Access = foreach ($Provider in $Anthropic, $OpenAI) {
        if (-not $Provider) { 'unreadable' } elseif ($Provider.EnabledForAllUsers -eq $true) { 'allUsers' } elseif (@($Provider.Entities).Where({ $_ }).Count -gt 0) { 'selectedUsers' } else { 'noUsers' }
    }

    [PSCustomObject]@{
        # A fixed id keeps one cache row per tenant; without it the re-check after a fix reads the old row.
        id               = 'CopilotAIProviders'
        anthropicAccess  = $Access[0]
        anthropicHosting = if ($null -eq $Anthropic.AllowAllAnthropicModels) { 'notApplicable' } elseif ($Anthropic.AllowAllAnthropicModels) { 'withinAndOutsideEU' } else { 'withinEU' }
        openAIAccess     = $Access[1]
        flexRouting      = $FlexRouting
    }
}
