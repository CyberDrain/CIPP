BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext {
        [object]$StatusCode
        [object]$Body
    }
    $Accelerators = [PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ('HttpStatusCode' -as [type])) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }

    function New-GraphPOSTRequest { param($uri, $tenantid, $type, $body) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Test-IsGuid.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CippErrorStatusCode.ps1')
    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules/CIPPHTTP') -Recurse -Filter 'Invoke-ExecCloudPCAction.ps1' | Select-Object -First 1 -ExpandProperty FullName)

    $script:Id = 'fea906f8-d49b-429b-8db4-74e06f6c089f'
    function Send-Action {
        param([hashtable]$Overrides)
        $Body = @{ tenantFilter = 'contoso.onmicrosoft.com'; ID = $script:Id; Name = 'CPC-1' }
        foreach ($Key in $Overrides.Keys) { $Body[$Key] = $Overrides[$Key] }
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'ExecCloudPCAction' }
            Headers = @{}
            Body    = [pscustomobject]$Body
        }
        Invoke-ExecCloudPCAction -Request $Request -TriggerMetadata $null
    }
}

Describe 'Invoke-ExecCloudPCAction' {
    BeforeEach {
        Mock New-GraphPOSTRequest { }
        Mock Write-LogMessage { }
    }

    It 'posts <_> to the Cloud PC with an empty body' -ForEach @('reboot', 'troubleshoot', 'endGracePeriod', 'reprovision', 'createSnapshot') {
        $Response = Send-Action @{ Action = $_ }

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter {
            $uri -eq "https://graph.microsoft.com/beta/deviceManagement/virtualEndpoint/cloudPCs/$script:Id/$_" -and $body -eq '{}' -and $tenantid -eq 'contoso.onmicrosoft.com'
        }
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Info' }
    }

    It 'sends the new name for rename' {
        $null = Send-Action @{ Action = 'rename'; displayName = 'Finance CPC' }
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $uri -like '*/rename' -and ($body | ConvertFrom-Json).displayName -eq 'Finance CPC' }
    }

    It 'sends the picked restore point for restore' {
        $null = Send-Action @{ Action = 'restore'; snapshot = [pscustomobject]@{ value = 'CPC_1_2'; label = '24/12/2026' } }
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $uri -like '*/restore' -and ($body | ConvertFrom-Json).cloudPcSnapshotId -eq 'CPC_1_2' }
    }

    It 'refuses <Case> before calling Graph' -ForEach @(
        @{ Case = 'an id that is not a GUID'; Body = @{ Action = 'reboot'; ID = '../users' } }
        @{ Case = 'an unknown action'; Body = @{ Action = 'delete' } }
        @{ Case = 'a rename with no name'; Body = @{ Action = 'rename' } }
        @{ Case = 'a rename over 64 characters'; Body = @{ Action = 'rename'; displayName = ('x' * 65) } }
        @{ Case = 'a restore with no restore point'; Body = @{ Action = 'restore' } }
        @{ Case = 'a restore point id that is not an id'; Body = @{ Action = 'restore'; snapshot = 'a b/c' } }
    ) {
        (Send-Action $Body).StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
    }

    It 'returns a failure from Graph as an error and logs it' {
        Mock New-GraphPOSTRequest { throw 'The Cloud PC is not in a state that allows this action' }

        $Response = Send-Action @{ Action = 'reboot' }

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::InternalServerError)
        $Response.Body.Results | Should -BeLike 'Could not restart CPC-1*'
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Error' }
    }

    It 'explains a refusal while another action is running' {
        Mock New-GraphPOSTRequest { throw 'conflict' }
        Mock Get-CippException { @{ NormalizedError = 'The current state conflicts with what the request expects.' } }

        $Response = Send-Action @{ Action = 'rename'; displayName = 'New' }
        $Response.Body.Results | Should -Be 'CPC-1 is still busy with another action. Try again when it has finished.'
        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Warning' }
    }

    It 'says plainly when the restore point is gone' {
        Mock New-GraphPOSTRequest { throw 'missing' }
        Mock Get-CippException { @{ NormalizedError = 'The requested resource does not exist.' } }

        (Send-Action @{ Action = 'restore'; snapshot = 'CPC_1_2' }).Body.Results | Should -Be 'That restore point no longer exists. Pick another one.'
    }

    It 'says plainly when CIPP has no access to the tenant''s Cloud PCs' {
        Mock New-GraphPOSTRequest { throw 'denied' }
        Mock Get-CippException { @{ NormalizedError = 'Access is denied to the requested resource.' } }

        (Send-Action @{ Action = 'reboot' }).Body.Results | Should -BeLike "CIPP can't manage this tenant's Cloud PCs yet*"
    }

    It 'sends a name with percent signs as typed, so tokens are not replaced' {
        $null = Send-Action @{ Action = 'rename'; displayName = 'CPC %tenantid%' }
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $body -notmatch '%' -and ($body | ConvertFrom-Json).displayName -eq 'CPC %tenantid%' }
    }
}
