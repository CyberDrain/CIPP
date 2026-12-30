function Get-TenantProperties {
    <#
    .FUNCTIONALITY
        Internal
    #>
    param (
        [string]$customerId
    )

    $tableName = 'TenantProperties'
    $Table = Get-CIPPTable -TableName $tableName

    $properties = @{}
    if ([string]::IsNullOrWhiteSpace($customerId)) { return $properties }

    # Older rows are keyed by a domain; the customerId comes first and wins
    foreach ($Key in (Get-CIPPTenantPartitionKey -TenantFilter $customerId).All) {
        $SafeKey = ConvertTo-CIPPODataFilterValue -Value $Key -Type String
        foreach ($property in @(Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq '$SafeKey'")) {
            if (-not $properties.ContainsKey($property.RowKey)) { $properties[$property.RowKey] = $property.Value }
        }
    }

    return $properties
}
