# The offboarding report goes to a customer, so it is only rendered from a finished run of the
# requested tenant, and it names the 30-day limit when the run is gone.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext { [object]$StatusCode; [object]$Body; [object]$ContentType; [object]$Headers }
    $Accelerators = [psobject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not $Accelerators::Get.ContainsKey('HttpStatusCode')) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Tools/Reporting/ConvertTo-CippReportFileName.ps1')
    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-ExecGetOffboardingReportPdf.ps1' | Select-Object -First 1).FullName

    function Get-CIPPAsyncDeployment { param($JobId) }
    function Get-CIPPTenantLookup { @{ 'contoso.com' = @{ customerId = 'tenant-1' }; 'tenant-1' = @{ customerId = 'tenant-1' }; 'fabrikam.com' = @{ customerId = 'tenant-2' } } }
    function Get-CIPPTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter, $Property) }
    function Get-CIPPBrandingSettings { param([switch]$ReportDefaultsOnly) }
    function Get-CippReportTenantName { param($TenantFilter, $BrandingPresetId) 'Contoso' }
    function Get-CippReportDateFormat { param($BrandingPresetId, $Branding) 'D MMMM YYYY' }
    function Build-CippOffboardingReportTree { param($Data) }
    function ConvertTo-CippReportPdf { param($Blocks, $Variables, $TenantName, $TenantFilter, $ReportName, $BrandingPresetId) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
    function Write-LogMessage { param([Parameter(ValueFromRemainingArguments = $true)]$Rest) }

    function Invoke-Report($Query) {
        Invoke-ExecGetOffboardingReportPdf -Request ([pscustomobject]@{ Query = [pscustomobject]$Query; Body = $null; Headers = @{} }) -TriggerMetadata @{ FunctionName = 'ExecGetOffboardingReportPdf' }
    }
    $script:Query = @{ tenantFilter = 'contoso.com'; TaskId = 'task-1' }
    function New-Task($Tenant = 'contoso.com', $Command = 'Invoke-CIPPOffboardingJob') {
        [pscustomobject]@{ RowKey = 'task-1'; Command = $Command; Tenant = $Tenant; Reference = 'Ticket 48213'; Parameters = '{"Username":"megan@contoso.com","DeploymentId":"job-1"}' }
    }
    function New-Row($Status, $Tenant = 'tenant-1') {
        [pscustomobject]@{ Name = 'megan@contoso.com'; Source = 'Offboarding'; Status = $Status; TaskId = 'task-1'; TenantFilter = $Tenant; Steps = @([pscustomobject]@{ Title = 'Revoke all sessions'; Status = 'succeeded' }); Logs = ''; LastUpdate = [DateTimeOffset]'2026-08-05T14:20:00Z' }
    }
}

Describe 'Invoke-ExecGetOffboardingReportPdf' {
    BeforeEach {
        Mock Get-CIPPAsyncDeployment { New-Row 'succeeded' }
        Mock Get-CIPPAzDataTableEntity { New-Task }
        Mock Get-CIPPBrandingSettings { [pscustomobject]@{ reportDefaults = [pscustomobject]@{ offboarding = 'preset-9' } } }
        Mock Build-CippOffboardingReportTree { @{ Blocks = @(@{ type = 'page' }); Variables = @{} } }
        Mock ConvertTo-CippReportPdf { , [byte[]](37, 80, 68, 70) }
    }

    It 'renders a finished run with the offboarding branding preset and the task reference' {
        $Response = Invoke-Report $script:Query

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK) -Because $Response.Body
        $Response.ContentType | Should -Be 'application/pdf'
        Should -Invoke Build-CippOffboardingReportTree -Times 1 -Exactly -ParameterFilter {
            $Data.Username -eq 'megan@contoso.com' -and $Data.Reference -eq 'Ticket 48213' -and @($Data.Steps).Count -eq 1
        }
        Should -Invoke ConvertTo-CippReportPdf -Times 1 -Exactly -ParameterFilter { $BrandingPresetId -eq 'preset-9' -and $TenantFilter -eq 'contoso.com' }
        Should -Invoke Get-CIPPAsyncDeployment -Times 1 -Exactly -ParameterFilter { $JobId -eq 'job-1' }
    }

    It 'matches the tenant whether it is given, or stored, as a domain or a customer id' {
        Mock Get-CIPPAzDataTableEntity { New-Task 'tenant-1' }
        Mock Get-CIPPAsyncDeployment { New-Row 'succeeded' 'contoso.com' }
        (Invoke-Report @{ tenantFilter = 'contoso.com'; TaskId = 'task-1' }).StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)

        Mock Get-CIPPAzDataTableEntity { New-Task 'contoso.com' }
        (Invoke-Report @{ tenantFilter = 'tenant-1'; TaskId = 'task-1' }).StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
    }

    It 'renders a run that finished with failed steps' {
        Mock Get-CIPPAsyncDeployment { New-Row 'failed' }
        (Invoke-Report $script:Query).StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
    }

    It 'refuses a run that is still <status>' -ForEach @(@{ status = 'queued' }, @{ status = 'running' }) {
        Mock Get-CIPPAsyncDeployment { New-Row $status }

        $Response = Invoke-Report $script:Query

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
        $Response.Body | Should -BeLike '*has not finished yet*'
        Should -Invoke ConvertTo-CippReportPdf -Times 0 -Exactly
    }

    It 'names the 30-day limit when the run is no longer stored' {
        Mock Get-CIPPAsyncDeployment { }

        $Response = Invoke-Report $script:Query

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::NotFound)
        $Response.Body | Should -BeLike '*kept for 30 days*'
    }

    It 'does not read the run of a task that is <case>' -ForEach @(
        @{ case = 'in another tenant'; task = { New-Task 'fabrikam.com' } }
        @{ case = 'not an offboarding'; task = { New-Task 'contoso.com' 'Invoke-CIPPOnboardingJob' } }
        @{ case = 'gone'; task = { } }
    ) {
        Mock Get-CIPPAzDataTableEntity $task

        (Invoke-Report $script:Query).StatusCode | Should -Be ([System.Net.HttpStatusCode]::NotFound)
        Should -Invoke Get-CIPPAsyncDeployment -Times 0 -Exactly
    }

    It 'does not render a progress row that belongs to another tenant' {
        Mock Get-CIPPAsyncDeployment { New-Row 'succeeded' 'fabrikam.com' }

        (Invoke-Report $script:Query).StatusCode | Should -Be ([System.Net.HttpStatusCode]::NotFound)
        Should -Invoke ConvertTo-CippReportPdf -Times 0 -Exactly
    }

    It 'does not render another kind of job that shares the id' {
        Mock Get-CIPPAsyncDeployment { $Row = New-Row 'succeeded'; $Row.Source = 'BECRemediation'; $Row }

        (Invoke-Report $script:Query).StatusCode | Should -Be ([System.Net.HttpStatusCode]::NotFound)
    }

    It 'asks for the <missing> it was not given' -ForEach @(@{ missing = 'tenantFilter' }, @{ missing = 'TaskId' }) {
        $Partial = $script:Query.Clone()
        $Partial.Remove($missing)

        (Invoke-Report $Partial).StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
        Should -Invoke Get-CIPPAzDataTableEntity -Times 0 -Exactly
    }
}
