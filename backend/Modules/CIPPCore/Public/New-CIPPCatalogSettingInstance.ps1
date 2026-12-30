function New-CIPPCatalogSettingInstance {
    <#
    .SYNOPSIS
        Builds a settings catalog setting instance from its setting definition.
    .DESCRIPTION
        Choice settings take an option itemId as the value and choice lists an array of them, simple settings take the
        raw value (integer or string, from the definition's value type) and list settings take an array of raw values.
        Group collections take an array of entries, each an array of child setting instances.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Definition,
        $Value,
        $Children = @()
    )

    $Type = $Definition.'@odata.type'
    if ($Type -like '*ChoiceSettingDefinition') {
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
    if ($Type -like '*ChoiceSettingCollectionDefinition') {
        return [ordered]@{
            '@odata.type'                = '#microsoft.graph.deviceManagementConfigurationChoiceSettingCollectionInstance'
            settingDefinitionId          = $Definition.id
            choiceSettingCollectionValue = @(foreach ($Item in $Value) { [ordered]@{ '@odata.type' = '#microsoft.graph.deviceManagementConfigurationChoiceSettingValue'; value = $Item; children = @() } })
        }
    }
    if ($Type -like '*SettingGroupCollectionDefinition') {
        return [ordered]@{
            '@odata.type'               = '#microsoft.graph.deviceManagementConfigurationGroupSettingCollectionInstance'
            settingDefinitionId         = $Definition.id
            groupSettingCollectionValue = @(foreach ($Entry in $Value) { [ordered]@{ '@odata.type' = '#microsoft.graph.deviceManagementConfigurationGroupSettingValue'; children = @($Entry) } })
        }
    }

    $IsInteger = $Definition.valueDefinition.'@odata.type' -like '*Integer*'
    $ValueType = if ($IsInteger) { '#microsoft.graph.deviceManagementConfigurationIntegerSettingValue' } else { '#microsoft.graph.deviceManagementConfigurationStringSettingValue' }
    if ($Type -like '*SimpleSettingCollectionDefinition') {
        return [ordered]@{
            '@odata.type'                = '#microsoft.graph.deviceManagementConfigurationSimpleSettingCollectionInstance'
            settingDefinitionId          = $Definition.id
            simpleSettingCollectionValue = @(foreach ($Item in $Value) { [ordered]@{ '@odata.type' = $ValueType; value = if ($IsInteger) { [int64]$Item } else { "$Item" } } })
        }
    }
    [ordered]@{
        '@odata.type'       = '#microsoft.graph.deviceManagementConfigurationSimpleSettingInstance'
        settingDefinitionId = $Definition.id
        simpleSettingValue  = [ordered]@{
            '@odata.type' = $ValueType
            value         = if ($IsInteger) { [int64]$Value } else { "$Value" }
        }
    }
}
