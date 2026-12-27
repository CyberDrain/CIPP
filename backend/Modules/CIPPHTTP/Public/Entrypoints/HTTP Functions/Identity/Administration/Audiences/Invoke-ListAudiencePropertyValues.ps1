function Invoke-ListAudiencePropertyValues {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Identity.User.Read
    .SYNOPSIS
        Lists the values a tenant already uses for an audience property.
    .DESCRIPTION
        Returns the most common values (up to 250, most used first, with how many objects have each) that the tenant's cached data holds for one audience property, such as departments or extension attribute values, so the audience rule builder can suggest them; search narrows them to values containing the text. Reads the cache only, and only for properties ListAudienceProperties marks as suggest.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $TenantFilter = $Request.Query.tenantFilter
    # The property name, as ListAudienceProperties returns it.
    $Property = $Request.Query.property
    # Only values containing this text (case ignored), for pickers that search as you type
    $Search = "$($Request.Query.search)".Trim()

    if (-not $Property) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'property is required.' } })
    }
    $Definitions = Get-CIPPAudiencePropertyCatalog
    $Def = $Definitions.Catalog["$Property"]
    if (-not $Def.Suggest) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = "'$Property' has no value suggestions." } })
    }
    if (-not $TenantFilter -or $TenantFilter -eq 'AllTenants') {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'Pick a single tenant to see its values.' } })
    }

    $CacheType = $Definitions.Sources[$Def.Source].Type ?? $Def.Source
    try {
        $Counts = [System.Collections.Generic.Dictionary[string, int]]::new([StringComparer]::OrdinalIgnoreCase)
        $Segments = $Def.Path.Split('.')
        foreach ($Row in New-CIPPDbRequest -TenantFilter $TenantFilter -Type $CacheType -Fields @($Def.Path) -AsDictionary) {
            $Value = $Row
            foreach ($Segment in $Segments) { if ($null -eq $Value) { break }; $Value = $Value[$Segment] }
            if ($Def.ItemPrefix) {
                $Found = $null
                foreach ($Item in $Value) { if ("$Item".StartsWith($Def.ItemPrefix, [StringComparison]::OrdinalIgnoreCase)) { $Found = "$Item".Substring($Def.ItemPrefix.Length); break } }
                $Value = $Found
            }
            $Text = "$Value".Trim()
            if (-not $Text) { continue }
            if ($Search -and $Text.IndexOf($Search, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
            $Seen = 0
            $null = $Counts.TryGetValue($Text, [ref]$Seen)
            $Counts[$Text] = $Seen + 1
        }
        # Most used first, then alphabetical: one sort over keys that put the count (inverted, padded) before the value.
        $Values = [string[]]::new($Counts.Count)
        $Order = [string[]]::new($Counts.Count)
        $i = 0
        foreach ($Pair in $Counts.GetEnumerator()) { $Values[$i] = $Pair.Key; $Order[$i] = '{0:D10}{1}' -f ([int]::MaxValue - $Pair.Value), $Pair.Key; $i++ }
        [Array]::Sort($Order, $Values, [StringComparer]::OrdinalIgnoreCase)
        $Body = @(for ($i = 0; $i -lt [Math]::Min(250, $Values.Length); $i++) { [PSCustomObject]@{ value = $Values[$i]; count = $Counts[$Values[$i]] } })
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $Body = @{ Results = "Could not read the values for '$Property': $($_.Exception.Message)" }
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Body
        })
}
