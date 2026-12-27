function Set-CIPPCopilotSpendingPolicy {
    <#
    .SYNOPSIS
        Creates or updates a Copilot spending policy so it matches the desired state.
    .DESCRIPTION
        $Current is a row from Get-CIPPCopilotSpendingPolicy, or $null to create. Only the keys in
        $Desired are managed. Every write sends the policy's ETag in If-Match. Returns the changes made.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        $Current,
        [Parameter(Mandatory = $true)]
        [hashtable]$Desired
    )

    $Base = 'https://graph.microsoft.com/beta/copilot/costManagement/spendingPolicies'
    $Quantities = @{}
    foreach ($Key in 'periodLimit', 'perUserLimit') {
        if (-not $Desired.ContainsKey($Key) -and $Current) { continue }
        $Value = "$($Desired[$Key])".Trim()
        $Number = $Value -as [double]
        $Quantities[$Key] = if ($Value -in @('', 'unlimited')) {
            @{ '@odata.type' = '#microsoft.graph.unlimitedCostManagementQuantity'; unit = 'copilotCredit' }
        } elseif ($null -ne $Number -and $Number -ge 0) {
            @{ '@odata.type' = '#microsoft.graph.limitedCostManagementQuantity'; value = $Number; unit = 'copilotCredit' }
        } else {
            throw [System.ArgumentException]::new("$Key must be a number of Copilot credits, or blank for unlimited.")
        }
    }

    if ($Desired.displayName -and "$($Desired.displayName)" -cne $Current.displayName -and "$($Desired.displayName)" -notmatch '^[A-Za-z0-9 ]{10,64}$') {
        throw [System.ArgumentException]::new('The policy name must be 10-64 characters of letters, digits and spaces.')
    }
    # Adding pay-as-you-go needs the Azure billing target, which cannot be changed later.
    $Instrument = $null
    if ($Desired.ContainsKey('billingMethods') -and 'payAsYouGo' -in @($Desired.billingMethods) -and 'payAsYouGo' -notin @($Current.billingMethods)) {
        $Instrument = [ordered]@{
            billingSubscriptionId = "$($Desired.billingSubscriptionId)".Trim()
            billingResourceGroup  = "$($Desired.billingResourceGroup)".Trim()
            billingRegion         = "$($Desired.billingRegion)".Trim()
        }
        if (-not ($Instrument.billingSubscriptionId -as [guid]) -or -not $Instrument.billingResourceGroup -or -not $Instrument.billingRegion) {
            throw [System.ArgumentException]::new('Pay-as-you-go needs the Azure subscription id, resource group and billing region that will be charged.')
        }
    }

    if ($Desired.ContainsKey('alertThresholds')) {
        $Thresholds = @(foreach ($Token in ("$($Desired.alertThresholds)" -split '[,;\s]+').Where({ $_ })) {
                $IsPercent = $Token.EndsWith('%')
                $Number = $Token.TrimEnd('%') -as [double]
                if ($null -eq $Number -or $Number -le 0 -or ($IsPercent -and ($Number -gt 100 -or $Number % 1))) {
                    throw [System.ArgumentException]::new("Alert threshold '$Token' must be a whole percentage from 1% to 100%, or a number of credits.")
                }
                if ($IsPercent) {
                    @{ '@odata.type' = '#microsoft.graph.percentageCostManagementAlertThreshold'; value = $Number }
                } else {
                    @{ '@odata.type' = '#microsoft.graph.absoluteCostManagementAlertThreshold'; value = $Number; unit = 'copilotCredit' }
                }
            })
        $PeriodLimit = if ($Quantities.ContainsKey('periodLimit')) { $Quantities.periodLimit.value } else { $Current.periodLimit }
        if ($Thresholds.Where({ $_.'@odata.type' -match 'percentage' }).Count -and -not (($PeriodLimit -as [double]) -gt 0)) {
            throw [System.ArgumentException]::new('Percentage alert thresholds need a monthly credit limit above 0. Use a number of credits instead.')
        }
        $ThresholdText = @(foreach ($Threshold in $Thresholds) { if ($Threshold.'@odata.type' -match 'percentage') { "$($Threshold.value)%" } else { "$($Threshold.value)" } }) -join ', '
    }

    $Services = @(@($Desired.enabledServices).Where({ $_ }) | Select-Object -Unique)
    if (($Desired.ContainsKey('enabledServices') -or -not $Current) -and $Services.Count -eq 0) { throw [System.ArgumentException]::new('A spending policy must govern at least one service.') }

    $AddRecipients = @()
    $RemoveRecipients = @()
    if ($Desired.ContainsKey('recipients')) {
        $Have = @(@($Current.recipients).value)
        $IdByUpn = @{}
        foreach ($Recipient in @($Current.recipients)) { if ($Recipient.label) { $IdByUpn["$($Recipient.label)"] = $Recipient.value } }
        $Want = @(foreach ($Recipient in @($Desired.recipients).Where({ $_ })) {
                if ($Recipient -in $Have) {
                    $Recipient
                } elseif ($IdByUpn.ContainsKey("$Recipient")) {
                    $IdByUpn["$Recipient"]
                } else {
                    try {
                        (New-GraphGetRequest -uri "https://graph.microsoft.com/beta/users/$([uri]::EscapeDataString($Recipient))?`$select=id" -tenantid $TenantFilter -AsApp $true).id
                    } catch {
                        throw [System.ArgumentException]::new("Alert recipient '$Recipient' was not found in the tenant.")
                    }
                }
            })
        $AddRecipients = @($Want.Where({ $_ -notin $Have }))
        $RemoveRecipients = @($Have.Where({ $_ -and $_ -notin $Want }))
    }
    $AlertsOn = if ($Desired.ContainsKey('alertsEnabled')) { [bool]$Desired.alertsEnabled } else { [bool]$Current.alertsEnabled }
    $RecipientCount = if ($Desired.ContainsKey('recipients')) { $Want.Count } else { @(@($Current.recipients).Where({ $_ })).Count }
    if ($AlertsOn -and $RecipientCount -eq 0) { throw [System.ArgumentException]::new('Alert emails need at least one recipient. Add a recipient or turn alert emails off.') }

    # Path is relative to the policy; $null is the create.
    $Writes = [System.Collections.Generic.List[hashtable]]::new()
    if (-not $Current) {
        if ([string]::IsNullOrWhiteSpace($Desired.displayName)) { throw [System.ArgumentException]::new('A display name is required to create a spending policy.') }
        $Scope = if ($Desired.scope -eq 'selectedGroups') { 'selectedGroups' } else { 'allUsers' }
        $Body = [ordered]@{
            '@odata.type'   = "#microsoft.graph.${Scope}SpendingPolicy"
            displayName     = "$($Desired.displayName)"
            periodLimit     = $Quantities.periodLimit
            perUserLimit    = $Quantities.perUserLimit
            serviceSettings = @(foreach ($Service in $Services) { @{ serviceId = $Service; state = 'enabled' } })
        }
        if (@($Desired.billingMethods).Where({ $_ }).Count) { $Body.billingMethods = @($Desired.billingMethods).Where({ $_ }) -join ',' }
        if ($Instrument) { $Body.billingInstrument = $Instrument }
        $Writes.Add(@{ Method = 'POST'; Path = $null; Body = $Body; Change = "Created spending policy '$($Desired.displayName)'" })
        $Current = @{
            scope            = $Scope
            enabledServices  = $Services
            disabledServices = @()
            assignedGroups   = @()
            recipients       = @()
            alertsEnabled    = $false
            alertThresholds  = ''
        }
    } else {
        $Patch = [ordered]@{}
        if ($Desired.displayName -and "$($Desired.displayName)" -cne $Current.displayName) { $Patch.displayName = "$($Desired.displayName)" }
        foreach ($Key in $Quantities.Keys) {
            if ("$($Quantities[$Key].value)" -ne "$($Current.$Key)") { $Patch[$Key] = $Quantities[$Key] }
        }
        if ($Desired.ContainsKey('billingMethods')) {
            $Methods = @(@($Desired.billingMethods).Where({ $_ }) | Sort-Object)
            if (($Methods -join ',') -ne (@($Current.billingMethods | Sort-Object) -join ',')) {
                $Patch.billingMethods = if ($Methods.Count) { $Methods -join ',' } else { 'notSpecified' }
                if ($Instrument) { $Patch.billingInstrument = $Instrument }
            }
        }
        if ($Patch.Count) { $Writes.Add(@{ Method = 'PATCH'; Path = ''; Body = $Patch; Change = "Updated $($Patch.Keys -join ', ')" }) }
    }

    if ($Desired.ContainsKey('enabledServices')) {
        # Enable before disabling: Graph refuses to disable the last enabled service.
        foreach ($Service in $Services.Where({ $_ -notin @($Current.enabledServices) })) {
            if ($Service -in @($Current.disabledServices)) {
                $Writes.Add(@{ Method = 'PATCH'; Path = "/serviceSettings/$([uri]::EscapeDataString($Service))"; Body = @{ state = 'enabled' }; Change = "Enabled service $Service" })
            } else {
                $Writes.Add(@{ Method = 'POST'; Path = '/serviceSettings'; Body = @{ serviceId = $Service; state = 'enabled' }; Change = "Enabled service $Service" })
            }
        }
        foreach ($Service in @($Current.enabledServices).Where({ $_ -and $_ -notin $Services })) {
            $Writes.Add(@{ Method = 'PATCH'; Path = "/serviceSettings/$([uri]::EscapeDataString($Service))"; Body = @{ state = 'disabled' }; Change = "Disabled service $Service" })
        }
    }

    if ($Desired.ContainsKey('assignedGroups') -and $Current.scope -eq 'selectedGroups') {
        $GroupPath = '/microsoft.graph.selectedGroupsSpendingPolicy/assignedGroups'
        $Want = @(@($Desired.assignedGroups).Where({ $_ }))
        $Have = @(@($Current.assignedGroups).value)
        # Add before removing: Graph refuses to remove the last assigned group.
        foreach ($Group in $Want.Where({ $_ -notin $Have })) {
            $Writes.Add(@{ Method = 'POST'; Path = "$GroupPath/`$ref"; Body = @{ '@odata.id' = "https://graph.microsoft.com/beta/groups/$Group" }; Change = "Assigned group $Group" })
        }
        foreach ($Group in $Have.Where({ $_ -and $_ -notin $Want })) {
            $Writes.Add(@{ Method = 'DELETE'; Path = "$GroupPath/$Group/`$ref"; Change = "Unassigned group $Group" })
        }
    }

    # Recipients need the alert configuration to exist.
    if ($AddRecipients.Count -and -not $Current.alertsEnabled) { $Writes.Add(@{ Method = 'PATCH'; Path = '/emailThresholdSettings'; Body = @{ isEnabled = $false } }) }
    foreach ($User in $AddRecipients) {
        $Writes.Add(@{ Method = 'POST'; Path = '/emailThresholdSettings/recipients/$ref'; Body = @{ '@odata.id' = "https://graph.microsoft.com/beta/users/$User" }; Change = "Added alert recipient $User" })
    }
    $AlertPatch = [ordered]@{}
    if ($Desired.ContainsKey('alertThresholds') -and $ThresholdText -ne "$($Current.alertThresholds)") { $AlertPatch.thresholds = $Thresholds }
    if ($Desired.ContainsKey('alertsEnabled') -and [bool]$Desired.alertsEnabled -ne [bool]$Current.alertsEnabled) { $AlertPatch.isEnabled = [bool]$Desired.alertsEnabled }
    if ($AlertPatch.Count) { $Writes.Add(@{ Method = 'PATCH'; Path = '/emailThresholdSettings'; Body = $AlertPatch; Change = "Updated alert $($AlertPatch.Keys -join ', ')" }) }
    foreach ($User in $RemoveRecipients) {
        $Writes.Add(@{ Method = 'DELETE'; Path = "/emailThresholdSettings/recipients/$User/`$ref"; Change = "Removed alert recipient $User" })
    }

    $Changes = [System.Collections.Generic.List[string]]::new()
    $Id = $Current.id
    $Etag = $Current.etag
    foreach ($Write in $Writes) {
        # Graph refuses app-only pay-as-you-go billing provisioning, so those writes go with the GDAP token.
        $Delegated = $null -ne $Write.Body.billingInstrument
        $Params = @{ uri = if ($null -eq $Write.Path) { $Base } else { "$Base/$Id$($Write.Path)" }; tenantid = $TenantFilter; type = $Write.Method; returnHeaders = $true; AddedHeaders = @{}; AsApp = -not $Delegated }
        if ($Etag) { $Params.AddedHeaders['If-Match'] = $Etag }
        if ($null -ne $Write.Body) { $Params.body = [CIPP.CippJson]::ToJson($Write.Body, 10) ?? (ConvertTo-Json -InputObject $Write.Body -Depth 10 -Compress) }
        try {
            $ResponseHeaders = New-GraphPOSTRequest @Params
        } catch {
            $Message = $_.Exception.Message
            $ErrorText = "$Message $($_.Exception.Data['RawErrorBody'])"
            $NotFound = $false
            if ($Delegated -and $ErrorText -match 'forbidden|access ?(is )?denied|Authorization_RequestDenied|insufficient privileges|"status":\s*403') {
                $Role = if ($null -eq $Write.Path) { 'Billing Administrator' } else { 'AI Administrator or License Administrator' }
                $Message = "Microsoft refused the pay-as-you-go billing change. It needs the $Role role: add it to the tenant's GDAP relationship, or to the account CIPP signs in with for a direct tenant, and try again. Microsoft said: $Message"
            } elseif ($Delegated -and $ErrorText -match '"code":\s*"notFound"|requested resource does not exist') {
                $NotFound = $true
                # A PATCH also 404s when the policy itself was deleted since it was read.
                $Missing = if ($null -eq $Write.Path) { 'The Azure subscription or resource group for pay-as-you-go was' } else { 'The spending policy, or the Azure subscription or resource group for pay-as-you-go, was' }
                $Message = "$Missing not found. Check the subscription ID, resource group and billing region, then try again. Microsoft said: $Message"
            } elseif (-not $Changes.Count) {
                throw
            }
            if ($Changes.Count) { $Message = "$Message (already applied: $($Changes -join '; '))" }
            if ($NotFound) { throw [System.Management.Automation.ItemNotFoundException]::new($Message) }
            throw $Message
        }
        if ($null -eq $Write.Path) {
            $Id = [regex]::Match([string]@($ResponseHeaders.Location)[0], "spendingPolicies(?:/|\(')([^/'\)]+)").Groups[1].Value
            if (-not $Id) { throw 'The spending policy was created but Graph returned no policy id.' }
        }
        $NewEtag = @($ResponseHeaders.ETag)[0]
        if ($NewEtag) {
            $Etag = $NewEtag
        } elseif ($Write.Method -ne 'DELETE') {
            $Etag = @((New-GraphGetRequest -uri "$Base/$Id/serviceSettings" -tenantid $TenantFilter -AsApp $true).parentEtag)[0]
        }
        if ($Write.Change) { $Changes.Add($Write.Change) }
    }

    $Changes
}
