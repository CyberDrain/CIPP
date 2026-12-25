function New-CIPPCatalogSettingInstance {
    <#
    .SYNOPSIS
        Builds a settings catalog setting instance from its setting definition.
    .DESCRIPTION
        Choice settings take an option itemId as the value, simple settings take the raw value (integer or string,
        from the definition's value type).
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Definition,
        $Value,
        $Children = @()
    )

    if ($Definition.'@odata.type' -like '*ChoiceSettingDefinition') {
        return [ordered]@{
            '@odata.type'       = '#microsoft.graph.deviceManagementConfigurationChoiceSettingInstance'
            settingDefinitionId = $Definition.id
            choiceSettingValue  = [ordered]@{
                '@odata.type' = '#microsoft.graph.deviceManagementConfigurationChoiceSettingValue'
                value         = $Value
                children      = @($Children)
            }
        }
    }

    $IsInteger = $Definition.valueDefinition.'@odata.type' -like '*Integer*'
    [ordered]@{
        '@odata.type'       = '#microsoft.graph.deviceManagementConfigurationSimpleSettingInstance'
        settingDefinitionId = $Definition.id
        simpleSettingValue  = [ordered]@{
            '@odata.type' = if ($IsInteger) { '#microsoft.graph.deviceManagementConfigurationIntegerSettingValue' } else { '#microsoft.graph.deviceManagementConfigurationStringSettingValue' }
            value         = if ($IsInteger) { [int64]$Value } else { "$Value" }
        }
    }
}
