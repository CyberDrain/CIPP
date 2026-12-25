function Get-CIPPDefenderDetectionRule {
    <#
    .SYNOPSIS
        Reads every Microsoft Defender XDR custom detection rule in a tenant
    .DESCRIPTION
        Follows every page of /security/rules/detectionRules with the application token and emits one slim hashtable per
        rule: its definition and status, never query results or alerts. Microsoft's empty lists are left out.
        Throws when any page fails, so a caller never acts on a partial list.
    .PARAMETER TenantFilter
        The tenant to read rules from
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter
    )

    try {
        # no $top: a page size can end the list after its first page
        $Rules = New-GraphGetRequest -uri 'https://graph.microsoft.com/v1.0/security/rules/detectionRules' -tenantid $TenantFilter -AsApp $true
    } catch {
        if ($_.Exception.Message -match 'CustomDetection\.Read|API required (scopes|roles)') {
            throw "CIPP can't read this tenant's custom detections yet. Refresh the tenant's permissions (CPV), then try again. A new permission can take up to an hour to work."
        }
        throw
    }

    foreach ($Rule in $Rules) {
        if (-not $Rule.id) { throw 'Microsoft returned a custom detection rule without an id' }
        $Alert = $Rule.detectionAction.alertTemplate
        $Actions = @(foreach ($Action in $Rule.detectionAction.automatedActions.PSObject.Properties) {
                if ($Action.Name -notlike '@*' -and $Action.Value) { $Action.Name }
            })
        $Row = @{
            id                   = "$($Rule.id)"
            displayName          = $Rule.displayName
            whatItDoes           = $Rule.description ? $Rule.description : $Alert.description
            severity             = $Alert.severity
            status               = $Rule.status
            state                = switch ($Rule.status) {
                'enabled' { 'On' }
                'disabled' { 'Off' }
                'autoDisabled' { 'Switched off by Microsoft' }
                default { $_ }
            }
            frequency            = $Rule.schedule.frequency
            runs                 = switch ($Rule.schedule.frequency) {
                'PT0S' { 'Near real time' }
                'PT1H' { 'Every hour' }
                'PT3H' { 'Every 3 hours' }
                'PT12H' { 'Every 12 hours' }
                { $_ -in 'PT24H', 'P1D' } { 'Every 24 hours' }
                default { $_ }
            }
            automaticActions     = $Actions.Count -gt 0
            alertTitle           = $Alert.title
            alertDescription     = $Alert.description
            queryText            = $Rule.queryCondition.queryText
            createdBy            = $Rule.createdBy
            createdDateTime      = $Rule.createdDateTime
            lastModifiedBy       = $Rule.lastModifiedBy
            lastModifiedDateTime = $Rule.lastModifiedDateTime
        }
        if ($Alert.recommendedActions) { $Row.recommendedActions = $Alert.recommendedActions }
        if ($Alert.tactics) { $Row.tactics = $Alert.tactics }
        if ($Alert.customDetails) { $Row.customDetails = $Alert.customDetails }
        # Microsoft answers a list for every entity type, nearly all empty.
        $Mappings = [ordered]@{}
        foreach ($Type in $Alert.entityMappings.PSObject.Properties) {
            if ($Type.Value -is [array] -and $Type.Value.Count) { $Mappings[$Type.Name] = $Type.Value }
        }
        if ($Mappings.PSBase.Count) { $Row.entityMappings = $Mappings }
        if ($Actions.Count) { $Row.automatedActionNames = $Actions }
        $DeviceGroups = @(foreach ($Group in $Rule.detectionAction.organizationalScope.deviceGroups) { if ($Group) { "$Group" } })
        if ($DeviceGroups.Count) { $Row.deviceGroups = $DeviceGroups }
        $Row
    }
}
