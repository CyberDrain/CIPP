BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$Exception" } }
    function Get-NormalizedError { param($Message) $Message }
    function New-ExoBulkRequest { param($tenantid, $cmdletArray, $ReturnWithCommand) }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $Anchor) }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CippBulkStatusCode.ps1')

    $EndpointPath = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Email-Exchange/Resources/Invoke-EditRoomMailbox.ps1'
    . ([ScriptBlock]::Create("using namespace System.Net`n" + (Get-Content -LiteralPath $EndpointPath -Raw)))

    # What New-ExoBulkRequest returns per command: an error row, or a success marker when an OperationGuid was sent
    function Get-BulkAnswer {
        param($Commands, [hashtable]$Refused = @{})
        $Answer = @{}
        foreach ($Command in $Commands) {
            $Name = $Command.CmdletInput.CmdletName
            if ($Refused[$Name]) {
                $Answer[$Name] = @([pscustomobject]@{ error = $Refused[$Name]; target = $null; OperationGuid = $Command.OperationGuid })
            } elseif ($Command.OperationGuid) {
                $Answer[$Name] = @([pscustomobject]@{ Success = $true; OperationGuid = $Command.OperationGuid })
            }
        }
        $Answer
    }
}

Describe 'Invoke-EditRoomMailbox' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock New-ExoRequest { }
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditRoomMailbox' }
            Headers = @{}
            Body    = [pscustomobject]@{ tenantID = 'contoso.com'; roomId = 'room@contoso.com'; displayName = 'Room 1'; capacity = -5; building = 'HQ' }
        }
    }

    It 'reports every part as updated when Exchange accepts all commands' {
        Mock New-ExoBulkRequest { Get-BulkAnswer $cmdletArray }
        $Response = Invoke-EditRoomMailbox -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -HaveCount 4
        $Response.Body.Results | Should -Not -Match 'Failed'
        Should -Invoke Write-LogMessage -Times 1 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' }
    }

    It 'reports a refused command as failed and the others as updated' {
        Mock New-ExoBulkRequest { Get-BulkAnswer $cmdletArray @{ 'Set-Mailbox' = 'ResourceCapacity is not valid' } }
        $Response = Invoke-EditRoomMailbox -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 207
        @($Response.Body.Results -match '^Failed') | Should -Be 'Failed to update room: Room 1 (Mailbox Properties). ResourceCapacity is not valid'
        @($Response.Body.Results -match '^Successfully') | Should -HaveCount 3
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' -and $message -like '*Mailbox Properties*ResourceCapacity is not valid*' }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' -and $message -like '*Place Properties*' -and $message -notlike '*Mailbox Properties*' }
    }

    It 'leaves the place properties alone when the request holds none' {
        Mock New-ExoBulkRequest { Get-BulkAnswer $cmdletArray @{ 'Set-Place' = 'Internal server error' } }
        $Request.Body = [pscustomobject]@{ tenantID = 'contoso.com'; roomId = 'room@contoso.com'; displayName = 'Room 2'; capacity = 4; building = ''; floor = $null; tags = @() }
        $Response = Invoke-EditRoomMailbox -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -HaveCount 3
        $Response.Body.Results | Should -Not -Match 'Place Properties'
    }

    It 'does not report success for a batch Exchange never answered' {
        Mock New-ExoBulkRequest { @{} }
        $Response = Invoke-EditRoomMailbox -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 207
        @($Response.Body.Results -match '^Failed') | Should -HaveCount 3
    }

    It 'returns 500 when nothing was updated' {
        Mock New-ExoBulkRequest { throw 'Exchange batch request failed (HTTP 401)' }
        $Response = Invoke-EditRoomMailbox -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 500
        $Response.Body.Results | Should -BeLike '*(Mailbox, Place & Calendar Properties)*HTTP 401*'
        Should -Invoke Write-LogMessage -Times 0 -Exactly -ParameterFilter { $Sev -eq 'Info' }
    }

    It 'keeps the parts that worked when a later step fails' {
        Mock New-ExoBulkRequest { Get-BulkAnswer $cmdletArray }
        Mock New-ExoRequest { throw 'calendar refused' }
        $Response = Invoke-EditRoomMailbox -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 207
        @($Response.Body.Results -match '^Successfully') | Should -HaveCount 3
        @($Response.Body.Results -like '*(Calendar Configuration). calendar refused') | Should -HaveCount 1
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' }
    }
}
