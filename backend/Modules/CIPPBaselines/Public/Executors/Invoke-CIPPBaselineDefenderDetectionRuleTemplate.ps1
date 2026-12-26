function Invoke-CIPPBaselineDefenderDetectionRuleTemplate {
    <#
    .SYNOPSIS
        DefenderDetectionRuleTemplate executor: creates the missing rule or updates it in place
    .DESCRIPTION
        Writes from what the prepare hook read in the cache and never reads. A missing rule is created switched on.
        A rule that differs gets one PATCH with the whole template and no response actions: never delete and create,
        because a new rule runs over the past 30 days again. Microsoft can leave a re-created rule out of its list for
        a while, so a create refused as a duplicate is followed by that PATCH on this template's own id. A conflict or
        a rule Microsoft switched off is thrown with its reason. Microsoft's refusal is thrown in one sentence.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Remediate,
        $TenantFilter,
        $Current
    )

    if ($null -eq $Current) { throw "Nothing was written: CIPP has not read the custom detections of $TenantFilter yet." }
    $Open = @(@($Current.nonCompliantDetectionRules).Where({ $_ }))
    if ($Open.Count -eq 0) { return [PSCustomObject]@{ Changed = $false } }
    $Plan = $Current.remediation
    if (-not $Plan) { throw "$($Open[0].Reason)" }

    $Template = $Plan.template
    $Alert = [ordered]@{
        title              = $Template.alertTitle
        description        = $Template.alertDescription
        severity           = $Template.severity
        recommendedActions = "$($Template.recommendedActions)"
        tactics            = @($Template.tactics)
        entityMappings     = $Template.entityMappings
    }
    if ($Template.customDetails) { $Alert.customDetails = $Template.customDetails }
    $List = 'https://graph.microsoft.com/v1.0/security/rules/detectionRules'
    foreach ($Method in ($Plan.method -eq 'POST' ? @('POST', 'PATCH') : @('PATCH'))) {
        $Action = [ordered]@{ alertTemplate = $Alert }
        $Body = [ordered]@{
            displayName    = $Template.displayName
            status         = 'enabled'
            queryCondition = @{ queryText = $Template.queryText }
            schedule       = @{ frequency = $Template.frequency }
        }
        if ($Method -eq 'PATCH') {
            $Uri = "$List/$([uri]::EscapeDataString($Plan.ruleId))"
            # An empty object removes every response action; null is ignored.
            $Action.automatedActions = @{}
            if ($Plan.clearDeviceScope) { $Action.organizationalScope = @{ deviceGroups = @() } }
        } else {
            $Uri = $List
            $Body.Insert(0, 'id', $Plan.ruleId)
        }
        $Body.detectionAction = $Action
        $Json = [CIPP.CippJson]::ToJson($Body, 20) ?? (ConvertTo-Json -InputObject $Body -Depth 20 -Compress)
        # New-GraphPOSTRequest replaces %variables% in the body, and a query may hold percent signs of its own.
        $Json = $Json.Replace('%', '\u0025')

        try {
            $null = New-GraphPOSTRequest -uri $Uri -tenantid $TenantFilter -type $Method -body $Json -AsApp $true
            break
        } catch {
            $Reason = (Get-CippException -Exception $_).NormalizedError
            if ($Method -eq 'POST' -and $Reason -match 'already exists') { continue }
            # A PATCH that follows a refused create means the clash is not with this template's own rule.
            $Said = if ($Method -ne $Plan.method) {
                "A rule with that ID, name or alert title exists already in $TenantFilter. Sync the Defender Custom Detections data and run the baseline again."
            } elseif ($Reason -match "Failed to resolve table or column expression named '([^']+)'") {
                "This tenant has no table $($Matches[1]), so the rule cannot run here: the licence or the connector that fills it is missing."
            } elseif ($Reason -match 'CustomDetection\.Read|API required (scopes|roles)') {
                "CIPP can't manage this tenant's custom detections yet. Refresh the tenant's permissions (CPV), then try again. A new permission can take up to an hour to work."
            } else {
                $Reason
            }
            throw "Custom detection '$($Template.displayName)' was not $($Plan.method -eq 'POST' ? 'created' : 'updated') in $TenantFilter. $Said"
        }
    }
    Write-LogMessage -API 'Baselines' -tenant $TenantFilter -message "$($Method -eq 'POST' ? 'Created' : 'Updated') Defender custom detection '$($Template.displayName)' in $TenantFilter from its template (rule id $($Plan.ruleId))." -Sev 'Info'
}
