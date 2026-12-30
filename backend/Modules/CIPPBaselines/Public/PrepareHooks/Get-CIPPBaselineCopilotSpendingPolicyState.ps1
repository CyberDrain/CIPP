function Get-CIPPBaselineCopilotSpendingPolicyState {
    <#
    .SYNOPSIS
        Prepare hook for CopilotSpendingPolicy: does the spending policy match the configuration.
    .DESCRIPTION
        All users targets the all-users policy named PolicyName, otherwise the first all-users policy.
        Specific groups targets the group policy named PolicyName and grades its groups too. Alerts are
        only graded when configured.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $Policies = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'CopilotSpendingPolicies')
    if ($Policies.Count -eq 0 -and -not (Test-CIPPBaselineCacheCollected -TenantFilter $TenantFilter -Type 'CopilotSpendingPolicies')) {
        return @{ Current = $null }
    }

    $V = $Item.Variables
    $Name = "$($V.PolicyName)".Trim()
    $Scope = if ("$($V.Scope.value ?? $V.Scope)" -eq 'selectedGroups') { 'selectedGroups' } else { 'allUsers' }
    $Wanted = @()
    if ($Scope -eq 'selectedGroups') {
        $GroupNames = @(foreach ($GroupName in "$($V.Groups)".Split(',')) { if ($GroupName.Trim()) { $GroupName.Trim() } })
        if ($GroupNames.Count -eq 0) { return @{ Current = $null; NoDataReason = 'no groups are named for the spending policy'; ConfigError = $true } }
        $Lookup = Resolve-CIPPBaselineDirectoryReference -TenantFilter $TenantFilter -Kind Group -Reference $GroupNames
        if ($Lookup.Reason) { return @{ Current = $null; NoDataReason = $Lookup.Reason; ConfigError = $Lookup.Failed.Count -eq 0 } }
        $WantedIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $Wanted = @(foreach ($GroupName in $GroupNames) { foreach ($Group in $Lookup.Matches[$GroupName]) { if ($WantedIds.Add("$($Group.id)")) { $Group } } })
    }
    $InScope = $Policies.Where({ $_.scope -eq $Scope })
    $Policy = $InScope.Where({ $_.displayName -eq $Name }, 'First')[0]
    # Only one all-users policy applies, so a differently named one is the policy to grade; group policies are matched by name.
    if (-not $Policy -and $Scope -eq 'allUsers') { $Policy = @($InScope)[0] }

    $Limits = @{}
    foreach ($Key in 'PeriodLimit', 'PerUserLimit') {
        $Value = "$($V.$Key)".Trim()
        $Limits[$Key] = if ($Value -ne '' -and $null -ne ($Value -as [double])) { "$([double]$Value)" } else { '' }
    }
    $Services = @(@(foreach ($Service in @($V.Services)) { "$($Service.value ?? $Service)" }).Where({ $_ }) | Sort-Object -Unique)
    $Thresholds = ("$($V.AlertThresholds)" -split '[,;\s]+').Where({ $_ }) -join ', '
    $Recipients = @(@(foreach ($User in @($V.AlertRecipients)) { "$($User.value ?? $User)".ToLower() }).Where({ $_ }) | Sort-Object -Unique)

    $Expected = [ordered]@{
        policyExists    = $true
        periodLimit     = $Limits.PeriodLimit
        perUserLimit    = $Limits.PerUserLimit
        enabledServices = $Services -join ','
    }
    $Current = [ordered]@{
        policyExists    = [bool]$Policy
        periodLimit     = if ($Policy) { if ("$($Policy.periodLimit)" -ne '') { "$([double]$Policy.periodLimit)" } else { '' } }
        perUserLimit    = if ($Policy) { if ("$($Policy.perUserLimit)" -ne '') { "$([double]$Policy.perUserLimit)" } else { '' } }
        enabledServices = if ($Policy) { @(@($Policy.enabledServices) | Sort-Object -Unique) -join ',' }
    }
    if ($Scope -eq 'selectedGroups') {
        $Expected.assignedGroups = @(@(foreach ($Group in $Wanted) { "$($Group.displayName)" }) | Sort-Object) -join ', '
        $Current.assignedGroups = @(@(foreach ($Group in @($Policy.assignedGroups)) { if ($Group) { "$($Group.label)" } }) | Sort-Object) -join ', '
    }
    if ($Thresholds) {
        $Expected.alertsEnabled = $true
        $Expected.alertThresholds = $Thresholds
        $Current.alertsEnabled = [bool]$Policy.alertsEnabled
        $Current.alertThresholds = "$($Policy.alertThresholds)"
    }
    if ($Recipients.Count) {
        $Expected.alertRecipients = $Recipients -join ','
        $Current.alertRecipients = @(@(foreach ($User in @($Policy.recipients)) { "$($User.label)".ToLower() }) | Sort-Object -Unique) -join ','
    }

    # Carried for the executor; only Expected's keys are graded.
    $Current.policyId = $Policy.id
    $Current.desired = @{
        policyName      = $Name
        scope           = $Scope
        assignedGroups  = @(foreach ($Group in $Wanted) { "$($Group.id)" })
        periodLimit     = $Limits.PeriodLimit
        perUserLimit    = $Limits.PerUserLimit
        enabledServices = $Services
        alertThresholds = $Thresholds
        recipients      = $Recipients
    }

    @{
        Expected = [PSCustomObject]$Expected
        Current  = [PSCustomObject]$Current
    }
}
