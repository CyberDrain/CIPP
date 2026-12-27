BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext {
        [object]$StatusCode
        [object]$Body
    }
    $Accelerators = [PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ('HttpStatusCode' -as [type])) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }

    function New-GraphGetRequest { param($uri, $tenantid, $extraHeaders) }
    function Get-GraphRequestList { param($TenantFilter, $Endpoint, $Parameters, $CacheStatus, $ExtraHeaders) }
    function Get-CIPPTenantCapabilities { param($TenantFilter) }
    function Get-NormalizedError { param($Message) $Message }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CippErrorStatusCode.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Test-IsGuid.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Windows365/Test-CIPPTenantHasWindows365.ps1')
    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules/CIPPHTTP') -Recurse -Filter 'Invoke-ListCloudPCs.ps1' | Select-Object -First 1 -ExpandProperty FullName)

    function Get-CloudPCs([string]$Tenant, [string]$ManagedDeviceId) {
        Invoke-ListCloudPCs -Request ([pscustomobject]@{ Params = @{ CIPPEndpoint = 'ListCloudPCs' }; Query = [pscustomobject]@{ tenantFilter = $Tenant; managedDeviceId = $ManagedDeviceId } }) -TriggerMetadata $null
    }
}

Describe 'Invoke-ListCloudPCs' {
    BeforeEach {
        Mock Get-CIPPTenantCapabilities { [pscustomobject]@{ INTUNE_A = $true; "CPC_E_2C_8GB_128GB$([char]0x200B)" = $true } }
        Mock New-GraphGetRequest { [pscustomobject]@{ id = 'cpc-1'; displayName = 'CPC 1' } }
    }

    It 'lists the Cloud PCs of a tenant with Windows 365' {
        $Response = Get-CloudPCs 'contoso.com'

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
        @($Response.Body.Results.id) | Should -Be @('cpc-1')
        Should -Invoke New-GraphGetRequest -Times 1 -Exactly -ParameterFilter {
            $uri -like '*/virtualEndpoint/cloudPCs?$select=*connectivityResult,lastRemoteActionResult' -and $tenantid -eq 'contoso.com' -and $extraHeaders.Prefer -eq 'include-unknown-enum-members'
        }
    }

    It 'reads only the Cloud PC behind an Intune device for the device page' {
        $null = Get-CloudPCs 'contoso.com' '508aedb0-c81f-4789-9f6a-941b56d989b9'

        Should -Invoke New-GraphGetRequest -Times 1 -Exactly -ParameterFilter { $uri -like "*&`$filter=managedDeviceId eq '508aedb0-c81f-4789-9f6a-941b56d989b9'" }
    }

    It 'refuses a device id that is not a GUID' {
        (Get-CloudPCs 'contoso.com' "x' or 1 eq 1").StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
        Should -Invoke New-GraphGetRequest -Times 0 -Exactly
    }

    It 'returns an empty list for a tenant without Windows 365, without asking Microsoft' {
        Mock Get-CIPPTenantCapabilities { [pscustomobject]@{ INTUNE_A = $true } }

        $Response = Get-CloudPCs 'contoso.com'

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
        @($Response.Body.Results).Count | Should -Be 0
        Should -Invoke New-GraphGetRequest -Times 0 -Exactly
    }

    It 'leaves out the rows that only carry a tenant''s error in the all-tenants view' {
        Mock Get-GraphRequestList {
            [pscustomobject]@{ id = 'cpc-1'; Tenant = 'a.com' }
            [pscustomobject]@{ Tenant = 'b.com'; CippStatus = 'Could not connect to tenant. Access is denied to the requested resource.' }
        }

        $Response = Get-CloudPCs 'AllTenants'

        @($Response.Body.Results.id) | Should -Be @('cpc-1')
        Should -Invoke Get-GraphRequestList -Times 1 -Exactly -ParameterFilter { $ExtraHeaders.Prefer -eq 'include-unknown-enum-members' }
    }

    It 'passes on that the all-tenants cache is still loading' {
        Mock Get-GraphRequestList { [pscustomobject]@{ Queued = $true; QueueMessage = 'Loading data for all tenants'; QueueId = 'q-1' } }

        $Response = Get-CloudPCs 'AllTenants'

        $Response.Body.Metadata.Queued | Should -BeTrue
        $Response.Body.Metadata.QueueId | Should -Be 'q-1'
        @($Response.Body.Results).Count | Should -Be 0
    }

    It 'explains in plain words when CIPP has no access to a tenant with Windows 365' {
        Mock New-GraphGetRequest { throw 'Access is denied to the requested resource.' }

        $Response = Get-CloudPCs 'contoso.com'

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::InternalServerError)
        $Response.Body | Should -Be "CIPP can't read this tenant's Cloud PCs yet. Refresh the tenant's permissions (CPV), then try again."
    }
}
