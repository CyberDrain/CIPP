function Push-SherwebAutoMap {
    <#
    .FUNCTIONALITY
        Entrypoint
    #>
    param($Item)

    Invoke-SherwebAutoMap -CIPPMapping (Get-CIPPTable -TableName CippMapping) | Out-Null
    return $true
}
