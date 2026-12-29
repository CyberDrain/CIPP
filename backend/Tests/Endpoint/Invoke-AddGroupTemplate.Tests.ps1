BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext {
        [object]$StatusCode
        [object]$Body
    }

    function Test-CippTemplateWriteAccess { $true }
    function Get-CippTable { param($tablename) @{} }
    function Add-CIPPAzDataTableEntity { param($Entity, [switch]$Force) }
    function Get-CIPPAzDataTableEntity { param($Filter) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev) }

    foreach ($Name in 'Invoke-AddGroupTemplate', 'Invoke-ListGroupTemplates') {
        $Path = Join-Path $RepoRoot "Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Identity/Administration/Groups/$Name.ps1"
        . ([ScriptBlock]::Create("using namespace System.Net`n" + (Get-Content -LiteralPath $Path -Raw)))
    }
}

Describe 'Group template save and list' {
    It 'keeps "Subscribe members to receive group emails" (<Value>)' -ForEach @(
        @{ Value = $true; Expected = $true }
        @{ Value = $false; Expected = $false }
        @{ Value = 'false'; Expected = $false }
    ) {
        $script:Stored = $null
        Mock Add-CIPPAzDataTableEntity { $script:Stored = [pscustomobject]$Entity }
        Mock Get-CIPPAzDataTableEntity { $script:Stored }

        $Saved = Invoke-AddGroupTemplate -Request ([pscustomobject]@{
                Params  = @{ CIPPEndpoint = 'AddGroupTemplate' }
                Headers = @{}
                Body    = [pscustomobject]@{ GUID = 'template-1'; displayName = 'Sales'; username = 'sales'; groupType = 'm365'; subscribeMembers = $Value }
            })
        $Listed = Invoke-ListGroupTemplates -Request ([pscustomobject]@{ query = [pscustomobject]@{ ID = 'template-1' } })

        $Saved.StatusCode | Should -Be 200
        ($script:Stored.JSON | ConvertFrom-Json).subscribeMembers | Should -BeExactly $Expected
        $Listed.Body[0].subscribeMembers | Should -BeExactly $Expected
    }
}
