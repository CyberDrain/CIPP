function Set-CIPPCopilotAIProvider {
    <#
    .SYNOPSIS
        Sets who can use Anthropic and OpenAI models in Copilot, where Anthropic models are hosted, and whether flex routing is allowed.
    .DESCRIPTION
        Only the settings passed are changed. Returns one message per change.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        [ValidateSet('allUsers', 'noUsers')]
        [string]$AnthropicAccess,
        [ValidateSet('withinEU', 'withinAndOutsideEU')]
        [string]$AnthropicHosting,
        [ValidateSet('allUsers', 'noUsers')]
        [string]$OpenAIAccess,
        [ValidateSet('allowed', 'blocked', 'default')]
        [string]$FlexRouting,
        [string]$APIName = 'Set Copilot AI Provider',
        $Headers
    )

    $Request = @{ tenantid = $TenantFilter; scope = 'https://admin.microsoft.com/.default' }

    if ($AnthropicAccess -or $AnthropicHosting -or $OpenAIAccess) {
        $Uri = 'https://admin.microsoft.com/admin/api/settings/company/copilotpolicy/copilot3pmodels'
        $Providers = @((New-GraphGetRequest @Request -uri $Uri -NoPagination $true).CopilotModelsSettings)
        $Wanted = @(
            @{ Name = 'Anthropic'; Id = 'P_bbef1ffa-25db-4bb9-870d-afb22f41a4e9'; Access = $AnthropicAccess; Hosting = $AnthropicHosting }
            @{ Name = 'OpenAI'; Id = 'P_f3b6cc45-2449-496f-b679-29bd6d01ee82'; Access = $OpenAIAccess }
        )
        foreach ($Item in $Wanted) {
            if (-not $Item.Access -and -not $Item.Hosting) { continue }
            $Provider = $Providers.Where({ $_.Identifier -eq $Item.Id }, 'First')[0]
            if (-not $Provider) { throw "Microsoft did not return the $($Item.Name) setting for this tenant." }

            $Changes = @(
                if ($Item.Access) {
                    $Provider.EnabledForAllUsers = $Item.Access -eq 'allUsers'
                    $Provider.Entities = @()
                    "$($Item.Name) models in Copilot set to $($Item.Access -eq 'allUsers' ? 'all users' : 'no users')"
                }
                if ($Item.Hosting) {
                    if ($null -eq $Provider.AllowAllAnthropicModels) {
                        throw [System.ArgumentException]::new('The Anthropic model hosting choice is only available to tenants in the EU Data Boundary.')
                    }
                    $Provider.AllowAllAnthropicModels = $Item.Hosting -eq 'withinAndOutsideEU'
                    "Anthropic model hosting set to $($Item.Hosting -eq 'withinEU' ? 'within the EU only' : 'within and outside the EU')"
                }
            )
            # The API takes the provider's whole object back, not a partial update.
            $null = New-GraphPOSTRequest @Request -uri $Uri -type POST -body ([CIPP.CippJson]::ToJson($Provider, 10) ?? (ConvertTo-Json -InputObject $Provider -Depth 10 -Compress))
            foreach ($Change in $Changes) {
                Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Change -Sev 'Info'
                $Change
            }
        }
    }

    if ($FlexRouting) {
        $Value = @{ allowed = 'Enabled'; blocked = 'Disabled'; default = 'NotSet' }[$FlexRouting]
        try {
            $null = New-GraphPOSTRequest @Request -uri 'https://admin.microsoft.com/admin/api/settings/euflex' -type POST -body "{`"newValue`":`"$Value`"}"
        } catch {
            if ($_.Exception.Message -match '"status":\s*403|: 403') {
                throw 'Microsoft refused the flex routing change. It needs the AI Administrator role: add it to the GDAP relationship, or to the account CIPP signs in with for a direct tenant, and try again.'
            }
            if ($_.Exception.Message -like '*BoxException (NotFound)*' -or $_.Exception.Message -like '*: 400*') {
                throw [System.ArgumentException]::new('Flex routing is only available to tenants in the EU Data Boundary.')
            }
            throw
        }
        $Change = "Copilot flex routing set to $(@{ allowed = 'allowed'; blocked = 'not allowed'; default = 'the Microsoft default' }[$FlexRouting])"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Change -Sev 'Info'
        $Change
    }
}
