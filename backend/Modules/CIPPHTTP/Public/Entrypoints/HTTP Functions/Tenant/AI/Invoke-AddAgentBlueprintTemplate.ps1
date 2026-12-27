function Invoke-AddAgentBlueprintTemplate {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Tenant.ApplicationTemplates.ReadWrite
    .DESCRIPTION
        Saves an agent blueprint template, which baselines deploy to tenants. Agents created from the blueprint inherit the
        template's permissions, which are granted with admin consent. TemplateGUID overwrites that template.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers

    # The blueprint's name in every tenant, which is also how a deployed blueprint is found again
    $DisplayName = "$($Request.Body.displayName)".Trim()
    if (-not $DisplayName -or $DisplayName.Length -gt 256) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'displayName is required and can be at most 256 characters' } })
    }
    $Description = "$($Request.Body.description)".Trim()
    if ($Description.Length -gt 1024) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'description can be at most 1,024 characters' } })
    }
    # Users (UPN or display name) or groups (display name) accountable for the blueprint; %variables% allowed
    $Sponsors = @(foreach ($Item in @($Request.Body.sponsors)) { $Value = "$($Item.value ?? $Item)".Trim(); if ($Value) { $Value } })
    if ($Sponsors.Count -eq 0) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'sponsors is required: Microsoft does not create a blueprint without a sponsor' } })
    }
    # Permissions agents inherit from the blueprint, keyed by API app id: applicationPermissions and delegatedPermissions with id and value, as in a permission set
    $RequestedPermissions = $Request.Body.permissions
    $Permissions = [ordered]@{}
    $Id = [guid]::Empty
    foreach ($Api in $RequestedPermissions.PSObject.Properties) {
        $Roles = @(foreach ($Permission in $Api.Value.applicationPermissions) { [ordered]@{ id = "$($Permission.id)"; value = "$($Permission.value)" } })
        $Scopes = @(foreach ($Permission in $Api.Value.delegatedPermissions) { [ordered]@{ id = "$($Permission.id)"; value = "$($Permission.value)" } })
        $Valid = [guid]::TryParse($Api.Name, [ref]$Id)
        foreach ($Role in $Roles) { if (-not [guid]::TryParse($Role.id, [ref]$Id)) { $Valid = $false } }
        foreach ($Scope in $Scopes) { if ($Scope.value -notmatch '^[\w.:/-]+$') { $Valid = $false } }
        if (-not $Valid) {
            return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = "permissions holds a permission that is not valid for API $($Api.Name)" } })
        }
        if ($Roles.Count + $Scopes.Count -gt 0) { $Permissions[$Api.Name] = [ordered]@{ applicationPermissions = $Roles; delegatedPermissions = $Scopes } }
    }
    # The template to overwrite; a new template gets its own GUID
    $TemplateGUID = "$($Request.Body.TemplateGUID)"
    $Parsed = [guid]::NewGuid()
    if ($TemplateGUID -and -not [guid]::TryParse($TemplateGUID, [ref]$Parsed)) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'TemplateGUID must be a GUID' } })
    }
    $GUID = $Parsed.ToString()
    if (-not (Test-CippTemplateWriteAccess -PartitionKey 'AgentBlueprintTemplate' -RowKey $TemplateGUID)) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = 'Roles limited to specific tenants cannot change or remove shared templates.' } })
    }

    try {
        $Table = Get-CippTable -tablename 'templates'
        foreach ($Row in Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'AgentBlueprintTemplate'") {
            $Saved = try { [CIPP.CippJson]::ConvertFromJson($Row.JSON, $null) } catch { continue }
            if ($Row.RowKey -eq $GUID -and $Saved.displayName -ne $DisplayName) { throw [System.ArgumentException]::new('A template cannot be renamed, because tenants find its blueprint by name. Create a new template instead.') }
            if ($Row.RowKey -ne $GUID -and $Saved.displayName -eq $DisplayName) { throw [System.ArgumentException]::new("A template named $DisplayName already exists.") }
        }
        $Template = [ordered]@{
            displayName = $DisplayName
            description = $Description
            sponsors    = $Sponsors
            permissions = $Permissions
        }
        Add-CIPPAzDataTableEntity @Table -Force -Entity @{
            PartitionKey = 'AgentBlueprintTemplate'
            RowKey       = $GUID
            JSON         = "$(ConvertTo-Json -InputObject $Template -Depth 10 -Compress)"
        }
        $Result = "Saved agent blueprint template $DisplayName."
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Result -Sev 'Info' -LogData $Template
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to save agent blueprint template: $($ErrorMessage.NormalizedError)"
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Result -Sev ([int]$StatusCode -ge 500 ? 'Error' : 'Warning') -LogData $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{ Results = $Result; Metadata = @{ GUID = $GUID } }
        })
}
