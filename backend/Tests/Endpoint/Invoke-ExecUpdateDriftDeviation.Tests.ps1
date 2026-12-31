# 'deniedDelete' deletes a Graph object, so its path must come from the fixed policy type list, never from the request.

BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    class HttpResponseContext { [object]$StatusCode; [object]$Body }
    $Accelerators = [psobject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not $Accelerators::Get.ContainsKey('HttpStatusCode')) {
        $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }

    function Get-CIPPTenantLookup { @{} }
    function New-GraphPostRequest { param($uri, $type, $tenantid, $ApprovalJustification) }
    function Set-CIPPDriftDeviation { param($TenantFilter, $StandardName, $Status, $Reason, $user) 'saved' }
    function Write-LogMessage { param($tenant, $Headers, $API, $message, $Sev) }
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Functions/Get-CIPPURLName.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Get-CippBulkStatusCode.ps1')
    . (Join-Path $BackendRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Tenant/Standards/Invoke-ExecUpdateDriftDeviation.ps1')

    $script:PolicyId = '11111111-2222-3333-4444-555555555555'
    function Invoke-Delete($StandardName, $ReceivedValue) {
        $Principal = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{"userDetails":"tech"}'))
        Invoke-ExecUpdateDriftDeviation -Request ([pscustomobject]@{
                Params  = @{ CIPPEndpoint = 'ExecUpdateDriftDeviation' }
                Headers = @{ 'x-ms-client-principal' = $Principal }
                Body    = [pscustomobject]@{
                    TenantFilter = 'contoso.com'
                    deviations   = @([pscustomobject]@{
                            standardName  = $StandardName
                            status        = 'DeniedDelete'
                            receivedValue = ($ReceivedValue | ConvertTo-Json -Compress)
                        })
                }
            }) -TriggerMetadata @{ FunctionName = 'ExecUpdateDriftDeviation' }
    }
}

Describe 'Invoke-ExecUpdateDriftDeviation deniedDelete' {
    BeforeEach {
        Mock New-GraphPostRequest {}
        Mock Set-CIPPDriftDeviation { 'saved' }
        Mock Write-LogMessage {}
    }

    It 'refuses <UrlName> as the urlName for <StandardName>' -ForEach @(
        @{ StandardName = 'IntuneTemplates.x'; UrlName = 'groups' }
        @{ StandardName = 'IntuneTemplates.x'; UrlName = 'deviceManagement/managedDevices' }
        @{ StandardName = 'IntuneTemplates.x'; UrlName = 'deviceManagement/configurationPolicies/../../groups' }
        @{ StandardName = 'standards.Something'; UrlName = 'deviceManagement/configurationPolicies' }
    ) {
        $Response = Invoke-Delete $StandardName @{ id = $script:PolicyId; URLName = $UrlName }

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
        Should -Invoke New-GraphPostRequest -Times 0 -Exactly
        Should -Invoke Set-CIPPDriftDeviation -Times 0 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $Sev -eq 'Warning' }
    }

    It 'refuses an ID that is not a GUID' {
        $Response = Invoke-Delete 'ConditionalAccessTemplates.x' @{ id = "$($script:PolicyId)/../../../groups/1" }

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
        Should -Invoke New-GraphPostRequest -Times 0 -Exactly
    }

    It 'refuses the whole request when one deviation is not deletable' {
        $Good = [pscustomobject]@{ standardName = 'ConditionalAccessTemplates.x'; status = 'DeniedDelete'; receivedValue = "{`"id`":`"$($script:PolicyId)`"}" }
        $Bad = [pscustomobject]@{ standardName = 'IntuneTemplates.x'; status = 'DeniedDelete'; receivedValue = "{`"id`":`"$($script:PolicyId)`",`"URLName`":`"groups`"}" }
        $Response = Invoke-ExecUpdateDriftDeviation -Request ([pscustomobject]@{
                Headers = @{}
                Body    = [pscustomobject]@{ TenantFilter = 'contoso.com'; deviations = @($Good, $Bad) }
            }) -TriggerMetadata @{ FunctionName = 'ExecUpdateDriftDeviation' }

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
        Should -Invoke New-GraphPostRequest -Times 0 -Exactly
    }

    It 'deletes an Intune policy through the path from the fixed list' {
        $Response = Invoke-Delete 'IntuneTemplates.x' @{ id = $script:PolicyId; URLName = 'deviceManagement/configurationPolicies' }

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            $uri -eq "https://graph.microsoft.com/beta/deviceManagement/configurationPolicies/$($script:PolicyId)" -and $type -eq 'DELETE'
        }
        Should -Invoke Set-CIPPDriftDeviation -Times 1 -Exactly
    }

    It 'deletes an app protection policy whose ID has the T_ prefix' {
        $Response = Invoke-Delete 'IntuneTemplates.x' @{ id = "T_$($script:PolicyId)"; URLName = 'deviceAppManagement/managedAppPolicies' }

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            $uri -eq "https://graph.microsoft.com/beta/deviceAppManagement/managedAppPolicies/T_$($script:PolicyId)"
        }
    }

    It 'refuses any other prefix on the ID' {
        $Response = Invoke-Delete 'IntuneTemplates.x' @{ id = "X_$($script:PolicyId)"; URLName = 'deviceAppManagement/managedAppPolicies' }

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
        Should -Invoke New-GraphPostRequest -Times 0 -Exactly
    }

    It 'deletes a Conditional Access policy whatever urlName is sent' {
        $null = Invoke-Delete 'ConditionalAccessTemplates.x' @{ id = $script:PolicyId; URLName = 'groups' }

        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            $uri -eq "https://graph.microsoft.com/beta/identity/conditionalAccess/policies/$($script:PolicyId)"
        }
    }
}
