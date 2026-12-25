function Set-CIPPDefenderDetectionRule {
    <#
    .SYNOPSIS
        Switches Microsoft Defender XDR custom detection rules on or off, or removes them, in one tenant
    .DESCRIPTION
        Sends one tenant's changes through the Graph batch endpoint with the application token and returns one result
        per rule. The only property it ever writes is status. Logs every outcome.
    .PARAMETER TenantFilter
        The tenant that holds the rules
    .PARAMETER Rules
        The rules to change, each with an id and optionally a name for the results
    .PARAMETER Status
        enabled switches the rules on, disabled switches them off
    .PARAMETER Remove
        Deletes the rules instead. A rule that is already gone counts as removed
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        [Parameter(Mandatory = $true)]
        [object[]]$Rules,
        [Parameter(Mandatory = $true, ParameterSetName = 'Status')]
        [ValidateSet('enabled', 'disabled')]
        [string]$Status,
        [Parameter(Mandatory = $true, ParameterSetName = 'Remove')]
        [switch]$Remove,
        $Headers,
        [string]$APIName = 'DefenderDetectionRule'
    )

    $Verb, $Done, $From = if ($Remove) { 'remove', 'Removed', 'from' } elseif ($Status -eq 'enabled') { 'switch on', 'Switched on', 'in' } else { 'switch off', 'Switched off', 'in' }
    $Requests = @(for ($i = 0; $i -lt $Rules.Count; $i++) {
            $Item = @{ id = "$i"; method = 'DELETE'; url = "security/rules/detectionRules/$([uri]::EscapeDataString($Rules[$i].id))" }
            if (-not $Remove) {
                $Item.method = 'PATCH'
                $Item.body = @{ status = $Status }
                $Item.headers = @{ 'Content-Type' = 'application/json' }
            }
            $Item
        })

    $Responses = @{}
    foreach ($Response in (New-GraphBulkRequest -tenantid $TenantFilter -Requests $Requests -Version 'v1.0' -asapp $true)) {
        $Responses["$($Response.id)"] = $Response
    }

    for ($i = 0; $i -lt $Rules.Count; $i++) {
        $Name = $Rules[$i].name ? $Rules[$i].name : $Rules[$i].id
        $Response = $Responses["$i"]
        $Code = [int]$Response.status
        $State = 'success'
        $Severity = 'Info'
        if ($Code -ge 200 -and $Code -lt 300) {
            $Text = "$Done $Name $From $TenantFilter."
        } elseif ($Code -eq 404 -and $Remove) {
            $Text = "$Name was already removed from $TenantFilter."
        } else {
            $State = 'error'
            $Severity = $Code -in 400, 404 ? 'Warning' : 'Error'
            $Reason = $Response.body.error.message
            $Text = if (-not $Response) {
                "Could not $Verb $Name $From $TenantFilter`: Microsoft did not answer. Refresh the list to see whether it changed."
            } elseif ($Code -eq 404 -or $Reason -match 'DisplayName field is required') {
                "$Name no longer exists in $TenantFilter."
            } elseif ($Reason -match 'CustomDetection\.Read|API required (scopes|roles)') {
                "Could not $Verb $Name $From $TenantFilter`: CIPP can't manage this tenant's custom detections yet. Refresh the tenant's permissions (CPV), then try again. A new permission can take up to an hour to work."
            } else {
                "Could not $Verb $Name $From $TenantFilter`: $($Reason ? (Get-NormalizedError -message $Reason) : "Microsoft returned status $Code")"
            }
        }
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "$Text (rule id $($Rules[$i].id))" -sev $Severity -LogData $Response.body.error
        [pscustomobject]@{ resultText = $Text; state = $State }
    }
}
