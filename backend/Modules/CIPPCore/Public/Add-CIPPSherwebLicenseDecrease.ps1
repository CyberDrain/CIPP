function Add-CIPPSherwebLicenseDecrease {
    <#
    .SYNOPSIS
        Schedules a Sherweb decrease of one licence for each licence an offboarded user is losing.
    .DESCRIPTION
        Each licence is matched to a Sherweb subscription the same way the scheduled decrease checks it when it
        runs, then handed to Add-SherwebScheduledLicenseRemoval. When several subscriptions match, the Sherweb
        integration settings pick the monthly (default) or annual one. Licences with no Sherweb match, and
        subscriptions that decrease cannot be scheduled for, are skipped with a result line.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        [Parameter(Mandatory = $true)]
        [string]$UserID,
        [string]$Username,
        # Licence SKU ids that stay assigned, so are not decreased.
        [string[]]$KeepLicenses = @(),
        $APIName = 'Offboard user',
        $Headers
    )

    try {
        $User = New-GraphGetRequest -uri "https://graph.microsoft.com/beta/users/$($UserID)?`$select=licenseAssignmentStates" -tenantid $TenantFilter
        $SkuIds = @(($User.licenseAssignmentStates | Where-Object { $_.state -eq 'Active' -and $_.skuId -notin $KeepLicenses }).skuId | Select-Object -Unique)
        if ($SkuIds.Count -eq 0) {
            return "No licences to remove for $Username, so no Sherweb decreases were scheduled."
        }
        $Subscriptions = @(Get-SherwebCurrentSubscription -TenantFilter $TenantFilter)
        $LicenseOverview = @(New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'LicenseOverview')
    } catch {
        if ($_.Exception.Message -eq 'No Sherweb mapping found') {
            $Message = "Skipped Sherweb licence decreases for $($Username): this tenant is not mapped to a Sherweb customer."
            Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -sev Warning
            return $Message
        }
        $ErrorMessage = Get-CippException -Exception $_
        $Message = "Failed to schedule Sherweb licence decreases for $($Username): $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -sev Error -LogData $ErrorMessage
        return $Message
    }

    $LicenseNames = @{}
    foreach ($Row in $LicenseOverview) { if ($Row.skuId -and $Row.License) { $LicenseNames[[string]$Row.skuId] = $Row.License } }
    $SubscriptionsBySku = @{}
    foreach ($Subscription in $Subscriptions) {
        $Matched = @(Get-SherwebLicenseMatch -ProductName $Subscription.productName -LicenseOverview $LicenseOverview)
        if ($Matched.Count -ne 1) { continue }
        $Key = [string]$Matched[0].skuId
        if (-not $SubscriptionsBySku[$Key]) { $SubscriptionsBySku[$Key] = [System.Collections.Generic.List[object]]::new() }
        $SubscriptionsBySku[$Key].Add($Subscription)
    }

    $TermPreference = $null
    foreach ($SkuId in $SkuIds) {
        $Name = $LicenseNames[[string]$SkuId] ?? $SkuId
        $Candidates = $SubscriptionsBySku[[string]$SkuId]
        if (-not $Candidates) {
            $Message = "Skipped Sherweb decrease for $($Name): no Sherweb subscription matches this licence, so it was not bought through Sherweb or cannot be matched."
            Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "Offboarding $($Username): $Message" -sev Warning
            $Message
            continue
        }
        $Subscription = $Candidates[0]
        if ($Candidates.Count -gt 1) {
            if (-not $TermPreference) {
                $ConfigTable = Get-CIPPTable -TableName Extensionsconfig
                $TermPreference = [string]((Get-CIPPAzDataTableEntity @ConfigTable).config | ConvertFrom-Json).Sherweb.DecreaseTermPreference.value
                if (-not $TermPreference) { $TermPreference = 'Monthly' }
            }
            # The preferred term first, then the earliest renewal.
            $Ranked = @($Candidates.Where({ $_.commitmentTerm.renewalConfiguration.renewalDate }) | Sort-Object { ($_.commitmentTerm.type -eq 'Monthly') -ne ($TermPreference -eq 'Monthly') }, { [datetime]$_.commitmentTerm.renewalConfiguration.renewalDate })
            if ($TermPreference -eq 'Skip' -or $Ranked.Count -eq 0) {
                $Reason = if ($TermPreference -eq 'Skip') { 'the Sherweb settings say not to choose between them' } else { 'none has a renewal date' }
                $Message = "Skipped Sherweb decrease for $($Name): more than one Sherweb subscription matches this licence ($(@($Candidates.sku) -join ', ')) and $Reason. Schedule the decrease from CSP License Management."
                Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "Offboarding $($Username): $Message" -sev Warning
                $Message
                continue
            }
            $Subscription = $Ranked[0]
        }
        try {
            $Result = Add-SherwebScheduledLicenseRemoval -TenantFilter $TenantFilter -SKU $Subscription.sku -Remove 1 -Headers $Headers
            Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "Offboarding $($Username): $Result" -sev Info
            $Result
        } catch [System.ArgumentException] {
            $Message = "Skipped Sherweb decrease for $($Name): $($_.Exception.Message)"
            Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -sev Warning
            $Message
        } catch {
            $ErrorMessage = Get-CippException -Exception $_
            $Message = "Failed to schedule Sherweb decrease for $($Name): $($ErrorMessage.NormalizedError)"
            Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -sev Error -LogData $ErrorMessage
            $Message
        }
    }
}
