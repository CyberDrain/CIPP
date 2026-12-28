function Get-CIPPBaselineDefenderWebContentFilteringState {
    <#
    .SYNOPSIS
        Prepare hook for DefenderWebContentFiltering: whether the chosen categories are blocked for all devices.
    .DESCRIPTION
        Grades by effect: every chosen category has to be blocked by a policy that covers all devices, whoever
        made it. CIPP's own policy, if there is one, also has to hold every known category, the chosen ones
        blocked and the rest audited. Carries the writes for the executor as an ungraded 'plan': PUT when
        CIPP's policy can be changed in place, DELETE and POST when it cannot, POST when there is none. On
        Defender for Business (one policy per tenant) a policy made elsewhere that is in the way is
        reported and nothing is planned. Reads only the DefenderWebFiltering cache.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param($Item, $TenantFilter)

    $PolicyName = 'CIPP Web Content Filtering'
    $Categories = Get-CIPPDefenderWebCategory
    $ByName = @{}
    foreach ($Category in $Categories) { $ByName[$Category.name] = $Category }

    $Chosen = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($Entry in @($Item.Variables.blockedCategories)) {
        $Name = "$($Entry.value ?? $Entry)"
        if (-not $Name) { continue }
        if (-not $ByName[$Name].blockable) {
            return @{ Current = $null; NoDataReason = "'$Name' is not a website category that can be blocked"; ConfigError = $true }
        }
        $null = $Chosen.Add($ByName[$Name].id)
    }
    if ($Chosen.Count -eq 0) {
        return @{ Current = $null; NoDataReason = 'no website category is selected, so there is nothing to block'; ConfigError = $true }
    }

    $Row = @(New-CIPPDbRequest -TenantFilter $TenantFilter -Type 'DefenderWebFiltering')[0]
    if (-not $Row) {
        return @{ Current = $null; NoDataReason = "the tenant's Defender web content filtering policies have not been collected" }
    }
    if ($Row.status -ne 'ok') {
        return @{ Current = $null; NoDataReason = "CIPP could not read the tenant's Defender web content filtering policies: $($Row.error)" }
    }

    $Own = $null
    $OtherNames = [System.Collections.Generic.List[string]]::new()
    $Covered = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($Policy in @($Row.policies)) {
        # PowerShell -ceq ignores zero-width characters in a different policy's name
        if ([string]::Equals($Policy.PolicyName, $PolicyName, [StringComparison]::Ordinal)) { $Own = $Policy } else { $OtherNames.Add("'$($Policy.PolicyName)'") }
        # An empty scope means all devices
        if (-not $Policy.RbacGroupIds.Count) {
            foreach ($Id in $Policy.BlockedCategoryIds) { $null = $Covered.Add($Id) }
        }
    }
    $NotBlocked = @(foreach ($Category in $Categories) { if ($Chosen.Contains($Category.id) -and -not $Covered.Contains($Category.id)) { $Category.name } })

    $OwnBlocked = [System.Collections.Generic.HashSet[int]]::new()
    $OwnAudited = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($Id in $Own.BlockedCategoryIds) { $null = $OwnBlocked.Add($Id) }
    foreach ($Id in $Own.AuditCategoryIds) { $null = $OwnAudited.Add($Id) }
    $ExtraBlocked = @(foreach ($Category in $Categories) { if ($OwnBlocked.Contains($Category.id) -and -not $Chosen.Contains($Category.id)) { $Category.name } })

    $CippPolicy = 'Nothing to change'
    $InPlace = $false
    if ($Own) {
        $Missing = $Categories.Where({ -not $OwnBlocked.Contains($_.id) -and -not $OwnAudited.Contains($_.id) }, 'First').Count
        $Twice = $OwnBlocked.Overlaps($OwnAudited)
        $Unmapped = $false
        foreach ($Id in [int[]]@($OwnBlocked; $OwnAudited)) {
            if ($null -eq $Own.IndicatorValueIdMappings."$Id") { $Unmapped = $true }
        }
        # PUT only moves categories the policy already holds
        $InPlace = -not ($Own.RbacGroupIds.Count -or $Missing -or $Twice -or $Unmapped)
        $CippPolicy = if ($Own.RbacGroupIds.Count) {
            'Only covers some device groups'
        } elseif ($Twice) {
            'Lists a category as both blocked and audited'
        } elseif ($Missing) {
            'Does not hold every category'
        } elseif ($ExtraBlocked.Count -or $Categories.Where({ $Chosen.Contains($_.id) -and -not $OwnBlocked.Contains($_.id) }, 'First').Count) {
            'Blocks different categories'
        } else {
            'Nothing to change'
        }
    } elseif ($NotBlocked.Count) {
        $CippPolicy = 'Not created'
    }

    $Expected = [PSCustomObject]@{ notBlocked = @(); blockedButNotSelected = @(); cippPolicy = 'Nothing to change' }
    $Current = [PSCustomObject]@{ notBlocked = $NotBlocked; blockedButNotSelected = $ExtraBlocked; cippPolicy = $CippPolicy }
    $Changes = $NotBlocked.Count -gt 0 -or $CippPolicy -ne 'Nothing to change'

    if ($Changes -and -not $Own -and $OtherNames.Count -and $Row.defenderForBusiness) {
        $Expected.PSObject.Properties.Add([psnoteproperty]::new('otherPolicy', 'None in the way'))
        $Current.PSObject.Properties.Add([psnoteproperty]::new('otherPolicy', "$($OtherNames -join ', ') does not block the chosen categories and Defender for Business allows one policy per tenant. Block them in that policy, or remove it under Security > Defender > Web Content Filtering."))
        $Changes = $false
    }

    $Plan = @(if ($Changes) {
            $Blocked = [System.Collections.Generic.List[int]]::new()
            $Audited = [System.Collections.Generic.List[int]]::new()
            foreach ($Category in $Categories) {
                if ($Chosen.Contains($Category.id)) { $Blocked.Add($Category.id) } else { $Audited.Add($Category.id) }
            }
            # A category CIPP does not know stays in the list it is in
            $Known = [System.Collections.Generic.HashSet[int]]::new([int[]]$Categories.id)
            foreach ($Id in $OwnBlocked) { if (-not $Known.Contains($Id)) { $Blocked.Add($Id) } }
            foreach ($Id in $OwnAudited) { if (-not $Known.Contains($Id) -and -not $OwnBlocked.Contains($Id)) { $Audited.Add($Id) } }
            $Blocked.Sort()
            $Audited.Sort()
            $Body = [ordered]@{ PolicyName = $PolicyName; BlockedCategoryIds = $Blocked.ToArray(); AuditCategoryIds = $Audited.ToArray(); RbacGroupIds = @() }

            if ($InPlace) {
                $Body.IndicatorValueIdMappings = $Own.IndicatorValueIdMappings
                $Body.CreatedBy = $Own.CreatedBy
                $Body.LastUpdateTime = $Own.LastUpdateTime
                @{ method = 'PUT'; host = $Row.portalHost; body = $Body }
            } else {
                if ($Own) { @{ method = 'DELETE'; host = $Row.portalHost; body = $Own } }
                @{ method = 'POST'; host = $Row.portalHost; body = $Body }
            }
        })
    $Current.PSObject.Properties.Add([psnoteproperty]::new('plan', $Plan))

    @{ Expected = $Expected; Current = $Current }
}
