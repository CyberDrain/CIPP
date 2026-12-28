function Get-CIPPDefenderWebCategory {
    <#
    .SYNOPSIS
        The Defender web content filtering categories CIPP knows, from Config/DefenderWebFilteringCategories.json.
    .DESCRIPTION
        Each entry has the id Defender stores, Microsoft's name, its group and whether a baseline may block it.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param()

    # The file only changes with a deploy, so parse it once per worker
    $script:CIPPDefenderWebCategories ??= [System.IO.File]::ReadAllText((Join-Path $env:CIPPRootPath 'Config/DefenderWebFilteringCategories.json')) | ConvertFrom-Json
    $script:CIPPDefenderWebCategories
}
