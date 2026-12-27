BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTable { param($TableName) @{} }
    function Get-CIPPAzDataTableEntity {
        [pscustomobject]@{ config = (@{ Hudu = @{ Enabled = $true; BaseURL = 'https://hudu.example.com' } } | ConvertTo-Json -Compress) }
    }
    function Connect-HuduAPI { param($configuration) }
    function Get-NormalizedError { param($Message) $Message }
    function Write-LogMessage { param($API, $tenant, $message, $Sev) }
    function Register-CIPPExtensionScheduledTasks { $script:Registered++ }
    function Add-CIPPAzDataTableEntity { param($Entity, [switch]$Force) $script:Added.Add($Entity) }
    function Get-ExtensionMapping {
        param($Extension)
        if ($Extension -eq 'Halo') {
            @(
                [pscustomobject]@{ RowKey = 't-halo'; IntegrationId = '1033' }
                [pscustomobject]@{ RowKey = 't-dup'; IntegrationId = '50' }
            )
        } else {
            @([pscustomobject]@{ RowKey = 't-mapped'; IntegrationId = '9' })
        }
    }
    function Get-HuduWebsites { }
    function New-CIPPDbRequest {
        param($TenantFilter, $Type, $Fields)
        if ($TenantFilter -eq 'northwind.onmicrosoft.com') {
            [pscustomobject]@{ id = 'northwind.test'; isVerified = $true }
            [pscustomobject]@{ id = 'unverified.test'; isVerified = $false }
        }
    }
    function Get-Tenants {
        param([switch]$IncludeErrors)
        @(
            [pscustomobject]@{ customerId = 't-mapped'; displayName = 'Mapped'; defaultDomainName = 'mapped.test' }
            [pscustomobject]@{ customerId = 't-halo'; displayName = 'Contoso'; defaultDomainName = 'contoso.test' }
            [pscustomobject]@{ customerId = 't-name'; displayName = 'Fabrikam'; defaultDomainName = 'fabrikam.test' }
            [pscustomobject]@{ customerId = 't-dup'; displayName = 'Duplicate'; defaultDomainName = 'dup.test' }
            [pscustomobject]@{ customerId = 't-archived'; displayName = 'Old Co'; defaultDomainName = 'old.test' }
            [pscustomobject]@{ customerId = 't-domain'; displayName = 'Fabrikam'; defaultDomainName = 'Tailspin.test' }
            [pscustomobject]@{ customerId = 't-cached'; displayName = 'Northwind'; defaultDomainName = 'northwind.onmicrosoft.com' }
            [pscustomobject]@{ customerId = 't-split'; displayName = 'Split'; defaultDomainName = 'split.test'; initialDomainName = 'split.onmicrosoft.com' }
        )
    }
    function New-Company($Id, $Name, $HaloId, [bool]$Archived = $false) {
        [pscustomobject]@{
            id           = $Id
            name         = $Name
            archived     = $Archived
            integrations = @(if ($HaloId) { [pscustomobject]@{ integrator_name = 'halo'; sync_id = $HaloId; identifier = "$HaloId" } })
        }
    }

    . (Join-Path $RepoRoot 'Modules/CippExtensions/Public/Hudu/Invoke-HuduAutoMap.ps1')
}

Describe 'Invoke-HuduAutoMap' {
    BeforeEach {
        $script:Added = [System.Collections.Generic.List[object]]::new()
        $script:Registered = 0
    }

    Context 'Hudu returns companies synced from HaloPSA' {
        BeforeEach {
            function Get-HuduCompanies {
                @(
                    New-Company 9 'Mapped' 9
                    New-Company 11 'Contoso Group' 1033
                    New-Company 12 'Contoso' 7
                    New-Company 20 'Fabrikam' $null
                    New-Company 30 'Duplicate' 50
                    New-Company 31 'Duplicate Holdings' 50
                    New-Company 40 'Old Co' $null $true
                )
            }
            $script:Result = Invoke-HuduAutoMap -CIPPMapping @{}
            $script:ByTenant = @{}
            foreach ($Row in $script:Added) { $script:ByTenant[$Row.RowKey] = $Row }
        }

        It 'maps through the tenant''s HaloPSA client ahead of a company with the same name' {
            $script:ByTenant['t-halo'].IntegrationId | Should -Be '11'
        }

        It 'falls back to an exact company name match when the tenant has no HaloPSA client' {
            $script:ByTenant['t-name'].IntegrationId | Should -Be '20'
            $script:ByTenant['t-name'].SyncPasswords | Should -BeTrue
        }

        It 'skips a tenant whose HaloPSA client is on several Hudu companies' {
            $script:ByTenant.ContainsKey('t-dup') | Should -BeFalse
            $script:Result | Should -BeLike '*Duplicate (HaloPSA client 50 on 2 companies)*'
        }

        It 'ignores archived companies' {
            $script:ByTenant.ContainsKey('t-archived') | Should -BeFalse
        }

        It 'never rewrites an existing mapping and registers sync tasks for the new ones' {
            $script:ByTenant.ContainsKey('t-mapped') | Should -BeFalse
            $script:Added.Count | Should -Be 3
            $script:Registered | Should -Be 1
        }
    }

    Context 'Hudu has websites on tenant domains' {
        BeforeEach {
            function Get-HuduCompanies {
                @(
                    New-Company 20 'Fabrikam' $null
                    New-Company 60 'Tailspin Toys' $null
                    New-Company 61 'Northwind Traders' $null
                    New-Company 62 'Split' $null
                    New-Company 40 'Old Co' $null $true
                )
            }
            function Get-HuduWebsites {
                @(
                    [pscustomobject]@{ name = 'https://www.tailspin.test/shop'; company_id = 60 }
                    [pscustomobject]@{ name = 'https://northwind.test'; company_id = 61 }
                    [pscustomobject]@{ name = 'https://unverified.test'; company_id = 20 }
                    [pscustomobject]@{ name = 'https://split.test'; company_id = 60 }
                    [pscustomobject]@{ name = 'http://split.onmicrosoft.com'; company_id = 61 }
                    [pscustomobject]@{ name = 'https://old.test'; company_id = 40 }
                )
            }
            $script:Result = Invoke-HuduAutoMap -CIPPMapping @{}
            $script:ByTenant = @{}
            foreach ($Row in $script:Added) { $script:ByTenant[$Row.RowKey] = $Row }
        }

        It 'maps by the default domain''s website ahead of a company with the same name' {
            $script:ByTenant['t-domain'].IntegrationId | Should -Be '60'
            $script:ByTenant['t-domain'].IntegrationName | Should -Be 'Tailspin Toys'
        }

        It 'maps by a verified domain from the tenant''s cached domain list' {
            $script:ByTenant['t-cached'].IntegrationId | Should -Be '61'
        }

        It 'skips a tenant whose domains sit on websites of several companies' {
            $script:ByTenant.ContainsKey('t-split') | Should -BeFalse
            $script:Result | Should -BeLike '*Split (domains on websites of 2 companies)*'
        }

        It 'ignores websites of archived companies' {
            $script:ByTenant.ContainsKey('t-archived') | Should -BeFalse
        }
    }

    It 'does not touch sync tasks when nothing new was mapped' {
        function Get-HuduCompanies { @(New-Company 9 'Mapped' 9) }

        $null = Invoke-HuduAutoMap -CIPPMapping @{}

        $script:Added.Count | Should -Be 0
        $script:Registered | Should -Be 0
    }
}
