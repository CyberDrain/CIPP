# Pester tests for Invoke-AddSharedMailbox

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-AddSharedMailbox.ps1' -File -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
    if (-not $FunctionPath) { throw 'Could not locate Invoke-AddSharedMailbox.ps1 under Modules/' }

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }

    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $UseSystemMailbox) }
    function Set-CIPPSignInState { param($userid, $TenantFilter, $APIName, $Headers, $AccountEnabled) }
    function Write-LogMessage { param($Headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) }
    function Start-Sleep { param($Milliseconds, $Seconds) }

    . $FunctionPath

    function New-SharedMailboxRequest {
        param([hashtable]$Body = @{})

        $Defaults = @{
            tenantID    = 'contoso.com'
            displayName = 'Jane Doe'
            username    = 'jane.doe'
            domain      = 'fabrikam.com'
        }
        foreach ($Key in $Body.Keys) { $Defaults[$Key] = $Body[$Key] }

        [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'AddSharedMailbox' }
            Headers = @{ Authorization = 'token' }
            Body    = [pscustomobject]$Defaults
        }
    }
}

Describe 'Invoke-AddSharedMailbox' {
    BeforeEach {
        Mock -CommandName New-ExoRequest -MockWith { @{ Guid = 'mailbox-guid-1'; ExternalDirectoryObjectId = 'object-id-1' } }
        Mock -CommandName Set-CIPPSignInState -MockWith { }
        Mock -CommandName Write-LogMessage -MockWith { }
        Mock -CommandName Start-Sleep -MockWith { }
        Mock -CommandName Get-CippException -MockWith { @{ NormalizedError = 'boom' } }
    }

    It 'names the mailbox after the username when no alias is given' {
        $Response = Invoke-AddSharedMailbox -Request (New-SharedMailboxRequest)

        $Response.StatusCode | Should -Be 200
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter {
            $cmdlet -eq 'New-Mailbox' -and
            $cmdParams.Name -eq 'jane.doe' -and
            $cmdParams.PrimarySmtpAddress -eq 'jane.doe@fabrikam.com' -and
            -not $cmdParams.Contains('Alias')
        }
    }

    It 'uses the alias as the mailbox name and alias, leaving the address alone' {
        $null = Invoke-AddSharedMailbox -Request (New-SharedMailboxRequest @{ alias = ' jane.doe-fabrikam ' })

        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter {
            $cmdlet -eq 'New-Mailbox' -and
            $cmdParams.Name -eq 'jane.doe-fabrikam' -and
            $cmdParams.Alias -eq 'jane.doe-fabrikam' -and
            $cmdParams.PrimarySmtpAddress -eq 'jane.doe@fabrikam.com'
        }
    }
}
