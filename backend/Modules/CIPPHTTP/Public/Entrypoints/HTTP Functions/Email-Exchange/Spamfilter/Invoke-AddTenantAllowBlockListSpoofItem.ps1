function Invoke-AddTenantAllowBlockListSpoofItem {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Exchange.SpamFilter.ReadWrite
    .DESCRIPTION
        Allows or blocks a spoofed sender pair (the sender shown in From and the server infrastructure that sends it) in the Exchange Online tenant allow/block list of one or more tenants. A pair a tenant already has is left as it is.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers

    $TenantID = $Request.Body.tenantID.value ?? $Request.Body.tenantID
    # The email address or domain shown in From, or * for any
    $SpoofedUser = "$($Request.Body.SpoofedUser)".Trim()
    # Reverse DNS domain, IP address with /24 or verified DKIM domain of the sending server, or * for any
    $SendingInfrastructure = "$($Request.Body.SendingInfrastructure)".Trim()
    # Internal for the tenant's own domains, External for everyone else's
    $SpoofType = [string]$Request.Body.SpoofType
    # Allow or Block
    $Action = [string]$Request.Body.Action

    $Refusal = if (-not $TenantID) {
        'Select at least one tenant.'
    } elseif (-not $SpoofedUser) {
        'Enter the spoofed sender: the address or domain shown in From, or *.'
    } elseif (-not $SendingInfrastructure) {
        'Enter the sending infrastructure: the sending server''s domain or its IP address with /24, or *.'
    } elseif ($SpoofedUser -eq '*' -and $SendingInfrastructure -eq '*') {
        'Use * for the spoofed sender or for the sending infrastructure, not for both.'
    } elseif ($SendingInfrastructure -match '^\d{1,3}(\.\d{1,3}){3}(/(?!24$)\d+)?$') {
        'Write an IP address with /24, for example 192.168.100.100/24.'
    } elseif ($SpoofType -notin @('Internal', 'External')) {
        'Choose whether the spoofed sender is internal or external.'
    } elseif ($Action -notin @('Allow', 'Block')) {
        'Choose whether the pair is allowed or blocked.'
    }
    if ($Refusal) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = $Refusal }
            })
    }

    if ($TenantID -eq 'AllTenants') {
        $Tenants = (Get-Tenants).defaultDomainName
    } elseif ($TenantID -is [array]) {
        $Tenants = $TenantID
    } else {
        $Tenants = @($TenantID)
    }

    $Pair = "$SpoofedUser sent by $SendingInfrastructure ($SpoofType)"
    $Results = [System.Collections.Generic.List[object]]::new()
    $Failed = 0
    foreach ($Tenant in $Tenants) {
        try {
            $Existing = $null
            foreach ($Item in (New-ExoRequest -tenantid $Tenant -cmdlet 'Get-TenantAllowBlockListSpoofItems')) {
                if ($Item.SpoofedUser -eq $SpoofedUser -and $Item.SendingInfrastructure -eq $SendingInfrastructure -and $Item.SpoofType -eq $SpoofType) {
                    $Existing = $Item
                    break
                }
            }

            if (-not $Existing) {
                $null = New-ExoRequest -tenantid $Tenant -cmdlet 'New-TenantAllowBlockListSpoofItems' -cmdParams @{
                    Identity              = 'default'
                    Action                = $Action
                    SpoofedUser           = $SpoofedUser
                    SendingInfrastructure = $SendingInfrastructure
                    SpoofType             = $SpoofType
                }
                $Result = "Added the $($Action.ToLower()) pair $Pair for $Tenant."
                $State = 'success'
            } elseif ($Existing.Action -eq $Action) {
                $Result = "The $($Action.ToLower()) pair $Pair is already on the list for $Tenant."
                $State = 'success'
            } else {
                $Result = "Not added for $Tenant because the pair $Pair is already on the list as $($Existing.Action). Change its action in the list instead."
                $State = 'warning'
            }
            $Results.Add(@{ resultText = $Result; state = $State })
            Write-LogMessage -headers $Headers -API $APIName -tenant $Tenant -message $Result -Sev ($State -eq 'warning' ? 'Warning' : 'Info')
        } catch {
            $Failed++
            $ErrorMessage = Get-CippException -Exception $_
            $Result = "Failed to add the $($Action.ToLower()) pair $Pair for $Tenant. Error: $($ErrorMessage.NormalizedError)"
            $Results.Add(@{ resultText = $Result; state = 'error' })
            Write-LogMessage -headers $Headers -API $APIName -tenant $Tenant -message $Result -Sev 'Error' -LogData $ErrorMessage
        }
    }

    return ([HttpResponseContext]@{
            StatusCode = Get-CippBulkStatusCode -Total @($Tenants).Count -Failed $Failed
            Body       = @{ Results = @($Results) }
        })
}
