function Set-CIPPCopilotAIProvider {
    <#
    .SYNOPSIS
        Sets who can use each AI provider in Copilot, where Anthropic models are hosted, and whether flex routing is allowed.
    .DESCRIPTION
        Only the settings passed are changed. Access maps a provider key from Get-CIPPCopilotAIProviderCatalog to allUsers,
        noUsers or selectedGroups; Groups maps each selectedGroups key to its groups (objects with id and displayName).
        Returns one message per change.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        [hashtable]$Access = @{},
        [hashtable]$Groups = @{},
        [ValidateSet('withinEU', 'withinAndOutsideEU')]
        [string]$AnthropicHosting,
        [ValidateSet('allowed', 'blocked', 'default')]
        [string]$FlexRouting,
        [string]$APIName = 'Set Copilot AI Provider',
        $Headers
    )

    $Request = @{ tenantid = $TenantFilter; scope = 'https://admin.microsoft.com/.default' }

    $Catalog = Get-CIPPCopilotAIProviderCatalog
    foreach ($Key in $Access.Keys) {
        if ($Key -notin $Catalog.Key) { throw [System.ArgumentException]::new("Unknown Copilot AI provider setting: $Key") }
        if ($Access[$Key] -notin 'allUsers', 'noUsers', 'selectedGroups') { throw [System.ArgumentException]::new("Choose allUsers, noUsers or selectedGroups for $Key.") }
        if ($Access[$Key] -eq 'selectedGroups' -and @($Groups[$Key]).Where({ $_.id }).Count -eq 0) { throw [System.ArgumentException]::new("Name at least one group for $Key.") }
    }

    if ($Access.Count -gt 0 -or $AnthropicHosting) {
        $Uri = 'https://admin.microsoft.com/admin/api/settings/company/copilotpolicy/copilot3pmodels'
        $Providers = @((New-GraphGetRequest @Request -uri $Uri -NoPagination $true).CopilotModelsSettings)
        foreach ($Entry in $Catalog) {
            $Item = @{ Name = $Entry.Label; Access = $Access[$Entry.Key]; Hosting = $Entry.Key -eq 'anthropicAccess' ? $AnthropicHosting : $null }
            if (-not $Item.Access -and -not $Item.Hosting) { continue }
            $Provider = $Providers.Where({ $_.Identifier -eq $Entry.Id }, 'First')[0]
            if (-not $Provider) { throw [System.ArgumentException]::new("Microsoft does not offer the setting '$($Entry.Label)' to this tenant.") }

            $Changes = @(
                if ($Item.Access -eq 'selectedGroups') {
                    $Selected = @($Groups[$Entry.Key]).Where({ $_.id })
                    $Provider.EnabledForAllUsers = $false
                    $Provider.Entities = @(foreach ($Group in $Selected) { [PSCustomObject]@{ entityId = "$($Group.id)"; entityType = 'Group' } })
                    "$($Item.Name) set to the groups $(@(foreach ($Group in $Selected) { $Group.displayName ?? $Group.id }) -join ', ')"
                } elseif ($Item.Access) {
                    $Provider.EnabledForAllUsers = $Item.Access -eq 'allUsers'
                    $Provider.Entities = @()
                    "$($Item.Name) set to $($Item.Access -eq 'allUsers' ? 'all users' : 'no users')"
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
