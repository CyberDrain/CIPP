function Invoke-ListAudienceProperties {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Identity.Group.Read
    .DESCRIPTION
        Lists the user properties audience rules can test: each property's name, label, category, kind (text, true or false, date, list or group), the operators it allows, the licence its data needs, and how its value is picked: a fixed list of values, a picker, or suggestions from ListAudiencePropertyValues. The audience rule builder reads this list.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $Definitions = Get-CIPPAudiencePropertyCatalog
    $Body = @(foreach ($Name in $Definitions.Catalog.Keys) {
            $Property = $Definitions.Catalog[$Name]
            [PSCustomObject]@{
                name      = $Name
                label     = $Property.Label
                category  = $Property.Category
                kind      = $Property.Kind
                operators = @($Definitions.Operators[$Property.Kind])
                licence   = if ($Property.Licence) { $Definitions.LicenceNames[$Property.Licence] }
                picker    = $Property.Picker
                # ['Values'], not .Values, which is the hashtable's own value list when the key is absent; the comma keeps
                # a one-value list a list.
                values    = if ($Property.ContainsKey('Values')) { , @(foreach ($Key in $Property['Values'].Keys) { [PSCustomObject]@{ label = $Property['Values'][$Key]; value = $Key } }) }
                suggest   = $Property.Suggest -eq $true
                objectTypes = @($Property.ObjectTypes)
            }
        }) | Sort-Object -Property category, label

    return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::OK
            Body       = @($Body)
        })
}
