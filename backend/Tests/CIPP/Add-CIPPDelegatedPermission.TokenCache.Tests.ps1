BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:OriginalRoot = $env:CIPPRootPath
    $env:CIPPRootPath = $RepoRoot
    $script:OriginalLocation = Get-Location

    function Get-CIPPPartnerTenant { param($PartnerTenantId) }
    function New-GraphGETRequest { param($uri, $tenantid, $skipTokenCache, $NoAuthCheck) }
    function New-GraphPOSTRequest { param($uri, $tenantid, $body, $type, $NoAuthCheck) }
    function Clear-CippTokenCache { param($TenantFilter) }
    function Write-LogMessage { param($API, $tenant, $message, $Sev, $LogData) }
    function Get-NormalizedError { param($message) $message }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Add-CIPPDelegatedPermission.ps1')

    $script:Required = @(@{ resourceAppId = 'resource-app'; resourceAccess = @(@{ id = 'Thing.Read'; type = 'Scope' }) })
}

AfterAll {
    $env:CIPPRootPath = $script:OriginalRoot
    Set-Location $script:OriginalLocation
}

Describe 'Add-CIPPDelegatedPermission token cache' {
    BeforeEach {
        $script:Grants = @()
        Mock Clear-CippTokenCache {}
        Mock New-GraphPOSTRequest {}
        Mock New-GraphGETRequest {
            if ($uri -like '*oauth2PermissionGrants') { return $script:Grants }
            @(
                [pscustomobject]@{ appId = 'client-app'; id = 'client-sp'; displayName = 'CIPP-SAM' }
                [pscustomobject]@{ appId = 'resource-app'; id = 'resource-sp'; displayName = 'Resource' }
            )
        }
    }

    It 'drops cached tokens and remembered refusals when a grant is <Case>' -ForEach @(
        @{ Case = 'added'; Grants = @(); Method = 'POST' }
        @{ Case = 'updated'; Grants = @([pscustomobject]@{ id = 'grant'; consentType = 'AllPrincipals'; resourceId = 'resource-sp'; scope = 'Other.Read' }); Method = 'PATCH' }
    ) {
        $script:Grants = $Grants
        $null = Add-CIPPDelegatedPermission -RequiredResourceAccess $script:Required -ApplicationId 'client-app' -NoTranslateRequired $true -TenantFilter 'contoso.example'
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $type -eq $Method }
        Should -Invoke Clear-CippTokenCache -Times 1 -Exactly -ParameterFilter { $TenantFilter -eq 'contoso.example' }
    }

    It 'keeps the cache when nothing changed' {
        $script:Grants = @([pscustomobject]@{ id = 'grant'; consentType = 'AllPrincipals'; resourceId = 'resource-sp'; scope = 'Thing.Read' })
        $null = Add-CIPPDelegatedPermission -RequiredResourceAccess $script:Required -ApplicationId 'client-app' -NoTranslateRequired $true -TenantFilter 'contoso.example'
        Should -Invoke New-GraphPOSTRequest -Times 0 -Exactly
        Should -Invoke Clear-CippTokenCache -Times 0 -Exactly
    }
}

Describe 'Add-CIPPDelegatedPermission per-user grants' {
    BeforeEach {
        $script:Grants = @(
            [pscustomobject]@{ id = 'user-1'; consentType = 'Principal'; principalId = 'u1'; resourceId = 'resource-sp'; scope = 'Other.Read' }
            [pscustomobject]@{ id = 'user-2'; consentType = 'Principal'; principalId = 'u2'; resourceId = 'resource-sp'; scope = 'Thing.Read' }
        )
        Mock Clear-CippTokenCache {}
        Mock New-GraphPOSTRequest {}
        Mock New-GraphGETRequest {
            if ($uri -like '*oauth2PermissionGrants') { return $script:Grants }
            @(
                [pscustomobject]@{ appId = 'client-app'; id = 'client-sp'; displayName = 'Client' }
                [pscustomobject]@{ appId = 'resource-app'; id = 'resource-sp'; displayName = 'Resource' }
            )
        }
    }

    It 'creates a tenant-wide grant and leaves per-user grants alone' {
        $null = Add-CIPPDelegatedPermission -RequiredResourceAccess $script:Required -ApplicationId 'client-app' -NoTranslateRequired $true -TenantFilter 'contoso.example'
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter {
            $type -eq 'POST' -and ($body | ConvertFrom-Json).consentType -eq 'AllPrincipals' -and ($body | ConvertFrom-Json).scope -eq 'Thing.Read'
        }
    }

    It 'updates only the tenant-wide grant when both kinds exist' {
        $script:Grants += [pscustomobject]@{ id = 'tenant'; consentType = 'AllPrincipals'; resourceId = 'resource-sp'; scope = 'Other.Read' }
        $null = Add-CIPPDelegatedPermission -RequiredResourceAccess $script:Required -ApplicationId 'client-app' -NoTranslateRequired $true -TenantFilter 'contoso.example'
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly
        Should -Invoke New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $type -eq 'PATCH' -and $uri -like '*/tenant' }
    }
}
