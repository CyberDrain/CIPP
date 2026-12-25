function Import-CIPPDefenderIndicator {
    <#
    .SYNOPSIS
        Imports up to 500 Defender indicators into one tenant and matches Defender's reply to each value
    .DESCRIPTION
        Emits one object per value with State Accepted (with the indicator Id), Refused (with Defender's Reason) or
        Unconfirmed. Throws when the call itself fails. The percent escape keeps CIPP variable expansion away from
        the values.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        [Parameter(Mandatory = $true)]
        [string[]]$Values,
        [Parameter(Mandatory = $true)]
        [hashtable]$Template
    )

    $Body = @{ Indicators = @(foreach ($Value in $Values) { $Template + @{ indicatorValue = $Value } }) } | ConvertTo-Json -Compress -Depth 5
    $Body = $Body.Replace('%', '\u0025')
    $Reply = New-GraphPOSTRequest -uri 'https://api.securitycenter.microsoft.com/api/indicators/import' -tenantid $TenantFilter -body $Body -scope 'https://api.securitycenter.microsoft.com/.default' -AsApp $true

    $Replies = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
    foreach ($Item in @($Reply.value)) {
        $Key = "$($Item.indicator)".Trim().ToLowerInvariant()
        if (-not $Replies.ContainsKey($Key)) { $Replies[$Key] = [System.Collections.Generic.List[object]]::new() }
        $Replies[$Key].Add($Item)
    }
    foreach ($Value in $Values) {
        $Item = $Replies[$Value]
        if ($null -eq $Item -or $Item.Count -ne 1 -or $Item[0].isFailed -isnot [bool] -or (-not $Item[0].isFailed -and -not $Item[0].id)) {
            [pscustomobject]@{ Value = $Value; State = 'Unconfirmed'; Id = $null; Reason = $null }
        } elseif ($Item[0].isFailed) {
            [pscustomobject]@{ Value = $Value; State = 'Refused'; Id = $null; Reason = $Item[0].failureReason ?? 'no reason given' }
        } else {
            [pscustomobject]@{ Value = $Value; State = 'Accepted'; Id = "$($Item[0].id)"; Reason = $null }
        }
    }
}
