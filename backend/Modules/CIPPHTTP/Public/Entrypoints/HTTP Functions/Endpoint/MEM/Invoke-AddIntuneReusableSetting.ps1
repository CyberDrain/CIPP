function Invoke-AddIntuneReusableSetting {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Endpoint.MEM.ReadWrite
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers

    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
    $TemplateId = $Request.Body.TemplateId ?? $Request.Body.TemplateList?.value ?? $Request.Body.TemplateList ?? $Request.Query.TemplateId

    # Normalize tenant filter (UI sends an array of objects with value/defaultDomainName)
    # A blank entry must not reach Graph, an empty tenant id means the partner tenant there
    $Tenants = @(foreach ($Entry in $TenantFilter) {
            $Name = $Entry.value ?? $Entry.addedFields?.defaultDomainName ?? $Entry
            if (-not [string]::IsNullOrWhiteSpace($Name)) { $Name }
        })
    if ('AllTenants' -in $Tenants) { $Tenants = @((Get-Tenants).defaultDomainName) }

    if (-not $Tenants) {
        return ([HttpResponseContext]@{
                StatusCode = [System.Net.HttpStatusCode]::BadRequest
                Body       = @{ Results = 'tenantFilter is required' }
            })
    }

    if (-not $TemplateId) {
        return ([HttpResponseContext]@{
                StatusCode = [System.Net.HttpStatusCode]::BadRequest
                Body       = @{ Results = 'TemplateId is required' }
            })
    }

    try {
        $Table = Get-CippTable -tablename 'templates'
        $Filter = "PartitionKey eq 'IntuneReusableSettingTemplate' and RowKey eq '$(ConvertTo-CIPPODataFilterValue -Value $TemplateId)'"
        $TemplateEntity = Get-CIPPAzDataTableEntity @Table -Filter $Filter
        if (-not $TemplateEntity) {
            return ([HttpResponseContext]@{
                    StatusCode = [System.Net.HttpStatusCode]::NotFound
                    Body       = @{ Results = "Template $TemplateId not found" }
                })
        }

        $TemplateJson = $TemplateEntity.RawJSON
        if (-not $TemplateJson) {
            $ParsedEntity = $TemplateEntity.JSON | ConvertFrom-Json -Depth 200 -ErrorAction SilentlyContinue
            $TemplateJson = $ParsedEntity.RawJSON
        }
        if (-not $TemplateJson) { throw "Template $TemplateId has no RawJSON" }

        try {
            $BodyObject = $TemplateJson | ConvertFrom-Json -ErrorAction Stop
        } catch {
            throw "Template JSON is invalid: $($_.Exception.Message)"
        }

        $displayName = $BodyObject.displayName ?? $TemplateId
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $logMessage = "Reusable settings deployment failed: $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -message $logMessage -Sev Error -LogData $ErrorMessage
        return ([HttpResponseContext]@{
                StatusCode = [System.Net.HttpStatusCode]::InternalServerError
                Body       = @{ Results = $logMessage }
            })
    }

    $Failed = 0
    $Results = foreach ($Tenant in $Tenants) {
        try {
            # The list endpoint omits settingInstance unless explicitly selected, which would make every compare fail
            $ExistingSettings = New-GraphGETRequest -Uri 'https://graph.microsoft.com/beta/deviceManagement/reusablePolicySettings?$top=999&$select=id,displayName,description,settingDefinitionId,settingInstance,version' -tenantid $Tenant
            $ExistingMatch = $null
            foreach ($Existing in $ExistingSettings) {
                if ($Existing.displayName -eq $displayName) { $ExistingMatch = $Existing; break }
            }

            $compare = $null
            if ($ExistingMatch) {
                $ExistingSanitized = $ExistingMatch | Select-Object -Property * -ExcludeProperty id, createdDateTime, lastModifiedDateTime, version, '@odata.context'
                $compare = Compare-CIPPIntuneObject -ReferenceObject $BodyObject -DifferenceObject $ExistingSanitized -compareType 'ReusablePolicySetting' -ErrorAction SilentlyContinue
            }

            if ($ExistingMatch -and -not $compare) {
                $Result = "Reusable setting '$displayName' is already compliant in tenant $Tenant"
            } elseif ($ExistingMatch) {
                $null = New-GraphPOSTRequest -Uri "https://graph.microsoft.com/beta/deviceManagement/reusablePolicySettings/$($ExistingMatch.id)" -tenantid $Tenant -type PUT -body $TemplateJson
                $Result = "Updated reusable setting '$displayName' in tenant $Tenant"
            } else {
                $null = New-GraphPOSTRequest -Uri 'https://graph.microsoft.com/beta/deviceManagement/reusablePolicySettings' -tenantid $Tenant -type POST -body $TemplateJson
                $Result = "Created reusable setting '$displayName' in tenant $Tenant"
            }

            Write-LogMessage -headers $Headers -API $APIName -tenant $Tenant -message $Result -Sev 'Info'
            @{ resultText = $Result; state = 'success' }
        } catch {
            $Failed++
            $ErrorMessage = Get-CippException -Exception $_
            $Result = "Failed to deploy reusable setting '$displayName' to tenant $($Tenant): $($ErrorMessage.NormalizedError)"
            Write-LogMessage -headers $Headers -API $APIName -tenant $Tenant -message $Result -Sev Error -LogData $ErrorMessage
            @{ resultText = $Result; state = 'error' }
        }
    }

    return ([HttpResponseContext]@{
            StatusCode = Get-CippBulkStatusCode -Total $Tenants.Count -Failed $Failed
            Body       = @{ Results = @($Results) }
        })
}
