function ConvertTo-CIPPDefenderAlertContent {
    <#
    .SYNOPSIS
        Strips the tactics, entity mappings and custom details of a custom detection to what they hold
    .DESCRIPTION
        Microsoft answers every entity type, every identifier and every sub-technique list, empty or not. This returns
        only what carries a value, so a rule read from a tenant, a saved template and a cached row can be compared.
        Entity mappings and custom details are $null when they hold nothing.
    .PARAMETER Tactics
        The tactics of an alert template: tactic, techniques and subTechniques
    .PARAMETER EntityMappings
        The entity mappings of an alert template, one list per entity type
    .PARAMETER CustomDetails
        The custom details of an alert template, a name for each query column
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param($Tactics, $EntityMappings, $CustomDetails)

    $CleanTactics = @(foreach ($Tactic in $Tactics) {
            if (-not $Tactic.tactic) { continue }
            $Techniques = @(foreach ($Technique in $Tactic.techniques) {
                    if (-not $Technique.technique) { continue }
                    $Entry = [ordered]@{ technique = "$($Technique.technique)" }
                    $Subs = @(foreach ($Sub in $Technique.subTechniques) { if ($Sub) { "$Sub" } })
                    if ($Subs.Count) { $Entry.subTechniques = $Subs }
                    [pscustomobject]$Entry
                })
            [pscustomobject][ordered]@{ tactic = "$($Tactic.tactic)"; techniques = $Techniques }
        })

    $Mappings = [ordered]@{}
    foreach ($Type in $EntityMappings.PSObject.Properties) {
        if ($Type.Name.StartsWith('@')) { continue }
        $Entries = @(foreach ($Item in $Type.Value) {
                $Entry = [ordered]@{}
                foreach ($Identifier in $Item.PSObject.Properties) {
                    if ($Identifier.Name.StartsWith('@') -or [string]::IsNullOrWhiteSpace("$($Identifier.Value)")) { continue }
                    $Entry[$Identifier.Name] = "$($Identifier.Value)"
                }
                if ($Entry.PSBase.Count) { [pscustomobject]$Entry }
            })
        if ($Entries.Count) { $Mappings[$Type.Name] = $Entries }
    }

    $Details = [ordered]@{}
    foreach ($Detail in $CustomDetails.PSObject.Properties) {
        if ($Detail.Name.StartsWith('@') -or [string]::IsNullOrWhiteSpace("$($Detail.Value)")) { continue }
        $Details[$Detail.Name] = "$($Detail.Value)"
    }

    @{
        tactics        = $CleanTactics
        entityMappings = if ($Mappings.PSBase.Count) { [pscustomobject]$Mappings }
        customDetails  = if ($Details.PSBase.Count) { [pscustomobject]$Details }
    }
}
