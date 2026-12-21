function Get-CIPPBaselineCopilotSpendingPolicyState {
    <#
    .SYNOPSIS
        Prepare hook for CopilotSpendingPolicy: does the all-users spending policy match the configuration.
    .DESCRIPTION
        Targets the all-users policy named PolicyName, otherwise the first all-users policy. Alerts are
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
    $AllUsers = $Policies.Where({ $_.scope -eq 'allUsers' })
    $Policy = $AllUsers.Where({ $_.displayName -eq $Name }, 'First')[0] ?? @($AllUsers)[0]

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
