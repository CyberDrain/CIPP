Function Invoke-AddAutoSensitivityLabelPolicy {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Security.SensitivityLabel.ReadWrite
    .DESCRIPTION
        Deploys an auto-labeling policy template to the selected tenants. The template and the tenants are checked during the request; the deploy itself is queued with one task per tenant, so the reply is 202 with Metadata.QueueId, the queue tracks progress and each tenant's result is written to the logbook. A missing policy is created in simulation with its rules, and is never turned on. An existing policy, in simulation, on or off, only gains what the template states (missing locations and rules, a changed rule condition, the label and the overwrite setting) and is never narrowed; its mode is never sent. A deploy never starts a simulation: the result tells the technician to start it in the Purview portal. The label name may hold a CIPP variable, filled in for each tenant. After writing rules, the policy's rules are read back once to report any that Microsoft accepted but cannot read.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    # The auto-labeling policy template as JSON: Name, ApplySensitivityLabel, Rules, and optionally Comment, the three locations and the overwrite setting
    $PowerShellCommand = $Request.Body.PowerShellCommand
    # The tenants to deploy to, each as an object whose value is the tenant's default domain
    $Selected = @(foreach ($Option in $Request.Body.selectedTenants) { if ("$($Option.value)") { "$($Option.value)" } })

    $Template = $null
    $Refusal = if (-not $PowerShellCommand) {
        'PowerShellCommand must be the auto-labeling policy template as JSON.'
    } elseif ($Selected.Count -eq 0) {
        'Select at least one tenant.'
    } elseif ('AllTenants' -in $Selected) {
        'All Tenants cannot be used for an auto-labeling policy deploy. Select the tenants one by one.'
    } else {
        $Template = try { [CIPP.CippJson]::ConvertFromJson($PowerShellCommand) } catch { $null }
        if ($Template -isnot [System.Management.Automation.PSCustomObject]) {
            'PowerShellCommand is not valid JSON.'
        } else {
            try {
                $null = Compare-CIPPAutoSensitivityLabelPolicy -Template $Template -Labels @() -Policies @() -Rules @()
            } catch [System.ArgumentException] {
                $_.Exception.Message
            }
        }
    }
    if ($Refusal) {
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "Did not deploy an auto-labeling policy template: $Refusal" -Sev Warning
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = $Refusal } })
    }

    try {
        $AllowedIds = @(Test-CIPPAccess -Request $Request -TenantList)
        $Known = @{}
        foreach ($Row in Get-Tenants -IncludeErrors) {
            foreach ($Key in @($Row.defaultDomainName, $Row.customerId)) { if ($Key) { $Known["$Key"] = $Row } }
        }
        $Targets = [ordered]@{}
        $Refused = [System.Collections.Generic.List[string]]::new()
        foreach ($Value in $Selected) {
            $Match = $Known[$Value]
            if ($Match -and ('AllTenants' -in $AllowedIds -or "$($Match.customerId)" -in $AllowedIds)) {
                $Targets["$($Match.customerId)"] = $Match
            } elseif (-not $Refused.Contains($Value)) {
                $Refused.Add($Value)
            }
        }
        if ($Refused.Count -gt 0) {
            $Message = "Nothing was queued: your role cannot deploy to $($Refused -join ', '). Take those tenants out of the selection."
            Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Message -Sev Warning
            return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = $Message } })
        }

        $Technician = try { ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Headers.'x-ms-client-principal')) | ConvertFrom-Json).userDetails } catch { $null }
        if (-not $Technician) { $Technician = $Headers.'x-ms-client-principal-name' }
        if (-not $Technician) { $Technician = 'CIPP' }
        $AuditHeaders = @{}
        if ($Headers.'x-ms-client-principal-idp' -eq 'aad') {
            $AuditHeaders['x-ms-client-principal-idp'] = 'aad'
            $AuditHeaders['x-ms-client-principal-name'] = [string]$Headers.'x-ms-client-principal-name'
        } else {
            $AuditHeaders['x-ms-client-principal'] = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes((@{ userDetails = $Technician } | ConvertTo-Json -Compress)))
        }
        $ForwardedFor = ([string]$Headers.'x-forwarded-for' -split ',')[0].Trim()
        if ($ForwardedFor) { $AuditHeaders['x-forwarded-for'] = $ForwardedFor }

        try {
            $Queue = New-CippQueueEntry -Name "Deploy auto-labeling policy - $($Template.Name)" -Link '/security/compliance/auto-label-policies' -TotalTasks $Targets.Count
        } catch {
            $ErrorMessage = Get-CippException -Exception $_
            Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "Did not queue auto-labeling policy '$($Template.Name)' for $($Targets.Count) tenants: $($ErrorMessage.NormalizedError)" -sev Error -LogData $ErrorMessage
            return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::InternalServerError; Body = @{ Results = "Nothing was deployed: CIPP could not create the queue. $($ErrorMessage.NormalizedError)" } })
        }

        $Batch = foreach ($Tenant in $Targets.Values) {
            [pscustomobject]@{
                FunctionName = 'ExecAddAutoSensitivityLabelPolicy'
                Tenant       = $Tenant.defaultDomainName
                TenantId     = $Tenant.customerId
                TemplateJson = [string]$PowerShellCommand
                AuditHeaders = $AuditHeaders
                QueueId      = $Queue.RowKey
            }
        }
        try {
            $null = Start-CIPPOrchestrator -InputObject ([pscustomobject]@{ OrchestratorName = 'AutoSensitivityLabelPolicyOrchestrator'; Batch = @($Batch); SkipLog = $true }) -ErrorAction Stop
        } catch {
            $ErrorMessage = Get-CippException -Exception $_
            try {
                $null = Update-CippQueueEntry -RowKey $Queue.RowKey -Status 'Failed'
            } catch {
                Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "Could not mark queue $($Queue.RowKey) as failed: $($_.Exception.Message)" -sev Warning
            }
            Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "Could not confirm the start of deploying auto-labeling policy '$($Template.Name)' to $($Targets.Count) tenants (queue $($Queue.RowKey)): $($ErrorMessage.NormalizedError)" -sev Error -LogData $ErrorMessage
            return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::InternalServerError; Body = @{ Results = "CIPP could not confirm that it started the deploy for queue $($Queue.RowKey). $($ErrorMessage.NormalizedError) Check the queue and the logbook before you try again." } })
        }

        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "Queued auto-labeling policy '$($Template.Name)' for $($Targets.Count) $(if ($Targets.Count -eq 1) { 'tenant' } else { 'tenants' }) (queue $($Queue.RowKey))" -Sev Info -LogData @{ QueueId = $Queue.RowKey; Policy = [string]$Template.Name; TenantCount = $Targets.Count }

        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::Accepted
                Body       = @{
                    Results  = "Queued auto-labeling policy '$($Template.Name)' for $($Targets.Count) $(if ($Targets.Count -eq 1) { 'tenant' } else { 'tenants' }). Each tenant's result is in the queue and the logbook."
                    Metadata = @{ QueueId = $Queue.RowKey }
                }
            })
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Message = "Could not deploy auto-labeling policy '$($Template.Name)': $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Message -Sev Error -LogData $ErrorMessage
        return ([HttpResponseContext]@{ StatusCode = Get-CippErrorStatusCode -ErrorRecord $_; Body = @{ Results = $Message } })
    }
}
