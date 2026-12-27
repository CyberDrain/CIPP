# Pester tests for Invoke-ExecQuarantineManagement
BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-ExecQuarantineManagement.ps1' -File |
        Select-Object -First 1 -ExpandProperty FullName
    if (-not $FunctionPath) { throw 'Could not locate Invoke-ExecQuarantineManagement.ps1 under Modules/' }

    $Accelerators = [psobject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ('HttpStatusCode' -as [type])) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$Exception" } }

    . $FunctionPath
}

Describe 'Invoke-ExecQuarantineManagement release and allow sender' {
    BeforeAll {
        $script:Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'ExecQuarantineManagement' }
            Headers = @{}
            Body    = [pscustomobject]@{
                tenantFilter  = 'contoso.onmicrosoft.com'
                Identity      = 'q-1'
                Type          = 'Release'
                AllowSender   = $true
                SenderAddress = 'new@sender.test'
            }
        }
    }
    BeforeEach { Mock Write-LogMessage {} }

    It 'adds the sender to the Tenant Allow/Block List and leaves the spam policy alone' {
        Mock New-ExoRequest { }
        $Response = Invoke-ExecQuarantineManagement -Request $script:Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be ([int][System.Net.HttpStatusCode]::OK)
        Should -Invoke New-ExoRequest -Times 1 -ParameterFilter {
            $cmdlet -eq 'New-TenantAllowBlockListItems' -and $cmdParams.ListType -eq 'Sender' -and $cmdParams.Allow -eq $true -and
            $cmdParams.RemoveAfter -eq 45 -and @($cmdParams.Entries).Count -eq 1 -and $cmdParams.Entries[0] -eq 'new@sender.test'
        }
        Should -Invoke New-ExoRequest -Times 0 -ParameterFilter { $cmdlet -like '*HostedContentFilterPolicy' }
    }

    It 'does not add the sender again when it is already allowed' {
        Mock New-ExoRequest {
            if ($cmdlet -eq 'Get-TenantAllowBlockListItems') { [pscustomobject]@{ Value = 'new@sender.test'; Action = 'Allow' } }
        }
        $Response = Invoke-ExecQuarantineManagement -Request $script:Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be ([int][System.Net.HttpStatusCode]::OK)
        Should -Invoke New-ExoRequest -Times 0 -ParameterFilter { $cmdlet -eq 'New-TenantAllowBlockListItems' }
    }

    It 'reports a partial result when the sender is on the block list' {
        Mock New-ExoRequest {
            if ($cmdlet -eq 'Get-TenantAllowBlockListItems') { [pscustomobject]@{ Value = 'new@sender.test'; Action = 'Block' } }
        }
        $Response = Invoke-ExecQuarantineManagement -Request $script:Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be ([int][System.Net.HttpStatusCode]::MultiStatus)
        ($Response.Body.Results | Where-Object state -EQ 'error').resultText | Should -Match 'blocked'
        Should -Invoke New-ExoRequest -Times 0 -ParameterFilter { $cmdlet -eq 'New-TenantAllowBlockListItems' }
    }

    It 'reports a partial result when the allow entry cannot be added' {
        Mock New-ExoRequest {
            if ($cmdlet -eq 'New-TenantAllowBlockListItems') { throw 'Entry not allowed' }
        }
        $Response = Invoke-ExecQuarantineManagement -Request $script:Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be ([int][System.Net.HttpStatusCode]::MultiStatus)
        ($Response.Body.Results | Where-Object state -EQ 'error').resultText | Should -Match 'Entry not allowed'
        ($Response.Body.Results | Where-Object state -EQ 'success').resultText | Should -Match 'Successfully processed'
    }

    It 'looks the sender up on the quarantined message when the request has none' {
        Mock New-ExoRequest {
            if ($cmdlet -eq 'Get-QuarantineMessage') { [pscustomobject]@{ SenderAddress = 'looked@up.test' } }
        }
        $Request = $script:Request.PSObject.Copy()
        $Request.Body = [pscustomobject]@{ tenantFilter = 'contoso.onmicrosoft.com'; Identity = 'q-1'; Type = 'Release'; AllowSender = $true }
        $null = Invoke-ExecQuarantineManagement -Request $Request -TriggerMetadata $null
        Should -Invoke New-ExoRequest -Times 1 -ParameterFilter {
            $cmdlet -eq 'New-TenantAllowBlockListItems' -and $cmdParams.Entries[0] -eq 'looked@up.test'
        }
    }

    It 'releases the message before allowing the sender' {
        Mock New-ExoRequest { }
        $null = Invoke-ExecQuarantineManagement -Request $script:Request -TriggerMetadata $null
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter {
            $cmdlet -eq 'Release-QuarantineMessage' -and $tenantid -eq 'contoso.onmicrosoft.com' -and $cmdParams.Identity -eq 'q-1' -and $cmdParams.ReleaseToAll -eq $true
        }
        Should -Invoke Write-LogMessage -Times 1 -ParameterFilter { $message -match 'Added new@sender.test' -and $Sev -eq 'Info' }
    }

    It 'does not add the sender when its domain is blocked or already allowed' -ForEach @(
        @{ Action = 'Block'; Status = 'MultiStatus' }
        @{ Action = 'Allow'; Status = 'OK' }
    ) {
        Mock New-ExoRequest {
            if ($cmdlet -eq 'Get-TenantAllowBlockListItems') { [pscustomobject]@{ Value = 'SENDER.test'; Action = $Action } }
        }
        $Response = Invoke-ExecQuarantineManagement -Request $script:Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be ([int][System.Net.HttpStatusCode]::$Status)
        Should -Invoke New-ExoRequest -Times 0 -ParameterFilter { $cmdlet -eq 'New-TenantAllowBlockListItems' }
    }

    It 'reports a partial result when the sender cannot be determined' {
        Mock New-ExoRequest { }
        $Request = $script:Request.PSObject.Copy()
        $Request.Body = [pscustomobject]@{ tenantFilter = 'contoso.onmicrosoft.com'; Identity = 'q-1'; Type = 'Release'; AllowSender = $true }
        $Response = Invoke-ExecQuarantineManagement -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be ([int][System.Net.HttpStatusCode]::MultiStatus)
        ($Response.Body.Results | Where-Object state -EQ 'error').resultText | Should -Match 'could not be determined'
        Should -Invoke New-ExoRequest -Times 0 -ParameterFilter { $cmdlet -eq 'New-TenantAllowBlockListItems' }
    }
}
