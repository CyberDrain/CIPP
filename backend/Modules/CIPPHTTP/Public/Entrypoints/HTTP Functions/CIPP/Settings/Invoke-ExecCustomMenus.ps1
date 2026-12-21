function Invoke-ExecCustomMenus {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        CIPP.AppSettings.ReadWrite
    .DESCRIPTION
        Lists or saves the custom sidebar menus and the CIPP roles each menu is shown to.
    #>
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $MaxMenus = 25
    $MaxPages = 1000

    try {
        $Table = Get-CippTable -tablename 'UserSettings'

        if ($null -eq $Request.Body.menus) {
            $Row = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'CustomMenus' and RowKey eq 'menus'"
            $Menus = $Row.JSON ? @($Row.JSON | ConvertFrom-Json -Depth 10) : @()
            return [HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::OK
                Body       = @{ Results = $Menus }
            }
        }

        $Menus = [System.Collections.Generic.List[object]]::new()
        foreach ($Menu in $Request.Body.menus) {
            $Name = "$($Menu.name)".Trim()
            if (-not $Name -or $Menus.Count -ge $MaxMenus) { continue }
            $Roles = [System.Collections.Generic.List[string]]::new()
            foreach ($Role in $Menu.roles) {
                if (-not [string]::IsNullOrWhiteSpace($Role)) { $Roles.Add("$Role") }
            }
            # In-app pages only, once each
            $Shown = [System.Collections.Generic.HashSet[string]]::new()
            foreach ($Page in $Menu.shown) {
                if ("$Page" -match '^/(?![/\\])' -and $Shown.Count -lt $MaxPages) { $null = $Shown.Add("$Page") }
            }
            $Known = [System.Collections.Generic.HashSet[string]]::new()
            foreach ($Page in $Menu.known) {
                if ("$Page" -match '^/(?![/\\])' -and $Known.Count -lt $MaxPages) { $null = $Known.Add("$Page") }
            }
            $Menus.Add([ordered]@{
                    name    = $Name
                    roles   = $Roles.ToArray()
                    # Pages added to CIPP after the menu was saved are shown when this is on
                    autoAdd = [bool]$Menu.autoAdd
                    shown   = @($Shown)
                    # Every menu page that existed when the menu was saved
                    known   = @($Known)
                })
        }

        $Table.Force = $true
        Add-CIPPAzDataTableEntity @Table -Entity @{
            JSON         = "$(ConvertTo-Json -InputObject $Menus.ToArray() -Compress -Depth 10)"
            RowKey       = 'menus'
            PartitionKey = 'CustomMenus'
        }
        $StatusCode = [HttpStatusCode]::OK
        $Result = 'Successfully saved the custom menus'
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Result -Sev 'Info'
    } catch {
        $Result = "Failed to save the custom menus: $(Get-NormalizedError -message $_.Exception.Message)"
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Result -Sev 'Error' -LogData (Get-CippException -Exception $_)
        $StatusCode = [HttpStatusCode]::InternalServerError
    }
    return [HttpResponseContext]@{
        StatusCode = $StatusCode
        Body       = @{ Results = $Result }
    }
}
