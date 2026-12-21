function Invoke-AddTenantAllowBlockList {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Exchange.SpamFilter.ReadWrite
    .DESCRIPTION
        Adds entries to the Exchange Online tenant allow/block list of one or more tenants. Entries a tenant already has are left as they are.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers

    $BlockListObject = $Request.Body
    $TenantID = $Request.Body.tenantID.value ?? $Request.Body.tenantID
    $ListType = [string]$BlockListObject.listType
    $ListMethod = [string]$BlockListObject.listMethod

    if ($ListMethod -notin @('Allow', 'Block')) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'Choose whether the entries are allowed or blocked.' }
            })
    }

    if ($TenantID -eq 'AllTenants') {
        $Tenants = (Get-Tenants).defaultDomainName
    } elseif ($TenantID -is [array]) {
        $Tenants = $TenantID
    } else {
        $Tenants = @($TenantID)
    }

    $Seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $RawEntries = $BlockListObject.entries -is [array] ? $BlockListObject.entries : $BlockListObject.entries -split '[,;]'
    $Entries = foreach ($Entry in $RawEntries) {
        $Entry = $Entry.Trim()
        if ($Entry -and $Seen.Add($Entry)) { $Entry }
    }
    if (-not $Entries) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'Enter at least one entry to add.' }
            })
    }

    $Results = [System.Collections.Generic.List[object]]::new()
    $Failed = 0
    foreach ($Tenant in $Tenants) {
        try {
            # Exchange rejects the whole request when one entry already exists, so only new entries are sent.
            $SameAction = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            $OtherAction = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            $ExistingItems = New-ExoRequest -tenantid $Tenant -cmdlet 'Get-TenantAllowBlockListItems' -cmdParams @{ ListType = $ListType }
            foreach ($Item in $ExistingItems) {
                if ($Item.Action -eq $ListMethod) { $null = $SameAction.Add($Item.Value) } else { $null = $OtherAction.Add($Item.Value) }
            }

            $NewEntries = [System.Collections.Generic.List[string]]::new()
            $Present = [System.Collections.Generic.List[string]]::new()
            $Conflicts = [System.Collections.Generic.List[string]]::new()
            foreach ($Entry in $Entries) {
                if ($SameAction.Contains($Entry)) {
                    $Present.Add($Entry)
                } elseif ($OtherAction.Contains($Entry)) {
                    $Conflicts.Add($Entry)
                } else {
                    $NewEntries.Add($Entry)
                }
            }

            if ($NewEntries.Count -gt 0) {
                $ExoRequest = @{
                    tenantid  = $Tenant
                    cmdlet    = 'New-TenantAllowBlockListItems'
                    cmdParams = @{
                        Entries     = @($NewEntries)
                        ListType    = $ListType
                        Notes       = [string]$BlockListObject.notes
                        $ListMethod = $true
                    }
                }

                if ($BlockListObject.NoExpiration -eq $true) {
                    $ExoRequest.cmdParams.NoExpiration = $true
                } elseif ($BlockListObject.RemoveAfter -eq $true) {
                    $ExoRequest.cmdParams.RemoveAfter = 45
                }

                $null = New-ExoRequest @ExoRequest
            }

            $Result = @(
                if ($NewEntries.Count -gt 0) { "Added $($NewEntries -join ', ') to the $ListType $ListMethod list for $Tenant." }
                if ($Present.Count -gt 0) { "Already on the $ListType $ListMethod list for ${Tenant}: $($Present -join ', ')." }
                if ($Conflicts.Count -gt 0) { "Not added for $Tenant because the opposite action already exists: $($Conflicts -join ', '). Remove the existing entry first to $($ListMethod.ToLower()) it." }
            ) -join ' '
            $State = $Conflicts.Count -gt 0 ? 'warning' : 'success'
            $Results.Add(@{ resultText = $Result; state = $State })
            Write-LogMessage -headers $Headers -API $APIName -tenant $Tenant -message $Result -Sev ($Conflicts.Count -gt 0 ? 'Warning' : 'Info')
        } catch {
            $Failed++
            $ErrorMessage = Get-CippException -Exception $_
            $Result = "Failed to add $ListType $ListMethod entries for $Tenant. Error: $($ErrorMessage.NormalizedError)"
            $Results.Add(@{ resultText = $Result; state = 'error' })
            Write-LogMessage -headers $Headers -API $APIName -tenant $Tenant -message $Result -Sev 'Error' -LogData $ErrorMessage
        }
    }
    return ([HttpResponseContext]@{
            StatusCode = Get-CippBulkStatusCode -Total @($Tenants).Count -Failed $Failed
            Body       = @{ 'Results' = @($Results) }
        })
}
