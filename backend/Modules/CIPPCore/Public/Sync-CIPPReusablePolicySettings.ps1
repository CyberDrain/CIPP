function Sync-CIPPReusablePolicySettings {
    param(
        [psobject]$TemplateInfo,
        [string]$Tenant,
        $Headers,
        [string]$APIName = 'Standards',
        # Map the tenant's existing settings by name without creating or updating any
        [switch]$ReadOnly
    )

    $result = [pscustomobject]@{
        RawJSON = $TemplateInfo.RawJSON
        Map     = @{}
    }

    $reusableRefs = @($TemplateInfo.ReusableSettings)
    if (-not $reusableRefs) { return $result }

    # The list endpoint omits settingInstance unless explicitly selected, which would make every compare fail
    $existingReusableSettings = New-GraphGETRequest -Uri 'https://graph.microsoft.com/beta/deviceManagement/reusablePolicySettings?$top=999&$select=id,displayName,description,settingDefinitionId,settingInstance,version' -tenantid $Tenant
    $table = Get-CippTable -tablename 'templates'
    $templateEntities = Get-CIPPAzDataTableEntity @table -Filter "PartitionKey eq 'IntuneReusableSettingTemplate'"

    foreach ($ref in $reusableRefs) {
        $templateId = $ref.templateId ?? $ref.templateID ?? $ref.GUID ?? $ref.RowKey
        $sourceId = $ref.sourceId ?? $ref.sourceGuid ?? $ref.id
        $displayName = $ref.displayName ?? $ref.DisplayName

        if (-not $templateId -or -not $displayName) { continue }
        # A template edited to drop a setting still lists it.
        if (-not @($templateId, $sourceId).Where({ $_ -and $TemplateInfo.RawJSON -match [regex]::Escape($_) })) { continue }

        $templateEntity = $templateEntities | Where-Object { $_.RowKey -eq $templateId } | Select-Object -First 1
        if (-not $templateEntity) { continue }

        $templateData = $templateEntity.JSON | ConvertFrom-Json -Depth 200 -ErrorAction SilentlyContinue
        $templateRaw = $templateData.RawJSON
        if ($templateRaw -is [string] -and $templateRaw -match '"children"\s*:\s*null') {
            try {
                $templateRaw = [regex]::Replace($templateRaw, '"children"\s*:\s*null', '"children":[]', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
            } catch {}
        }
        $templateBody = $templateRaw | ConvertFrom-Json -Depth 200 -ErrorAction SilentlyContinue
        if (-not $templateRaw -or -not $templateBody) { continue }
        $existingMatches = @($existingReusableSettings | Where-Object -Property displayName -EQ $displayName)
        $existingMatch = $existingMatches | Select-Object -First 1
        $targetId = $existingMatch.id
        $needsUpdate = $false

        if ($existingMatch) {
            try {
                $existingClean = $existingMatch | Select-Object -Property * -ExcludeProperty id, createdDateTime, lastModifiedDateTime, version, '@odata.context', '@odata.etag'
                $compare = Compare-CIPPIntuneObject -ReferenceObject $templateBody -DifferenceObject $existingClean -compareType 'ReusablePolicySetting' -ErrorAction SilentlyContinue
                if ($compare) { $needsUpdate = $true }
            } catch {
                $needsUpdate = $true
            }
        } else {
            $needsUpdate = $true
        }

        if (-not $ReadOnly -and $existingMatches.Count -gt 1) {
            Write-LogMessage -API $APIName -headers $Headers -tenant $Tenant -message "Multiple reusable settings found with display name '$displayName'. Using first match: $targetId" -sev 'Warning'
        }

        if ($needsUpdate -and -not $ReadOnly -and -not $templateBody.settingInstance) {
            # Intune rejects a setting with no contents, so the tenant's setting is left as it is.
            if (-not $targetId) {
                throw "Reusable setting template '$displayName' has no contents and the tenant has no setting of that name, so the policy cannot be deployed. Save the policy as a template again to capture it."
            }
            Write-LogMessage -API $APIName -headers $Headers -tenant $Tenant -message "Reusable setting template '$displayName' has no contents, so the setting was not deployed. Save the policy as a template again to capture it." -sev 'Warning'
        } elseif ($needsUpdate -and -not $ReadOnly) {
            try {
                if ($targetId) {
                    $updated = New-GraphPOSTRequest -uri "https://graph.microsoft.com/beta/deviceManagement/reusablePolicySettings/$targetId" -tenantid $Tenant -type PUT -body $templateRaw
                    $targetId = $updated.id ?? $targetId
                    Write-LogMessage -API $APIName -headers $Headers -tenant $Tenant -message "Updated existing reusable setting: $displayName" -sev 'Info'
                } else {
                    $created = New-GraphPOSTRequest -uri 'https://graph.microsoft.com/beta/deviceManagement/reusablePolicySettings' -tenantid $Tenant -type POST -body $templateRaw
                    $targetId = $created.id ?? $targetId
                    Write-LogMessage -API $APIName -headers $Headers -tenant $Tenant -message "Created new reusable setting: $displayName" -sev 'Info'
                }
            } catch {
                if ($_.Exception.Data['IntuneApprovalCode']) { throw }
                $ErrorMessage = Get-CippException -Exception $_
                throw "Failed to deploy reusable setting '$displayName': $($ErrorMessage.NormalizedError)"
            }
        }

        if ($targetId) {
            $replacementKey = $sourceId
            if ($TemplateInfo.RawJSON -and $templateId -and $TemplateInfo.RawJSON -match [regex]::Escape($templateId)) {
                $replacementKey = $templateId
            }

            if ($replacementKey) { $result.Map[$replacementKey] = $targetId }
        }
    }

    $updatedJson = $result.RawJSON
    foreach ($pair in $result.Map.GetEnumerator()) {
        $updatedJson = $updatedJson -replace [regex]::Escape($pair.Key), $pair.Value
    }
    $result.RawJSON = $updatedJson

    return $result
}
