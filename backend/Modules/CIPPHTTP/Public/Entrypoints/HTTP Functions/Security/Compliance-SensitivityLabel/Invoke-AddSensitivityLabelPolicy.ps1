Function Invoke-AddSensitivityLabelPolicy {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Security.SensitivityLabel.ReadWrite
    .DESCRIPTION
        Deploys a sensitivity label policy template to the selected tenants. Creates the policy when it is missing and the template is for all users; otherwise adds the template's missing labels and sets its differing settings on the policy of the same name. Never removes a label, clears a setting or changes who an existing policy publishes to.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    # The label policy template as JSON: Name, Labels, and optionally Comment, ExchangeLocation and AdvancedSettings
    $PowerShellCommand = $Request.Body.PowerShellCommand
    # The tenants to deploy to, each as an object whose value is the tenant's default domain
    $Selected = @(foreach ($Option in $Request.Body.selectedTenants) { if ("$($Option.value)") { "$($Option.value)" } })

    $Template = $null
    $Refusal = if (-not $PowerShellCommand) {
        'PowerShellCommand must be the label policy template as JSON.'
    } elseif ($Selected.Count -eq 0) {
        'Select at least one tenant.'
    } elseif ('AllTenants' -in $Selected) {
        'All Tenants cannot be used for a label policy deploy. Select the tenants one by one.'
    } else {
        $Template = try { $PowerShellCommand | ConvertFrom-Json -ErrorAction Stop } catch { $null }
        if ($null -eq $Template) {
            'PowerShellCommand is not valid JSON.'
        } else {
            try {
                $null = Compare-CIPPSensitivityLabelPolicy -Template $Template -Labels @() -Policies @()
            } catch [System.ArgumentException] {
                $_.Exception.Message
            }
        }
    }
    if ($Refusal) {
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "Did not deploy a label policy template: $Refusal" -Sev Warning
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = $Refusal } })
    }

    $Results = [System.Collections.Generic.List[object]]::new()
    $Failed = 0
    try {
        $AllowedIds = @(Test-CIPPAccess -Request $Request -TenantList)
        $Known = @{}
        foreach ($Row in Get-Tenants -IncludeErrors) {
            foreach ($Key in @($Row.defaultDomainName, $Row.customerId)) { if ($Key) { $Known["$Key"] = $Row } }
        }
        $Targets = [ordered]@{}
        foreach ($Value in $Selected) {
            $Match = $Known[$Value]
            if ($Match -and ('AllTenants' -in $AllowedIds -or "$($Match.customerId)" -in $AllowedIds)) {
                $Targets["$($Match.customerId)"] = $Match.defaultDomainName
                continue
            }
            $Failed++
            $Message = "$($Value) is not a tenant your role can deploy to, so nothing was written."
            Write-LogMessage -headers $Headers -API $APIName -tenant $Value -message $Message -Sev Warning
            $Results.Add([pscustomobject]@{ resultText = $Message; state = 'error' })
        }
        if ($Targets.Count -eq 0) {
            return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = @($Results) } })
        }

        foreach ($TenantFilter in $Targets.Values) {
            try {
                $Labels = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-Label' -Compliance -ErrorAction Stop
                $Policies = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-LabelPolicy' -Compliance -ErrorAction Stop
                $Comparison = Compare-CIPPSensitivityLabelPolicy -Template $Template -Labels $Labels -Policies $Policies
            } catch {
                $Failed++
                $ErrorMessage = Get-CippException -Exception $_
                $Refused = (Get-CippErrorStatusCode -ErrorRecord $_) -lt 500
                $Message = if ($Refused) { "$($TenantFilter): $($_.Exception.Message)" } else { "Could not deploy label policy '$($Template.Name)' to $($TenantFilter): $($ErrorMessage.NormalizedError)" }
                Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev $(if ($Refused) { 'Warning' } else { 'Error' }) -LogData $ErrorMessage
                $Results.Add([pscustomobject]@{ resultText = $Message; state = 'error' })
                continue
            }
            $Text = "$($TenantFilter): $($Comparison.Message)$(foreach ($Warning in $Comparison.Warnings) { " Warning: $Warning" })"
            if ($Comparison.Write) {
                try {
                    $null = Set-CIPPSensitivityLabelPolicy -TenantFilter $TenantFilter -Comparison $Comparison -APIName $APIName -Headers $Headers
                    $Results.Add([pscustomobject]@{ resultText = $Text; state = 'success' })
                } catch {
                    $Failed++
                    $Results.Add([pscustomobject]@{ resultText = $_.Exception.Message; state = 'error' })
                }
            } elseif ($Comparison.State -eq 'InSync') {
                Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Text -Sev Info
                $Results.Add([pscustomobject]@{ resultText = $Text; state = 'success' })
            } else {
                $Failed++
                Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Text -Sev Warning
                $Results.Add([pscustomobject]@{ resultText = $Text; state = 'error' })
            }
        }
        $StatusCode = Get-CippBulkStatusCode -Total $Results.Count -Failed $Failed
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Results.Add([pscustomobject]@{ resultText = "Could not deploy label policy '$($Template.Name)': $($ErrorMessage.NormalizedError)"; state = 'error' })
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Results[-1].resultText -Sev Error -LogData $ErrorMessage
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = @($Results) }
        })
}
