function Invoke-ListCopilotCreditUsage {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.AI.Read
    .SYNOPSIS
        Lists Microsoft 365 Copilot credit consumption by service, funding, user or group
    .DESCRIPTION
        Returns Copilot credits used per service, user or security group for one UTC day, or per funding
        source for one month.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter
    # Which breakdown to return
    $Report = switch ($Request.Query.report) {
        'service' { 'service' }
        'funding' { 'funding' }
        'users' { 'users' }
        'groups' { 'groups' }
    }
    # Day to report as YYYY-MM-DD (UTC, before today); defaults to yesterday. Not used by funding.
    $DateText = $Request.Query.date
    # Month to report as YYYY-MM; defaults to the current month. Only used by funding.
    $MonthText = $Request.Query.month

    $Today = [datetime]::UtcNow.Date
    $Day = if ($DateText) { [datetime]::MinValue } else { $Today.AddDays(-1) }
    $Month = if ($MonthText) { [datetime]::MinValue } else { $Today }
    $Invalid = if (-not $Report) {
        'report must be service, funding, users or groups'
    } elseif (($DateText -and -not [datetime]::TryParseExact($DateText, 'yyyy-MM-dd', [cultureinfo]::InvariantCulture, 'None', [ref]$Day)) -or $Day -ge $Today) {
        "Choose a day before $($Today.ToString('yyyy-MM-dd')) (UTC). Microsoft reports a day's usage once it is over."
    } elseif ($MonthText -and -not [datetime]::TryParseExact($MonthText, 'yyyy-MM', [cultureinfo]::InvariantCulture, 'None', [ref]$Month)) {
        'month must be YYYY-MM'
    }
    if ($Invalid) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = $Invalid }
            })
    }

    $Base = 'https://graph.microsoft.com/beta/copilot/costManagement/usageReports'
    $Window = 'startDate={0:yyyy-MM-dd}&endDate={1:yyyy-MM-dd}' -f $Day, $Day.AddDays(1)
    try {
        $Uri = switch ($Report) {
            'service' { "$Base/serviceUsageRecords?$Window&`$orderby=consumedQuantity desc&`$top=100" }
            'funding' { "$Base/fundingUsageRecords?month={0:yyyy-MM}" -f $Month }
            'users' { "$Base/userUsageRecords?$Window&`$orderby=consumedQuantity desc&`$top=100" }
            'groups' { "$Base/groupUsageRecords?$Window&`$orderby=consumedQuantity desc&`$top=100" }
        }
        $Rows = try {
            @(New-GraphGetRequest -uri $Uri -tenantid $TenantFilter -AsApp $true)
        } catch {
            # Graph answers 404 when nothing was used in the period.
            if ($_.Exception.Message -notmatch 'no represented usage|usageDataUnavailable') { throw }
            @()
        }

        $Names = @{}
        $Ids = @(foreach ($Row in $Rows) { $Id = $Row.userId ?? $Row.groupId; if ($Id) { $Id } })
        for ($i = 0; $i -lt $Ids.Count; $i += 1000) {
            $Chunk = $Ids[$i..([Math]::Min($i + 999, $Ids.Count - 1))]
            $Body = [CIPP.CippJson]::ToJson(@{ ids = @($Chunk) }, 3) ?? (ConvertTo-Json -InputObject @{ ids = @($Chunk) } -Compress)
            foreach ($Object in @(New-GraphPOSTRequest -uri 'https://graph.microsoft.com/v1.0/directoryObjects/getByIds?$select=id,displayName,userPrincipalName' -tenantid $TenantFilter -AsApp $true -type POST -body $Body)) {
                $Names[$Object.id] = $Object
            }
        }

        $Results = foreach ($Row in $Rows) {
            switch ($Report) {
                'service' { [PSCustomObject]@{ serviceId = $Row.serviceId; consumedQuantity = $Row.consumedQuantity; unit = $Row.unit } }
                'funding' { [PSCustomObject]@{ fundingClass = switch ($Row.fundingClass) { 'prepaid' { 'Prepaid credits' } 'payAsYouGo' { 'Pay-as-you-go' } 'overage' { 'Overage (used beyond prepaid, not billed)' } 'nonBillable' { 'Not billable' } default { $Row.fundingClass } }; consumedQuantity = $Row.consumedQuantity; unit = $Row.unit; lastUpdated = $Row.dataStatus.latestSourceDateTime } }
                'users' {
                    $User = $Names[$Row.userId]
                    [PSCustomObject]@{ displayName = $User.displayName ?? $Row.userId; userPrincipalName = $User.userPrincipalName; userId = $Row.userId; consumedQuantity = $Row.consumedQuantity; sessionCount = $Row.sessionCount; unit = $Row.unit }
                }
                'groups' { [PSCustomObject]@{ displayName = $Names[$Row.groupId].displayName ?? $Row.groupId; groupId = $Row.groupId; consumedQuantity = $Row.consumedQuantity; sessionCount = $Row.sessionCount; unit = $Row.unit } }
            }
        }
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Results = $ErrorMessage.NormalizedError
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        Write-LogMessage -API 'CopilotCostManagement' -tenant $TenantFilter -message "Could not read Copilot $Report usage. Error: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @($Results)
        })
}
