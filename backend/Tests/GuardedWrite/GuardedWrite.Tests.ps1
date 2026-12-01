BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Guarded = Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite'
    foreach ($Name in @('Test-CIPPGuardedWriteRequest', 'Get-CIPPGraphWritePlan', 'Get-CIPPExoAllowlistedCmdletPlan', 'Test-CIPPTeamsAppPackage', 'ConvertTo-CIPPGuardedWriteRedacted', 'Protect-CIPPAuthMethod', 'Merge-CIPPCAPolicyUpdate', 'Test-CIPPCAPolicyRemoval')) {
        $Path = Join-Path $Guarded "$Name.ps1"
        if (-not (Test-Path $Path)) {
            $Path = Join-Path $RepoRoot "Modules/CIPPCore/Public/ConditionalAccess/$Name.ps1"
        }
        . $Path
    }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Private/Resolve-CIPPGuardedWriteConfigPath.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Private/Test-CIPPExoParameterName.ps1')
    $script:CIPPGuardedWriteHits = [System.Collections.Generic.List[object]]::new()
}

Describe 'Guarded write envelope' {
    BeforeEach { $script:CIPPGuardedWriteHits = [System.Collections.Generic.List[object]]::new() }

    It 'rejects a missing or short ticket before any other work' {
        $Request = @{ Body = @{ tenantFilter = 'contoso.onmicrosoft.com'; TicketNumber = '12' }; Headers = @{} }
        $Result = Test-CIPPGuardedWriteRequest -Request $Request -IsWrite
        $Result.Ok | Should -BeFalse
        $Result.StatusCode | Should -Be 400
    }

    It 'accepts a 6 to 8 digit ticket and treats the string false as WhatIf off' {
        $Request = @{ Body = @{ tenantFilter = 'contoso.onmicrosoft.com'; TicketNumber = '327521'; WhatIf = 'false' }; Headers = @{ 'x-ms-client-principal-name' = 'tech@msp.com' } }
        $Result = Test-CIPPGuardedWriteRequest -Request $Request -IsWrite
        $Result.Ok | Should -BeTrue
        $Result.WhatIf | Should -BeFalse
        $Result.Caller | Should -Be 'tech@msp.com'
    }

    It 'keeps omitted dryRun as execute unless DefaultDryRun is set' {
        $Legacy = Test-CIPPGuardedWriteRequest -Request @{ Body = @{ tenantFilter = 'contoso.onmicrosoft.com'; ticketNumber = '3275215'; reason = 'legacy' }; Headers = @{} } -IsWrite
        $Legacy.DryRun | Should -BeFalse
        $NewDefault = Test-CIPPGuardedWriteRequest -Request @{ Body = @{ tenantFilter = 'contoso.onmicrosoft.com'; ticketNumber = '3275215'; reason = 'new' }; Headers = @{} } -IsWrite -DefaultDryRun
        $NewDefault.DryRun | Should -BeTrue
    }

    It 'accepts ticketNumber and dryRun, and rejects a missing ticket' {
        $Missing = Test-CIPPGuardedWriteRequest -Request @{ Body = @{ tenantFilter = 'contoso.onmicrosoft.com'; dryRun = $true }; Headers = @{} } -IsWrite
        $Missing.Ok | Should -BeFalse
        $Missing.StatusCode | Should -Be 400
        $Missing.Message | Should -Match 'ticketNumber'

        $BlankTenant = Test-CIPPGuardedWriteRequest -Request @{ Body = @{ tenantFilter = ' '; ticketNumber = '3275215' }; Headers = @{} } -IsWrite
        $BlankTenant.StatusCode | Should -Be 400
        $BlankTenant.Message | Should -Match 'tenantFilter'

        $Dry = Test-CIPPGuardedWriteRequest -Request @{ Body = @{ tenantFilter = 'contoso.onmicrosoft.com'; ticketNumber = '3275215'; dryRun = $true; reason = 'ticket 3275215' }; Headers = @{} } -IsWrite
        $Dry.Ok | Should -BeTrue
        $Dry.DryRun | Should -BeTrue
        $Dry.WhatIf | Should -BeTrue
        $Dry.Ticket | Should -Be '3275215'
        $Dry.Reason | Should -Be 'ticket 3275215'
    }

    It 'keeps omitted dryRun as execute unless DefaultDryRun is set' {
        $Legacy = Test-CIPPGuardedWriteRequest -Request @{ Body = @{ tenantFilter = 'contoso.onmicrosoft.com'; ticketNumber = '3275215'; reason = 'legacy' }; Headers = @{} } -IsWrite
        $Legacy.Ok | Should -BeTrue
        $Legacy.DryRun | Should -BeFalse

        $NewDefault = Test-CIPPGuardedWriteRequest -Request @{ Body = @{ tenantFilter = 'contoso.onmicrosoft.com'; ticketNumber = '3275215'; reason = 'new' }; Headers = @{} } -IsWrite -DefaultDryRun
        $NewDefault.Ok | Should -BeTrue
        $NewDefault.DryRun | Should -BeTrue

        $Explicit = Test-CIPPGuardedWriteRequest -Request @{ Body = @{ tenantFilter = 'contoso.onmicrosoft.com'; ticketNumber = '3275215'; dryRun = $false; reason = 'run' }; Headers = @{} } -IsWrite -DefaultDryRun
        $Explicit.DryRun | Should -BeFalse
    }

    It 'returns 429 after 10 writes for the same tenant in a minute' {
        $Request = @{ Body = @{ tenantFilter = 'contoso.onmicrosoft.com'; TicketNumber = '327521' }; Headers = @{} }
        foreach ($Index in 1..10) { (Test-CIPPGuardedWriteRequest -Request $Request -IsWrite).Ok | Should -BeTrue }
        $Limited = Test-CIPPGuardedWriteRequest -Request $Request -IsWrite
        $Limited.Ok | Should -BeFalse
        $Limited.StatusCode | Should -Be 429
        $Limited.RetryAfter | Should -Be 60
    }
}

Describe 'ExecGraphWrite allowlist' {
    It 'rejects a path that is not on the allowlist' {
        $Plan = Get-CIPPGraphWritePlan -Method POST -Path 'users/1' -ApiVersion v1.0 -Body @{}
        $Plan.Allowed | Should -BeFalse
        $Plan.Reason | Should -Match 'not on the allowlist'
    }

    It 'defaults oauth grants to Principal and refuses AllPrincipals without the elevated role' {
        $Default = Get-CIPPGraphWritePlan -Method POST -Path 'oauth2PermissionGrants' -ApiVersion v1.0 -Body @{}
        $Default.Allowed | Should -BeTrue
        $Default.Body.consentType | Should -Be 'Principal'

        $Elevated = Get-CIPPGraphWritePlan -Method POST -Path 'oauth2PermissionGrants' -ApiVersion v1.0 -Body @{ consentType = 'AllPrincipals' }
        $Elevated.Allowed | Should -BeFalse
        $Elevated.Reason | Should -Match 'Principal'

        $AppId = '11111111-1111-1111-1111-111111111111'
        (Get-CIPPGraphWritePlan -Method DELETE -Path "servicePrincipals/$AppId/appRoleAssignments/$AppId" -ApiVersion v1.0 -Body $null).Allowed | Should -BeTrue
        (Get-CIPPGraphWritePlan -Method DELETE -Path "servicePrincipals/$AppId/appRoleAssignedTo/$AppId" -ApiVersion beta -Body $null).Allowed | Should -BeTrue
        (Get-CIPPGraphWritePlan -Method POST -Path 'chats/19:meeting/installedApps' -ApiVersion v1.0 -Body @{}).Allowed | Should -BeTrue
        (Get-CIPPGraphWritePlan -Method DELETE -Path "chats/19:meeting/installedApps/$AppId" -ApiVersion v1.0 -Body $null).Allowed | Should -BeTrue
        (Get-CIPPGraphWritePlan -Method DELETE -Path "appCatalogs/teamsApps/$AppId" -ApiVersion beta -Body $null).Allowed | Should -BeTrue
        (Get-CIPPGraphWritePlan -Method DELETE -Path "applications/$AppId" -ApiVersion v1.0 -Body $null).Allowed | Should -BeTrue
        (Get-CIPPGraphWritePlan -Method DELETE -Path "servicePrincipals/$AppId" -ApiVersion v1.0 -Body $null).Allowed | Should -BeTrue
        (Get-CIPPGraphWritePlan -Method DELETE -Path 'applications' -ApiVersion v1.0 -Body $null).Allowed | Should -BeFalse
    }

    It 'accepts PATCH policies/authorizationPolicy on v1.0 and beta with delegated auth' {
        $V1 = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body @{ allowedToUseSSPR = $false }
        $V1.Allowed | Should -BeTrue
        $V1.Uri | Should -Be 'https://graph.microsoft.com/v1.0/policies/authorizationPolicy'
        $V1.AsApp | Should -Be $false
        
        $Beta = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion beta -Body @{ allowedToUseSSPR = $true }
        $Beta.Allowed | Should -BeTrue
        $Beta.Uri | Should -Be 'https://graph.microsoft.com/beta/policies/authorizationPolicy'
        $Beta.AsApp | Should -Be $false
    }

    It 'rejects POST, PUT, DELETE on policies/authorizationPolicy with valid body' {
        $ValidBody = @{ allowedToUseSSPR = $false }
        $Post = Get-CIPPGraphWritePlan -Method POST -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body $ValidBody
        $Post.Allowed | Should -BeFalse
        $Post.Reason | Should -Match 'not on the allowlist'
        
        $Put = Get-CIPPGraphWritePlan -Method PUT -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body $ValidBody
        $Put.Allowed | Should -BeFalse
        $Put.Reason | Should -Match 'not on the allowlist'
        
        $Delete = Get-CIPPGraphWritePlan -Method DELETE -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body $null
        $Delete.Allowed | Should -BeFalse
        $Delete.Reason | Should -Match 'not on the allowlist'
    }

    It 'rejects subpaths of policies/authorizationPolicy' {
        (Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy/extra' -ApiVersion v1.0 -Body @{}).Allowed | Should -BeFalse
        (Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy/settings' -ApiVersion beta -Body @{}).Allowed | Should -BeFalse
    }

    It 'rejects query strings and traversal on policies/authorizationPolicy' {
        $ValidBody = @{ allowedToUseSSPR = $false }
        $Query = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy?$select=id' -ApiVersion v1.0 -Body $ValidBody
        $Query.Allowed | Should -BeFalse
        $Query.Reason | Should -Match 'invalid characters'
        
        $Traversal = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/../authorizationPolicy' -ApiVersion v1.0 -Body $ValidBody
        $Traversal.Allowed | Should -BeFalse
        $Traversal.Reason | Should -Match 'invalid characters'
    }

    It 'rejects path traversal and URI smuggling attempts' {
        $ValidBody = @{ allowedToUseSSPR = $false }
        
        $BackslashTraversal = Get-CIPPGraphWritePlan -Method POST -Path 'oauth2PermissionGrants/foo\..\policies\authorizationPolicy' -ApiVersion v1.0 -Body $ValidBody
        $BackslashTraversal.Allowed | Should -BeFalse
        $BackslashTraversal.Reason | Should -Match 'invalid characters'
        
        $ServicePrincipalTraversal = Get-CIPPGraphWritePlan -Method DELETE -Path 'servicePrincipals/..\policies\authorizationPolicy/appRoleAssignments' -ApiVersion v1.0 -Body $null
        $ServicePrincipalTraversal.Allowed | Should -BeFalse
        $ServicePrincipalTraversal.Reason | Should -Match 'invalid characters'
        
        $Fragment = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy#frag' -ApiVersion v1.0 -Body $ValidBody
        $Fragment.Allowed | Should -BeFalse
        $Fragment.Reason | Should -Match 'invalid characters'
        
        $PercentEncoded = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy%2fextra' -ApiVersion v1.0 -Body $ValidBody
        $PercentEncoded.Allowed | Should -BeFalse
        $PercentEncoded.Reason | Should -Match 'invalid characters'
        
        $Whitespace = Get-CIPPGraphWritePlan -Method POST -Path 'servicePrincipals/a b/appRoleAssignments' -ApiVersion v1.0 -Body @{}
        $Whitespace.Allowed | Should -BeFalse
        $Whitespace.Reason | Should -Match 'invalid characters'
        
        $DoubleSlash = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies//authorizationPolicy' -ApiVersion v1.0 -Body $ValidBody
        $DoubleSlash.Allowed | Should -BeFalse
        $DoubleSlash.Reason | Should -Match 'invalid characters'
        
        $OAuth2Traversal = Get-CIPPGraphWritePlan -Method PATCH -Path 'oauth2PermissionGrants/..\policies\authorizationPolicy' -ApiVersion v1.0 -Body $ValidBody
        $OAuth2Traversal.Allowed | Should -BeFalse
        $OAuth2Traversal.Reason | Should -Match 'invalid characters'
        
        $AppTraversal = Get-CIPPGraphWritePlan -Method DELETE -Path 'applications/..\users\00000000-0000-0000-0000-000000000001' -ApiVersion v1.0 -Body $null
        $AppTraversal.Allowed | Should -BeFalse
        $AppTraversal.Reason | Should -Match 'invalid characters'
        
        $ServicePrincipalUserTraversal = Get-CIPPGraphWritePlan -Method POST -Path 'servicePrincipals/..\users\00000000-0000-0000-0000-000000000001/appRoleAssignments' -ApiVersion v1.0 -Body @{}
        $ServicePrincipalUserTraversal.Allowed | Should -BeFalse
        $ServicePrincipalUserTraversal.Reason | Should -Match 'invalid characters'
    }

    It 'accepts allowedToUseSSPR with boolean true and false' {
        $FalseBody = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body @{ allowedToUseSSPR = $false }
        $FalseBody.Allowed | Should -BeTrue
        $FalseBody.Body.allowedToUseSSPR | Should -Be $false
        $FalseBody.Body.Count | Should -Be 1

        $TrueBody = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body @{ allowedToUseSSPR = $true }
        $TrueBody.Allowed | Should -BeTrue
        $TrueBody.Body.allowedToUseSSPR | Should -Be $true
        $TrueBody.Body.Count | Should -Be 1
    }

    It 'rejects missing or null body for policies/authorizationPolicy' {
        $NullBody = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body $null
        $NullBody.Allowed | Should -BeFalse
        $NullBody.Reason | Should -Match 'non-null object'
    }

    It 'rejects empty body for policies/authorizationPolicy' {
        $Empty = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body @{}
        $Empty.Allowed | Should -BeFalse
        $Empty.Reason | Should -Match 'allowedToUseSSPR'
    }

    It 'rejects extra fields in policies/authorizationPolicy body' {
        $Extra = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body @{ allowedToUseSSPR = $false; defaultUserRolePermissions = @{} }
        $Extra.Allowed | Should -BeFalse
        $Extra.Reason | Should -Match 'defaultUserRolePermissions'

        $Multiple = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body @{ 
            allowedToUseSSPR = $true
            allowInvitesFrom = 'everyone'
            blockMsolPowerShell = $false
        }
        $Multiple.Allowed | Should -BeFalse
        $Multiple.Reason | Should -Match 'allowInvitesFrom|blockMsolPowerShell'
    }

    It 'rejects wrong-case key allowedtousesspr for policies/authorizationPolicy' {
        $WrongCase = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body @{ allowedtousesspr = $false }
        $WrongCase.Allowed | Should -BeFalse
        $WrongCase.Reason | Should -Match 'exact case-sensitive|Unknown or disallowed'
    }

    It 'rejects zero-width character in key name for policies/authorizationPolicy' {
        $ZeroWidth = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body @{ "allowedToUseSSPR$([char]0x200B)" = $false }
        $ZeroWidth.Allowed | Should -BeFalse
        $ZeroWidth.Reason | Should -Match 'exact case-sensitive|Unknown or disallowed'
    }

    It 'rejects non-boolean values for allowedToUseSSPR' {
        $String = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body @{ allowedToUseSSPR = 'false' }
        $String.Allowed | Should -BeFalse
        $String.Reason | Should -Match 'boolean'

        $StringTrue = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body @{ allowedToUseSSPR = 'true' }
        $StringTrue.Allowed | Should -BeFalse
        $StringTrue.Reason | Should -Match 'boolean'

        $Zero = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body @{ allowedToUseSSPR = 0 }
        $Zero.Allowed | Should -BeFalse
        $Zero.Reason | Should -Match 'boolean'

        $One = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body @{ allowedToUseSSPR = 1 }
        $One.Allowed | Should -BeFalse
        $One.Reason | Should -Match 'boolean'

        $Array = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body @{ allowedToUseSSPR = @() }
        $Array.Allowed | Should -BeFalse
        $Array.Reason | Should -Match 'boolean'

        $Object = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body @{ allowedToUseSSPR = @{} }
        $Object.Allowed | Should -BeFalse
        $Object.Reason | Should -Match 'boolean'
    }

    It 'rejects empty-string key smuggling for policies/authorizationPolicy' {
        $EmptyKey = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body @{ '' = 'x'; allowedToUseSSPR = $false }
        $EmptyKey.Allowed | Should -BeFalse
        $EmptyKey.Reason | Should -Match 'requires exactly one field: allowedToUseSSPR'
    }

    It 'accepts PSCustomObject body for policies/authorizationPolicy' {
        $Obj = [PSCustomObject]@{ allowedToUseSSPR = $false }
        $Plan = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body $Obj
        $Plan.Allowed | Should -BeTrue
        $Plan.Body.allowedToUseSSPR | Should -Be $false
        $Plan.Body.Count | Should -Be 1

        $ObjTrue = [PSCustomObject]@{ allowedToUseSSPR = $true }
        $PlanTrue = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body $ObjTrue
        $PlanTrue.Allowed | Should -BeTrue
        $PlanTrue.Body.allowedToUseSSPR | Should -Be $true
    }

    It 'rejects PSCustomObject with extra fields for policies/authorizationPolicy' {
        $ObjExtra = [PSCustomObject]@{ allowedToUseSSPR = $false; defaultUserRolePermissions = @{} }
        $PlanExtra = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body $ObjExtra
        $PlanExtra.Allowed | Should -BeFalse
        $PlanExtra.Reason | Should -Match 'defaultUserRolePermissions'
    }

    It 'rejects non-object types for policies/authorizationPolicy body' {
        (Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body 'string').Allowed | Should -BeFalse
        (Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body 123).Allowed | Should -BeFalse
        (Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body $true).Allowed | Should -BeFalse
        (Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion v1.0 -Body @('array')).Allowed | Should -BeFalse
    }

    It 'rejects path with dot-segment (chats/./installedApps)' {
        $DotSegment = Get-CIPPGraphWritePlan -Method POST -Path 'chats/./installedApps' -ApiVersion v1.0 -Body @{}
        $DotSegment.Allowed | Should -BeFalse
        $DotSegment.Reason | Should -Match 'URI normalization detected'
    }

    It 'rejects path with semicolon (applications/x;y)' {
        $Semicolon = Get-CIPPGraphWritePlan -Method DELETE -Path 'applications/x;y' -ApiVersion v1.0 -Body $null
        $Semicolon.Allowed | Should -BeFalse
        $Semicolon.Reason | Should -Match 'not on the allowlist'
    }

    It 'rejects uppercase path due to case-sensitive allowlist match (OAUTH2PERMISSIONGRANTS/x)' {
        $Uppercase = Get-CIPPGraphWritePlan -Method PATCH -Path 'OAUTH2PERMISSIONGRANTS/x' -ApiVersion v1.0 -Body @{}
        $Uppercase.Allowed | Should -BeFalse
        $Uppercase.Reason | Should -Match 'not on the allowlist'
    }

    It 'rejects uppercase ApiVersion due to Ordinal comparison (V1.0)' {
        $UppercaseVersion = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion 'V1.0' -Body @{ allowedToUseSSPR = $false }
        $UppercaseVersion.Allowed | Should -BeFalse
        $UppercaseVersion.Reason | Should -Match "ApiVersion 'V1.0' is not allowed"
    }

    It 'rejects ApiVersion with NUL byte' {
        $NulByte = Get-CIPPGraphWritePlan -Method PATCH -Path 'policies/authorizationPolicy' -ApiVersion "v1.0$([char]0)" -Body @{ allowedToUseSSPR = $false }
        $NulByte.Allowed | Should -BeFalse
        $NulByte.Reason | Should -Match "ApiVersion .* is not allowed"
    }
}

Describe 'ExecGraphWrite endpoint integration' {
    BeforeAll {
        class HttpResponseContext { [int]$StatusCode; [object]$Body; [object]$Headers }
        $Accelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
        if (-not $Accelerators::Get.ContainsKey('HttpStatusCode')) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }
        if (-not $Accelerators::Get.ContainsKey('HttpResponseContext')) { $Accelerators::Add('HttpResponseContext', [HttpResponseContext]) }
        
        $EntrypointPath = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Tenant/Applications/Invoke-ExecGraphWrite.ps1'
        . $EntrypointPath
        
        function New-GraphGetRequest { param($uri, $tenantid, $asApp, [bool]$noPagination, [switch]$SkipValueExtraction) }
        function New-GraphPOSTRequest { param($uri, $tenantid, $type, $body, $asApp) }
        function Add-CIPPGuardedWriteAudit { param($Endpoint, $Tenant, $Ticket, $Caller, $Request, $Before, $After, [bool]$DryRun, $Result) }
        function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev) }
    }

    BeforeEach {
        Mock -CommandName Test-CIPPGuardedWriteRequest -MockWith {
            [pscustomobject]@{ Ok = $true; Tenant = 'contoso.onmicrosoft.com'; Ticket = '3282531'; Caller = 'test@example.com'; WhatIf = $Request.Body.dryRun; DryRun = $Request.Body.dryRun }
        }
        Mock -CommandName New-GraphGetRequest -MockWith {
            [pscustomobject]@{ id = 'authorizationPolicy'; allowedToUseSSPR = $true }
        }
        Mock -CommandName New-GraphPOSTRequest -MockWith {
            [pscustomobject]@{ id = 'authorizationPolicy'; allowedToUseSSPR = $false }
        }
        Mock -CommandName Add-CIPPGuardedWriteAudit -MockWith { 'audit-123' }
        Mock -CommandName Write-LogMessage -MockWith { }
    }

    It 'dryRun true on PATCH policies/authorizationPolicy calls GET only with delegated auth, no PATCH' {
        $Request = @{
            Body = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3282531'
                dryRun = $true
                Method = 'PATCH'
                Path = 'policies/authorizationPolicy'
                ApiVersion = 'v1.0'
                Body = @{ allowedToUseSSPR = $false }
            }
            Headers = @{}
            Params = @{ CIPPEndpoint = 'ExecGraphWrite' }
        }

        $Result = Invoke-ExecGraphWrite -Request $Request -TriggerMetadata @{}

        $Result.StatusCode | Should -Be 200
        $Result.Body.Status | Should -Be 'DryRun'
        $Result.Body.Before.allowedToUseSSPR | Should -Be $true
        $Result.Body.After | Should -Be $null
        $Result.Body.AuditId | Should -Be 'audit-123'

        Should -Invoke -CommandName New-GraphGetRequest -Times 1 -Exactly -ParameterFilter { $asApp -eq $false }
        Should -Invoke -CommandName New-GraphPOSTRequest -Times 0 -Exactly
        Should -Invoke -CommandName Add-CIPPGuardedWriteAudit -Times 1 -Exactly -ParameterFilter { $DryRun -eq $true -and $Before -ne $null -and $After -eq $null }
    }

    It 'dryRun false on PATCH policies/authorizationPolicy calls GET twice with delegated auth and PATCH once with strict body' {
        $script:GetCallCount = 0
        $script:PatchPayload = $null
        $script:AuditBefore = $null
        $script:AuditAfter = $null
        
        Mock -CommandName New-GraphGetRequest -MockWith {
            param($uri, $tenantid, $asApp, $noPagination, $SkipValueExtraction)
            $script:GetCallCount++
            if ($script:GetCallCount -eq 1) {
                [pscustomobject]@{ id = 'authorizationPolicy'; allowedToUseSSPR = $true }
            } else {
                [pscustomobject]@{ id = 'authorizationPolicy'; allowedToUseSSPR = $false }
            }
        }
        
        Mock -CommandName New-GraphPOSTRequest -MockWith {
            param($uri, $tenantid, $type, $body, $asApp)
            if ($type -eq 'PATCH') {
                $script:PatchPayload = $body
            }
            [pscustomobject]@{ id = 'authorizationPolicy'; allowedToUseSSPR = $false }
        }
        
        Mock -CommandName Add-CIPPGuardedWriteAudit -MockWith {
            param($Endpoint, $Tenant, $Ticket, $Caller, $Request, $Before, $After, $DryRun, $Result)
            $script:AuditBefore = $Before
            $script:AuditAfter = $After
            'audit-123'
        }

        $Request = @{
            Body = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3282531'
                dryRun = $false
                Method = 'PATCH'
                Path = 'policies/authorizationPolicy'
                ApiVersion = 'v1.0'
                Body = @{ allowedToUseSSPR = $false }
            }
            Headers = @{}
            Params = @{ CIPPEndpoint = 'ExecGraphWrite' }
        }

        $Result = Invoke-ExecGraphWrite -Request $Request -TriggerMetadata @{}

        $Result.StatusCode | Should -Be 200
        $Result.Body.Status | Should -Be 'Success'
        $Result.Body.Before.allowedToUseSSPR | Should -Be $true
        $Result.Body.After.allowedToUseSSPR | Should -Be $false
        $Result.Body.AuditId | Should -Be 'audit-123'

        Should -Invoke -CommandName New-GraphGetRequest -Times 2 -Exactly -ParameterFilter { $asApp -eq $false }
        Should -Invoke -CommandName New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $asApp -eq $false -and $type -eq 'PATCH' }
        
        $script:PatchPayload | Should -Not -BeNullOrEmpty
        $PayloadObj = $script:PatchPayload | ConvertFrom-Json
        $PayloadObj.allowedToUseSSPR | Should -Be $false
        @($PayloadObj.PSObject.Properties).Count | Should -Be 1
        
        $script:AuditBefore | Should -Not -BeNullOrEmpty
        $script:AuditAfter | Should -Not -BeNullOrEmpty
        $script:AuditBefore.allowedToUseSSPR | Should -Be $true
        $script:AuditAfter.allowedToUseSSPR | Should -Be $false
    }

    It 'surfaces AfterReadError when post-PATCH GET fails without masking PATCH success' {
        $script:GetCallCount = 0
        $script:AuditBefore = $null
        $script:AuditAfter = $null
        
        Mock -CommandName New-GraphGetRequest -MockWith {
            $script:GetCallCount++
            if ($script:GetCallCount -eq 1) {
                [pscustomobject]@{ id = 'authorizationPolicy'; allowedToUseSSPR = $true }
            } else {
                throw 'After read failed'
            }
        }
        
        Mock -CommandName Add-CIPPGuardedWriteAudit -MockWith {
            param($Endpoint, $Tenant, $Ticket, $Caller, $Request, $Before, $After, $DryRun, $Result)
            $script:AuditBefore = $Before
            $script:AuditAfter = $After
            'audit-123'
        }

        $Request = @{
            Body = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3282531'
                dryRun = $false
                Method = 'PATCH'
                Path = 'policies/authorizationPolicy'
                ApiVersion = 'v1.0'
                Body = @{ allowedToUseSSPR = $false }
            }
            Headers = @{}
            Params = @{ CIPPEndpoint = 'ExecGraphWrite' }
        }

        $Result = Invoke-ExecGraphWrite -Request $Request -TriggerMetadata @{}

        $Result.StatusCode | Should -Be 200
        $Result.Body.Status | Should -Be 'Success'
        $Result.Body.AfterReadError | Should -Match 'After read failed'
        $Result.Body.After.allowedToUseSSPR | Should -Be $false

        Should -Invoke -CommandName New-GraphPOSTRequest -Times 1 -Exactly
    }

    It 'rejects disallowed extra field with 403, no PATCH call, audit recorded' {
        $Request = @{
            Body = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3282531'
                dryRun = $false
                Method = 'PATCH'
                Path = 'policies/authorizationPolicy'
                ApiVersion = 'v1.0'
                Body = @{ allowedToUseSSPR = $false; defaultUserRolePermissions = @{} }
            }
            Headers = @{}
            Params = @{ CIPPEndpoint = 'ExecGraphWrite' }
        }

        $Result = Invoke-ExecGraphWrite -Request $Request -TriggerMetadata @{}

        $Result.StatusCode | Should -Be 403
        $Result.Body.Status | Should -Be 'Failed'
        $Result.Body.Results | Should -Match 'defaultUserRolePermissions'
        $Result.Body.AuditId | Should -Be 'audit-123'

        Should -Invoke -CommandName New-GraphPOSTRequest -Times 0 -Exactly
        Should -Invoke -CommandName Add-CIPPGuardedWriteAudit -Times 1 -Exactly -ParameterFilter { $DryRun -eq $false -and $Result -match 'defaultUserRolePermissions' }
    }

    It 'accepts PATCH policies/identitySecurityDefaultsEnforcementPolicy with After-GET using app-only auth' {
        $script:GetCallCount = 0
        $script:AuditBefore = $null
        $script:AuditAfter = $null
        
        Mock -CommandName New-GraphGetRequest -MockWith {
            $script:GetCallCount++
            if ($script:GetCallCount -eq 1) {
                [pscustomobject]@{ id = 'identitySecurityDefaultsEnforcementPolicy'; isEnabled = $false }
            } else {
                [pscustomobject]@{ id = 'identitySecurityDefaultsEnforcementPolicy'; isEnabled = $true }
            }
        }
        
        Mock -CommandName New-GraphPOSTRequest -MockWith {
            [pscustomobject]@{ id = 'identitySecurityDefaultsEnforcementPolicy'; isEnabled = $true }
        }
        
        Mock -CommandName Add-CIPPGuardedWriteAudit -MockWith {
            param($Endpoint, $Tenant, $Ticket, $Caller, $Request, $Before, $After, $DryRun, $Result)
            $script:AuditBefore = $Before
            $script:AuditAfter = $After
            'audit-123'
        }

        $Request = @{
            Body = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3282531'
                dryRun = $false
                Method = 'PATCH'
                Path = 'policies/identitySecurityDefaultsEnforcementPolicy'
                ApiVersion = 'v1.0'
                Body = @{ isEnabled = $true }
            }
            Headers = @{}
            Params = @{ CIPPEndpoint = 'ExecGraphWrite' }
        }

        $Result = Invoke-ExecGraphWrite -Request $Request -TriggerMetadata @{}

        $Result.StatusCode | Should -Be 200
        $Result.Body.Status | Should -Be 'Success'
        $Result.Body.Before.isEnabled | Should -Be $false
        $Result.Body.After.isEnabled | Should -Be $true

        Should -Invoke -CommandName New-GraphGetRequest -Times 2 -Exactly -ParameterFilter { $asApp -eq $true }
        Should -Invoke -CommandName New-GraphPOSTRequest -Times 1 -Exactly -ParameterFilter { $asApp -eq $true -and $type -eq 'PATCH' }
    }
}

Describe 'ExecExoAllowlistedCmdlet allowlist' {
    It 'rejects Remove-Mailbox and an unknown parameter' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Remove-Mailbox' -Parameters @{ Identity = 'a' }).Allowed | Should -BeFalse
        $Unknown = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-Mailbox' -Parameters @{ Identity = 'a'; ForwardingSmtpAddress = 'x' }
        $Unknown.Allowed | Should -BeFalse
        $Unknown.Reason | Should -Match 'not allowed'
    }

    It 'rejects TrustedSendersToAdd on junk configuration' {
        $Plan = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MailboxJunkEmailConfiguration' -Parameters @{
            Identity            = 'user@contoso.com'
            TrustedSendersToAdd = @('sender@example.com')
        }
        $Plan.Allowed | Should -BeFalse
        $Plan.Reason | Should -Match 'TrustedSendersToAdd'
    }

    It 'accepts a junk list and an Application role assignment' {
        $Junk = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MailboxJunkEmailConfiguration' -Parameters @{
            Identity                 = 'user@contoso.com'
            TrustedSendersAndDomains = @{ Add = @('sender@example.com'); Remove = @() }
        }
        $Junk.Allowed | Should -BeTrue
        $Role = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'New-ManagementRoleAssignment' -Parameters @{ App = 'app'; Role = 'Application Mail.Read' }
        $Role.Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'New-ManagementRoleAssignment' -Parameters @{ App = 'app'; Role = 'Application Calendars.Read' }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'New-ManagementRoleAssignment' -Parameters @{ App = 'app'; Role = 'Application Mail.ReadBasic' }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'New-ManagementRoleAssignment' -Parameters @{ App = 'app'; Role = 'Application Mail.ReadWrite' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'New-ManagementRoleAssignment' -Parameters @{ App = 'app'; Role = 'Organization Management' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Remove-ServicePrincipal' -Parameters @{ Identity = 'sp' }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Remove-ManagementScope' -Parameters @{ Identity = 'scope' }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Remove-ManagementScope' -Parameters @{ Identity = 'scope'; Name = 'extra' }).Allowed | Should -BeFalse
    }

    It 'accepts Set-AcceptedDomain with valid Identity and DomainType' {
        $Valid = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = 'contoso.com'; DomainType = 'Authoritative' }
        $Valid.Allowed | Should -BeTrue
        $Valid.Parameters.Identity | Should -Be 'contoso.com'
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = 'example.com'; DomainType = 'InternalRelay' }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = 'example.com'; DomainType = 'ExternalRelay' }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = 'sub.domain.example.org'; DomainType = 'Authoritative' }).Parameters.Identity | Should -Be 'sub.domain.example.org'
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = '  sub.domain.example.org  '; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
    }

    It 'rejects Set-AcceptedDomain with missing required parameters' {
        $NoIdentity = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ DomainType = 'Authoritative' }
        $NoIdentity.Allowed | Should -BeFalse
        $NoIdentity.Reason | Should -Match 'requires Identity'
        $NoDomainType = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = 'contoso.com' }
        $NoDomainType.Allowed | Should -BeFalse
        $NoDomainType.Reason | Should -Match 'requires DomainType'
    }

    It 'rejects Set-AcceptedDomain with extra parameters or invalid DomainType' {
        $Extra = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = 'contoso.com'; DomainType = 'Authoritative'; DomainName = 'extra' }
        $Extra.Allowed | Should -BeFalse
        $Extra.Reason | Should -Match 'not allowed'
        $InvalidType = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = 'contoso.com'; DomainType = 'InvalidType' }
        $InvalidType.Allowed | Should -BeFalse
        $InvalidType.Reason | Should -Match 'Authoritative, InternalRelay, or ExternalRelay'
    }

    It 'rejects Set-AcceptedDomain Identity with invalid characters or format' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = ''; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = '   '; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = "contoso.com`n"; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = "contoso.com`r"; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = "contoso.com`0"; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = '*.contoso.com'; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = '%var%.contoso.com'; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = 'contoso com'; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = ('a' * 254); DomainType = 'Authoritative' }).Allowed | Should -BeFalse
    }

    It 'rejects Set-AcceptedDomain Identity with injection characters' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = 'contoso.com;whoami'; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = 'contoso.com|whoami'; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = 'contoso.com`whoami'; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = 'contoso.com$(whoami)'; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = "contoso.com`nwhoami"; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = "contoso.com`0"; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = "contoso.com$([char]0x2028)"; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = "contoso.com$([char]0x2029)"; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
    }

    It 'rejects Set-AcceptedDomain with common parameter names and abbreviations' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = 'contoso.com'; DomainType = 'Authoritative'; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = 'contoso.com'; DomainType = 'Authoritative'; WhatIf = $true }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = 'contoso.com'; DomainType = 'Authoritative'; ErrorAction = 'Stop' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = 'contoso.com'; DomainType = 'Authoritative'; Ident = 'contoso.com' }).Allowed | Should -BeFalse
    }

    It 'rejects Set-AcceptedDomain with array or hashtable parameters' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = @('contoso.com'); DomainType = 'Authoritative' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = 'contoso.com'; DomainType = @('Authoritative') }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ Identity = @{ Name = 'contoso.com' }; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
    }

    It 'accepts Set-DkimSigningConfig with valid Identity and Enabled' {
        $Valid = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com'; Enabled = $true }
        $Valid.Allowed | Should -BeTrue
        $Valid.Parameters.Enabled | Should -Be $true
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'example.com'; Enabled = $false }).Parameters.Enabled | Should -Be $false
    }

    It 'coerces Set-DkimSigningConfig Enabled to boolean' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com'; Enabled = 'true' }).Parameters.Enabled | Should -Be $true
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com'; Enabled = 'True' }).Parameters.Enabled | Should -Be $true
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com'; Enabled = '1' }).Parameters.Enabled | Should -Be $true
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com'; Enabled = 1 }).Parameters.Enabled | Should -Be $true
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com'; Enabled = 'false' }).Parameters.Enabled | Should -Be $false
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com'; Enabled = 'False' }).Parameters.Enabled | Should -Be $false
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com'; Enabled = '0' }).Parameters.Enabled | Should -Be $false
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com'; Enabled = 0 }).Parameters.Enabled | Should -Be $false
    }

    It 'rejects Set-DkimSigningConfig with missing required parameters' {
        $NoIdentity = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Enabled = $true }
        $NoIdentity.Allowed | Should -BeFalse
        $NoIdentity.Reason | Should -Match 'requires Identity'
        $NoEnabled = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com' }
        $NoEnabled.Allowed | Should -BeFalse
        $NoEnabled.Reason | Should -Match 'requires Enabled'
    }

    It 'rejects Set-DkimSigningConfig with extra parameters or invalid Enabled' {
        $Extra = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com'; Enabled = $true; KeySize = 2048 }
        $Extra.Allowed | Should -BeFalse
        $Extra.Reason | Should -Match 'not allowed'
        $ExtraForce = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com'; Enabled = $true; Force = $true }
        $ExtraForce.Allowed | Should -BeFalse
        $ExtraForce.Reason | Should -Match 'not allowed'
        $InvalidEnabled = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com'; Enabled = 'yes' }
        $InvalidEnabled.Allowed | Should -BeFalse
        $InvalidEnabled.Reason | Should -Match 'boolean'
    }

    It 'rejects Set-DkimSigningConfig Identity with invalid characters or format' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = ''; Enabled = $true }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = '   '; Enabled = $true }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = "contoso.com`n"; Enabled = $true }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = '*.contoso.com'; Enabled = $true }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = '%var%.contoso.com'; Enabled = $true }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso com'; Enabled = $true }).Allowed | Should -BeFalse
    }

    It 'rejects Set-DkimSigningConfig Identity with injection characters' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com;whoami'; Enabled = $true }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com|whoami'; Enabled = $true }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com`whoami'; Enabled = $true }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com$(whoami)'; Enabled = $true }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = "contoso.com$([char]0x2028)"; Enabled = $true }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = "contoso.com$([char]0x2029)"; Enabled = $true }).Allowed | Should -BeFalse
    }

    It 'rejects Set-DkimSigningConfig with common parameter names and abbreviations' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com'; Enabled = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com'; Enabled = $true; WhatIf = $true }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com'; Enabled = $true; ErrorAction = 'Stop' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com'; Enabled = $true; Ident = 'contoso.com' }).Allowed | Should -BeFalse
    }

    It 'rejects Set-DkimSigningConfig with array or hashtable parameters' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = @('contoso.com'); Enabled = $true }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = 'contoso.com'; Enabled = @($true) }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ Identity = @{ Name = 'contoso.com' }; Enabled = $true }).Allowed | Should -BeFalse
    }

    It 'accepts case-insensitive parameter names for new cmdlets' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ identity = 'contoso.com'; domaintype = 'Authoritative' }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-DkimSigningConfig' -Parameters @{ IDENTITY = 'contoso.com'; ENABLED = $true }).Allowed | Should -BeTrue
    }

    It 'accepts Disable-Mailbox with Archive true and Confirm false' {
        $Valid = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Archive = $true; Confirm = $false }
        $Valid.Allowed | Should -BeTrue
        $Valid.Parameters.Archive | Should -Be $true
        $Valid.Parameters.Confirm | Should -Be $false
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Archive = 'true'; Confirm = 'false' }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Archive = '1'; Confirm = '0' }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Archive = 1; Confirm = 0 }).Allowed | Should -BeTrue
    }

    It 'rejects Disable-Mailbox with missing required parameters' {
        $NoIdentity = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Archive = $true; Confirm = $false }
        $NoIdentity.Allowed | Should -BeFalse
        $NoIdentity.Reason | Should -Match 'requires Identity'
        $NoArchive = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Confirm = $false }
        $NoArchive.Allowed | Should -BeFalse
        $NoArchive.Reason | Should -Match 'requires Archive'
        $NoConfirm = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Archive = $true }
        $NoConfirm.Allowed | Should -BeFalse
        $NoConfirm.Reason | Should -Match 'requires Confirm'
    }

    It 'rejects Disable-Mailbox with Archive false or Confirm true' {
        $ArchiveFalse = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Archive = $false; Confirm = $false }
        $ArchiveFalse.Allowed | Should -BeFalse
        $ArchiveFalse.Reason | Should -Match 'Archive must be true'
        $ArchiveFalseStr = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Archive = 'false'; Confirm = $false }
        $ArchiveFalseStr.Allowed | Should -BeFalse
        $ArchiveFalseStr.Reason | Should -Match 'Archive must be true'
        $ConfirmTrue = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Archive = $true; Confirm = $true }
        $ConfirmTrue.Allowed | Should -BeFalse
        $ConfirmTrue.Reason | Should -Match 'Confirm must be false'
    }

    It 'rejects Disable-Mailbox with extra parameters' {
        $ExtraPermanently = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Archive = $true; Confirm = $false; PermanentlyDisable = $true }
        $ExtraPermanently.Allowed | Should -BeFalse
        $ExtraPermanently.Reason | Should -Match 'not allowed'
        $ExtraIgnoreLegal = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Archive = $true; Confirm = $false; IgnoreLegalHold = $true }
        $ExtraIgnoreLegal.Allowed | Should -BeFalse
        $ExtraIgnoreLegal.Reason | Should -Match 'not allowed'
        $ExtraRemoveLast = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Archive = $true; Confirm = $false; RemoveLastArbitrationMailbox = $true }
        $ExtraRemoveLast.Allowed | Should -BeFalse
        $ExtraRemoveLast.Reason | Should -Match 'not allowed'
        $ExtraPublicFolder = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Archive = $true; Confirm = $false; PublicFolder = $true }
        $ExtraPublicFolder.Allowed | Should -BeFalse
        $ExtraPublicFolder.Reason | Should -Match 'not allowed'
        $ExtraRemoteArchive = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Archive = $true; Confirm = $false; RemoteArchive = $true }
        $ExtraRemoteArchive.Allowed | Should -BeFalse
        $ExtraRemoteArchive.Reason | Should -Match 'not allowed'
        $ExtraArbitration = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Archive = $true; Confirm = $false; Arbitration = $true }
        $ExtraArbitration.Allowed | Should -BeFalse
        $ExtraArbitration.Reason | Should -Match 'not allowed'
    }

    It 'rejects Disable-Mailbox with invalid Archive or Confirm values' {
        $InvalidArchive = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Archive = 'yes'; Confirm = $false }
        $InvalidArchive.Allowed | Should -BeFalse
        $InvalidArchive.Reason | Should -Match 'Archive must be a boolean'
        $InvalidConfirm = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Archive = $true; Confirm = 'no' }
        $InvalidConfirm.Allowed | Should -BeFalse
        $InvalidConfirm.Reason | Should -Match 'Confirm must be a boolean'
    }

    It 'rejects Disable-Mailbox with array or hashtable parameters' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = @('user@contoso.com'); Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Archive = @($true); Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Archive = $true; Confirm = @($false) }).Allowed | Should -BeFalse
    }

    It 'accepts case-insensitive parameter names for Disable-Mailbox' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ identity = 'user@contoso.com'; archive = $true; confirm = $false }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ IDENTITY = 'user@contoso.com'; ARCHIVE = $true; CONFIRM = $false }).Allowed | Should -BeTrue
    }

    It 'rejects Disable-Mailbox Identity with invalid format' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = ''; Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = '   '; Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = $null; Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = @('user@contoso.com'); Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = @{ Name = 'user' }; Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = ('a' * 321); Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = ('a' * 10000); Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
    }

    It 'rejects Disable-Mailbox Identity with control characters or wildcards' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = "user@contoso.com`n"; Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = "user@contoso.com`r"; Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = "user@contoso.com`0"; Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = '*@contoso.com'; Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'Discovery*'; Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = '%UserName%'; Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = '  user@contoso.com  '; Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
    }

    It 'rejects Disable-Mailbox Identity that is not a UPN, SMTP or GUID' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'notanemail'; Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'bad@'; Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = '@bad.com'; Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'not-a-guid-12345'; Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = '..@example.com'; Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@localhost'; Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = "user`u{212A}@example.com"; Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
    }

    It 'accepts valid UPN, SMTP and GUID formats for Disable-Mailbox Identity' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; Archive = $true; Confirm = $false }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'SMTP:user@contoso.com'; Archive = $true; Confirm = $false }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'smtp:user@contoso.com'; Archive = $true; Confirm = $false }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ Identity = 'a1b2c3d4-e5f6-7890-abcd-ef1234567890'; Archive = $true; Confirm = $false }).Allowed | Should -BeTrue
    }

    It 'rejects parameter names with Unicode tricks' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ "Arch`u{200B}ive" = $true; Identity = 'user@contoso.com'; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ "Con`u{200D}firm" = $false; Identity = 'user@contoso.com'; Archive = $true }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-Mailbox' -Parameters @{ "Identity`0" = 'user@contoso.com'; Archive = $true; Confirm = $false }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ 'Ｉdentity' = 'contoso.com'; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ 'Identity-Extra' = 'contoso.com'; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' -Parameters @{ '1Identity' = 'contoso.com'; DomainType = 'Authoritative' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-Mailbox' -Parameters @{ Identity123 = 'not-allowed'; Identity = 'user@contoso.com' }).Allowed | Should -BeFalse
    }

    It 'accepts alphanumeric parameter names like CustomAttribute1' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; CustomAttribute1 = 'value' }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-Mailbox' -Parameters @{ Identity = 'user@contoso.com'; CustomAttribute15 = 'value' }).Allowed | Should -BeTrue
    }

    It 'accepts Set-TransportRule Mode/Priority and rejects extras' {
        $Ok = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-TransportRule' -Parameters @{ Identity = 'Rule1'; Mode = 'audit' }
        $Ok.Allowed | Should -BeTrue
        $Ok.Parameters.Mode | Should -Be 'Audit'
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-TransportRule' -Parameters @{ Identity = 'Rule1'; Priority = 2 }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-TransportRule' -Parameters @{ Identity = 'Rule1' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-TransportRule' -Parameters @{ Identity = 'Rule1'; Mode = 'Enforce'; Enabled = $true }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-TransportRule' -Parameters @{ Identity = 'Rule*'; Mode = 'Enforce' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-TransportRule' -Parameters @{ Identity = 'Rule1'; Priority = -1 }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Enable-TransportRule' -Parameters @{ Identity = 'Rule1' }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Disable-TransportRule' -Parameters @{ Identity = 'Rule1' }).Allowed | Should -BeTrue
    }

    It 'accepts Set-MalwareFilterPolicy with allowed parameters' {
        $Valid = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{
            Identity                                   = 'Default'
            EnableInternalSenderAdminNotifications     = $true
            InternalSenderAdminAddress                 = 'admin@contoso.com'
            EnableExternalSenderAdminNotifications     = $true
            ExternalSenderAdminAddress                 = 'security@contoso.com'
        }
        $Valid.Allowed | Should -BeTrue
        $Valid.Parameters.Identity | Should -Be 'Default'
        $Valid.Parameters.EnableInternalSenderAdminNotifications | Should -Be $true
        $Valid.Parameters.InternalSenderAdminAddress | Should -Be 'admin@contoso.com'
        $Valid.Parameters.EnableExternalSenderAdminNotifications | Should -Be $true
        $Valid.Parameters.ExternalSenderAdminAddress | Should -Be 'security@contoso.com'
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableInternalSenderAdminNotifications = $false }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; InternalSenderAdminAddress = 'admin@example.com' }).Allowed | Should -BeTrue
    }

    It 'rejects Set-MalwareFilterPolicy with forbidden parameters' {
        $FileTypes = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; FileTypes = @('exe', 'bat'); EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }
        $FileTypes.Allowed | Should -BeFalse
        $FileTypes.Reason | Should -Match 'not allowed'
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableFileFilter = $true }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; FileTypeAction = 'Reject' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; QuarantineTag = 'AdminOnlyAccessPolicy' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; ZapEnabled = $true }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; CustomNotifications = $true }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableInternalSenderNotifications = $true }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; RecommendedPolicyType = 'Standard' }).Allowed | Should -BeFalse
    }

    It 'rejects Set-MalwareFilterPolicy with missing required parameters' {
        $NoIdentity = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }
        $NoIdentity.Allowed | Should -BeFalse
        $NoIdentity.Reason | Should -Match 'requires Identity'
        $OnlyIdentity = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default' }
        $OnlyIdentity.Allowed | Should -BeFalse
        $OnlyIdentity.Reason | Should -Match 'at least one parameter besides Identity'
    }

    It 'rejects Set-MalwareFilterPolicy when Enable*Notifications is true without matching address' {
        $NoInternal = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableInternalSenderAdminNotifications = $true }
        $NoInternal.Allowed | Should -BeFalse
        $NoInternal.Reason | Should -Match 'InternalSenderAdminAddress is required'
        $NoExternal = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableExternalSenderAdminNotifications = $true }
        $NoExternal.Allowed | Should -BeFalse
        $NoExternal.Reason | Should -Match 'ExternalSenderAdminAddress is required'
    }

    It 'rejects Set-MalwareFilterPolicy with invalid boolean values' {
        $InvalidInternal = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableInternalSenderAdminNotifications = 'yes' }
        $InvalidInternal.Allowed | Should -BeFalse
        $InvalidInternal.Reason | Should -Match 'boolean'
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableExternalSenderAdminNotifications = 'invalid' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableInternalSenderAdminNotifications = @($true) }).Allowed | Should -BeFalse
    }

    It 'coerces Set-MalwareFilterPolicy Enable*Notifications to boolean' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableInternalSenderAdminNotifications = 'true'; InternalSenderAdminAddress = 'admin@contoso.com' }).Parameters.EnableInternalSenderAdminNotifications | Should -Be $true
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableInternalSenderAdminNotifications = '1'; InternalSenderAdminAddress = 'admin@contoso.com' }).Parameters.EnableInternalSenderAdminNotifications | Should -Be $true
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableInternalSenderAdminNotifications = 'false' }).Parameters.EnableInternalSenderAdminNotifications | Should -Be $false
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableInternalSenderAdminNotifications = '0' }).Parameters.EnableInternalSenderAdminNotifications | Should -Be $false
    }

    It 'rejects Set-MalwareFilterPolicy with invalid SMTP addresses' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; InternalSenderAdminAddress = 'notanemail' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; InternalSenderAdminAddress = 'bad@' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; InternalSenderAdminAddress = '@bad.com' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; ExternalSenderAdminAddress = '..@example.com' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; ExternalSenderAdminAddress = 'user@localhost' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; InternalSenderAdminAddress = @('admin@contoso.com') }).Allowed | Should -BeFalse
    }

    It 'rejects Set-MalwareFilterPolicy addresses with wildcards and tokens' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; InternalSenderAdminAddress = '*@contoso.com' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; InternalSenderAdminAddress = 'admin*@contoso.com' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; InternalSenderAdminAddress = '%admin%@contoso.com' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; ExternalSenderAdminAddress = '%token%' }).Allowed | Should -BeFalse
    }

    It 'rejects Set-MalwareFilterPolicy addresses with control characters' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; InternalSenderAdminAddress = "admin@contoso.com`n" }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; InternalSenderAdminAddress = "admin@contoso.com`r" }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; InternalSenderAdminAddress = "admin@contoso.com`0" }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; ExternalSenderAdminAddress = '  admin@contoso.com  ' }).Allowed | Should -BeFalse
    }

    It 'rejects Set-MalwareFilterPolicy Identity with wildcards and tokens' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default*'; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = '*'; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = '%policy%'; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeFalse
    }

    It 'rejects Set-MalwareFilterPolicy Identity with control characters' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = "Default`n"; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = "Default`0"; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = '  Default  '; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = ''; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = ('a' * 257); EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeFalse
    }

    It 'rejects Set-MalwareFilterPolicy parameter names with Unicode tricks' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; "EnableInternalSenderAdminNotifi`u{200B}cations" = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; 'Ｉdentity' = 'Default'; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; '1EnableInternalSenderAdminNotifications' = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeFalse
    }

    It 'accepts case-insensitive parameter names for Set-MalwareFilterPolicy' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ identity = 'Default'; enableinternalsenderadminnotifications = $true; internalsenderadminaddress = 'admin@contoso.com' }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ IDENTITY = 'Default'; ENABLEEXTERNALSENDERADMINNOTIFICATIONS = $false }).Allowed | Should -BeTrue
    }

    It 'coerces Set-MalwareFilterPolicy EnableExternalSenderAdminNotifications false values' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableExternalSenderAdminNotifications = 'false' }).Parameters.EnableExternalSenderAdminNotifications | Should -Be $false
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableExternalSenderAdminNotifications = '0' }).Parameters.EnableExternalSenderAdminNotifications | Should -Be $false
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableExternalSenderAdminNotifications = $false }).Parameters.EnableExternalSenderAdminNotifications | Should -Be $false
    }

    It 'rebuilds Set-MalwareFilterPolicy parameters with canonical keys' {
        $Result = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ identity = 'Default'; enableinternalsenderadminnotifications = $true; internalsenderadminaddress = 'admin@contoso.com' }
        $Result.Allowed | Should -BeTrue
        $Result.Parameters.Keys -contains 'Identity' | Should -BeTrue
        $Result.Parameters.Keys -contains 'EnableInternalSenderAdminNotifications' | Should -BeTrue
        $Result.Parameters.Keys -contains 'InternalSenderAdminAddress' | Should -BeTrue
        $Result.Parameters.Keys -cnotcontains 'identity' | Should -BeTrue
        $Result.Parameters.Keys -cnotcontains 'enableinternalsenderadminnotifications' | Should -BeTrue
    }

    It 'rejects Set-MalwareFilterPolicy with Kelvin, NUL, and Turkish-i parameter names' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; "Identit`u{212A}" = 'extra' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; "Identity`0" = 'extra' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; "İdentity" = 'extra' }).Allowed | Should -BeFalse
    }

    It 'rejects Set-MalwareFilterPolicy with array and hashtable for Identity and External flag' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = @('Default'); EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = @{ Name = 'Default' }; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeFalse
        $ExternalArray = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableExternalSenderAdminNotifications = @($true) }
        $ExternalArray.Allowed | Should -BeFalse
        $ExternalArray.Reason | Should -Match 'must be a scalar boolean'
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableExternalSenderAdminNotifications = @{ Value = $true } }).Allowed | Should -BeFalse
    }

    It 'rejects Set-MalwareFilterPolicy with invalid boolean values 2, -1, and empty string' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableInternalSenderAdminNotifications = 2 }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableInternalSenderAdminNotifications = -1 }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableExternalSenderAdminNotifications = '' }).Allowed | Should -BeFalse
    }

    It 'rejects Set-MalwareFilterPolicy Identity with look-alike characters and returns 400' {
        $Cyrillic = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Dеfault'; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }
        $Cyrillic.Allowed | Should -BeFalse
        $Cyrillic.Reason | Should -Match 'ASCII letters'
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Ｄefault'; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeFalse
        $Kelvin = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = "Polic`u{212A}"; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }
        $Kelvin.Allowed | Should -BeFalse
        $Kelvin.Reason | Should -Match 'ASCII letters'
    }

    It 'rejects Set-MalwareFilterPolicy Identity with commas, semicolons, U+0085, U+2028' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default,Extra'; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default;Extra'; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = "Default$([char]0x0085)Extra"; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = "Default$([char]0x2028)Extra"; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeFalse
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = "Default$([char]0x2029)Extra"; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeFalse
    }

    It 'accepts Set-MalwareFilterPolicy Identity with allowed characters' {
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default'; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Default (Primary)'; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Policy-2024.01'; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'Policy_Test'; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeTrue
        (Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-MalwareFilterPolicy' -Parameters @{ Identity = 'a1b2c3d4-e5f6-7890-abcd-ef1234567890'; EnableInternalSenderAdminNotifications = $true; InternalSenderAdminAddress = 'admin@contoso.com' }).Allowed | Should -BeTrue
    }
}

Describe 'ExecExoAllowlistedCmdlet endpoint dryRun behavior' {
    BeforeAll {
        class HttpResponseContext { [int]$StatusCode; [object]$Body; [object]$Headers }
        $Accelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
        if (-not $Accelerators::Get.ContainsKey('HttpStatusCode')) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }
        $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
        . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/Test-CIPPGuardedWriteRequest.ps1')
        . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/Get-CIPPExoAllowlistedCmdletPlan.ps1')
        function Add-CIPPGuardedWriteAudit {
            param($Endpoint, $Tenant, $Ticket, $Caller, $Request, $Before, $After, [bool]$DryRun, [string]$Result)
            $script:AuditCalls.Add([pscustomobject]@{ Endpoint = $Endpoint; Tenant = $Tenant; Ticket = $Ticket; Caller = $Caller; Request = $Request; Before = $Before; After = $After; DryRun = $DryRun; Result = $Result })
            'audit-1'
        }
        function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev) }
        function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = 'exchange failed' } }
        function Get-CippRequestAllowedPermissions { return @($script:AllowedPermissions) }
        $script:ForceNoArchive = $false
        $script:ForceMailboxReadError = $false
        $script:ForceMalwareFilterGetError = $false
        $script:AllowedPermissions = @('Exchange.Security.ReadWrite', 'Exchange.TransportRule.ReadWrite')
        $script:TransportRules = @(
            [pscustomobject]@{ Name = 'RuleA'; Guid = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'; Identity = 'RuleA'; Priority = 0; State = 'Enabled'; Mode = 'Audit'; RuleErrorAction = 'Ignore' }
            [pscustomobject]@{ Name = 'RuleB'; Guid = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'; Identity = 'RuleB'; Priority = 1; State = 'Enabled'; Mode = 'Enforce'; RuleErrorAction = 'Ignore' }
        )
        function New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams, [switch]$useSystemMailbox)
            $script:ExoCalls.Add([pscustomobject]@{ Cmdlet = $cmdlet; Params = $cmdParams })
            if ($cmdlet -eq 'Get-AcceptedDomain') { return [pscustomobject]@{ Identity = 'contoso.com'; DomainType = 'Authoritative' } }
            if ($cmdlet -eq 'Get-DkimSigningConfig') { return [pscustomobject]@{ Identity = 'contoso.com'; Enabled = $false } }
            if ($cmdlet -eq 'Set-AcceptedDomain') { return [pscustomobject]@{ Identity = 'contoso.com'; DomainType = 'InternalRelay' } }
            if ($cmdlet -eq 'Set-DkimSigningConfig') { return [pscustomobject]@{ Identity = 'contoso.com'; Enabled = $true } }
            if ($cmdlet -eq 'Get-Mailbox') {
                if ($script:ForceMailboxReadError) { throw 'Mailbox not found' }
                if ($script:ForceNoArchive) { return [pscustomobject]@{ Identity = 'user@contoso.com'; ArchiveStatus = 'None'; ArchiveGuid = '00000000-0000-0000-0000-000000000000' } }
                return [pscustomobject]@{ Identity = 'user@contoso.com'; ArchiveStatus = 'Active'; ArchiveGuid = 'a1b2c3d4-e5f6-7890-abcd-ef1234567890' }
            }
            if ($cmdlet -eq 'Disable-Mailbox') { return [pscustomobject]@{ Identity = 'user@contoso.com'; ArchiveStatus = 'None' } }
            if ($cmdlet -eq 'Test-ApplicationAccessPolicy') { return [pscustomobject]@{ AccessGranted = $true } }
            if ($cmdlet -eq 'Get-TransportRule') {
                if ($cmdParams -and $cmdParams.Identity) {
                    $Hit = $script:TransportRules | Where-Object { $_.Name -eq $cmdParams.Identity -or $_.Guid -eq $cmdParams.Identity } | Select-Object -First 1
                    if (-not $Hit) { throw 'rule not found' }
                    return $Hit
                }
                return @($script:TransportRules)
            }
            if ($cmdlet -eq 'Set-TransportRule') {
                $Hit = $script:TransportRules | Where-Object { $_.Name -eq $cmdParams.Identity -or $_.Guid -eq $cmdParams.Identity } | Select-Object -First 1
                if ($cmdParams.ContainsKey('Mode')) { $Hit.Mode = $cmdParams.Mode }
                if ($cmdParams.ContainsKey('Priority')) {
                    $Hit.Priority = [int]$cmdParams.Priority
                    # simple reorder mock: swap priorities with the other rule when colliding
                    foreach ($Other in $script:TransportRules) {
                        if ($Other.Guid -ne $Hit.Guid -and [int]$Other.Priority -eq [int]$Hit.Priority) {
                            $Other.Priority = [int]$Other.Priority + 1
                        }
                    }
                }
                return $Hit
            }
            if ($cmdlet -eq 'Get-MalwareFilterPolicy') {
                if ($script:ForceMalwareFilterGetError) { throw 'Policy not found or permission denied' }
                # Return updated state if Set was called before this Get
                $LastSet = $script:ExoCalls | Where-Object { $_.Cmdlet -eq 'Set-MalwareFilterPolicy' } | Select-Object -Last 1
                if ($LastSet) {
                    return [pscustomobject]@{
                        Identity                                   = $LastSet.Params.Identity
                        EnableInternalSenderAdminNotifications     = if ($LastSet.Params.ContainsKey('EnableInternalSenderAdminNotifications')) { $LastSet.Params.EnableInternalSenderAdminNotifications } else { $false }
                        InternalSenderAdminAddress                 = if ($LastSet.Params.ContainsKey('InternalSenderAdminAddress')) { $LastSet.Params.InternalSenderAdminAddress } else { $null }
                        EnableExternalSenderAdminNotifications     = if ($LastSet.Params.ContainsKey('EnableExternalSenderAdminNotifications')) { $LastSet.Params.EnableExternalSenderAdminNotifications } else { $false }
                        ExternalSenderAdminAddress                 = if ($LastSet.Params.ContainsKey('ExternalSenderAdminAddress')) { $LastSet.Params.ExternalSenderAdminAddress } else { $null }
                    }
                }
                return [pscustomobject]@{
                    Identity                                   = 'Default'
                    EnableInternalSenderAdminNotifications     = $false
                    InternalSenderAdminAddress                 = $null
                    EnableExternalSenderAdminNotifications     = $false
                    ExternalSenderAdminAddress                 = $null
                }
            }
            if ($cmdlet -eq 'Set-MalwareFilterPolicy') {
                # Real cmdlet returns nothing
                return $null
            }
        }
        . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Email-Exchange/Administration/Invoke-ExecExoAllowlistedCmdlet.ps1')
    }

    BeforeEach {
        $script:CIPPGuardedWriteHits = [System.Collections.Generic.List[object]]::new()
        $script:ExoCalls = [System.Collections.Generic.List[object]]::new()
        $script:AuditCalls = [System.Collections.Generic.List[object]]::new()
        $script:AllowedPermissions = @('Exchange.Security.ReadWrite', 'Exchange.TransportRule.ReadWrite')
        $script:TransportRules = @(
            [pscustomobject]@{ Name = 'RuleA'; Guid = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'; Identity = 'RuleA'; Priority = 0; State = 'Enabled'; Mode = 'Audit'; RuleErrorAction = 'Ignore' }
            [pscustomobject]@{ Name = 'RuleB'; Guid = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'; Identity = 'RuleB'; Priority = 1; State = 'Enabled'; Mode = 'Enforce'; RuleErrorAction = 'Ignore' }
        )
    }

    It 'calls only Get-AcceptedDomain on dryRun and never Set-AcceptedDomain' {
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{ 'x-ms-client-principal-name' = 'admin@msp.com' }
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3280061'
                dryRun       = $true
                Cmdlet       = 'Set-AcceptedDomain'
                Parameters   = @{ Identity = 'contoso.com'; DomainType = 'InternalRelay' }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'DryRun'
        $Response.Body.Before | Should -Not -BeNullOrEmpty
        $Response.Body.After | Should -BeNullOrEmpty
        @($script:ExoCalls | ForEach-Object { $_.Cmdlet }) | Should -Be @('Get-AcceptedDomain')
    }

    It 'calls only Get-DkimSigningConfig on dryRun and never Set-DkimSigningConfig' {
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{ 'x-ms-client-principal-name' = 'admin@msp.com' }
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3280061'
                dryRun       = $true
                Cmdlet       = 'Set-DkimSigningConfig'
                Parameters   = @{ Identity = 'contoso.com'; Enabled = $true }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'DryRun'
        $Response.Body.Before | Should -Not -BeNullOrEmpty
        $Response.Body.After | Should -BeNullOrEmpty
        @($script:ExoCalls | ForEach-Object { $_.Cmdlet }) | Should -Be @('Get-DkimSigningConfig')
    }

    It 'calls only Get-Mailbox on dryRun and never Disable-Mailbox' {
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{ 'x-ms-client-principal-name' = 'admin@msp.com' }
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3280061'
                dryRun       = $true
                Cmdlet       = 'Disable-Mailbox'
                Parameters   = @{ Identity = 'user@contoso.com'; Archive = $true; Confirm = $false }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'DryRun'
        $Response.Body.Before | Should -Not -BeNullOrEmpty
        $Response.Body.After | Should -BeNullOrEmpty
        @($script:ExoCalls | ForEach-Object { $_.Cmdlet }) | Should -Be @('Get-Mailbox')
    }

    It 'calls Get-AcceptedDomain then Set-AcceptedDomain when dryRun is false' {
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{ 'x-ms-client-principal-name' = 'admin@msp.com' }
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3280061'
                dryRun       = $false
                Cmdlet       = 'Set-AcceptedDomain'
                Parameters   = @{ Identity = 'contoso.com'; DomainType = 'InternalRelay' }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'Success'
        @($script:ExoCalls | ForEach-Object { $_.Cmdlet }) | Should -Be @('Get-AcceptedDomain', 'Set-AcceptedDomain')
    }

    It 'accepts case-insensitive Cmdlet and parameter names' {
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{}
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3280061'
                dryRun       = $true
                cmdlet       = 'set-accepteddomain'
                parameters   = @{ identity = 'contoso.com'; domaintype = 'Authoritative' }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'DryRun'
    }

    It 'calls Get-Mailbox then Disable-Mailbox then Get-Mailbox again when dryRun is false' {
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{ 'x-ms-client-principal-name' = 'admin@msp.com' }
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3280061'
                dryRun       = $false
                Cmdlet       = 'Disable-Mailbox'
                Parameters   = @{ Identity = 'user@contoso.com'; Archive = $true; Confirm = $false }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'Success'
        @($script:ExoCalls | ForEach-Object { $_.Cmdlet }) | Should -Be @('Get-Mailbox', 'Disable-Mailbox', 'Get-Mailbox')
        $script:ExoCalls[1].Params.Archive | Should -Be $true
        $script:ExoCalls[1].Params.Confirm | Should -Be $false
        $script:ExoCalls[1].Params.Identity | Should -Be 'user@contoso.com'
    }

    It 'returns After from Set-AcceptedDomain result when dryRun is false' {
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{ 'x-ms-client-principal-name' = 'admin@msp.com' }
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3280061'
                dryRun       = $false
                Cmdlet       = 'Set-AcceptedDomain'
                Parameters   = @{ Identity = 'contoso.com'; DomainType = 'InternalRelay' }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.After | Should -Not -BeNullOrEmpty
        $Response.Body.After.DomainType | Should -Be 'InternalRelay'
    }

    It 'returns After from Test-ApplicationAccessPolicy result when dryRun is false' {
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{ 'x-ms-client-principal-name' = 'admin@msp.com' }
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3280061'
                dryRun       = $false
                Cmdlet       = 'Test-ApplicationAccessPolicy'
                Parameters   = @{ Identity = 'user@contoso.com'; AppId = 'a1b2c3d4-e5f6-7890-abcd-ef1234567890' }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.After | Should -Not -BeNullOrEmpty
    }

    It 'calls only Get-MalwareFilterPolicy on dryRun and never Set-MalwareFilterPolicy' {
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{ 'x-ms-client-principal-name' = 'admin@msp.com' }
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3282878'
                dryRun       = $true
                Cmdlet       = 'Set-MalwareFilterPolicy'
                Parameters   = @{
                    Identity                               = 'Default'
                    EnableInternalSenderAdminNotifications = $true
                    InternalSenderAdminAddress             = 'admin@contoso.com'
                }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'DryRun'
        $Response.Body.Before | Should -Not -BeNullOrEmpty
        $Response.Body.After | Should -BeNullOrEmpty
        @($script:ExoCalls | ForEach-Object { $_.Cmdlet }) | Should -Be @('Get-MalwareFilterPolicy')
    }

    It 'calls Get-MalwareFilterPolicy then Set-MalwareFilterPolicy then Get-MalwareFilterPolicy when dryRun is false' {
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{ 'x-ms-client-principal-name' = 'admin@msp.com' }
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3282878'
                dryRun       = $false
                Cmdlet       = 'Set-MalwareFilterPolicy'
                Parameters   = @{
                    Identity                                   = 'Default'
                    EnableInternalSenderAdminNotifications     = $true
                    InternalSenderAdminAddress                 = 'admin@contoso.com'
                    EnableExternalSenderAdminNotifications     = $true
                    ExternalSenderAdminAddress                 = 'security@contoso.com'
                }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'Success'
        @($script:ExoCalls | ForEach-Object { $_.Cmdlet }) | Should -Be @('Get-MalwareFilterPolicy', 'Set-MalwareFilterPolicy', 'Get-MalwareFilterPolicy')
        $script:ExoCalls[1].Params.Identity | Should -Be 'Default'
        $script:ExoCalls[1].Params.EnableInternalSenderAdminNotifications | Should -Be $true
        $script:ExoCalls[1].Params.InternalSenderAdminAddress | Should -Be 'admin@contoso.com'
        $script:ExoCalls[1].Params.EnableExternalSenderAdminNotifications | Should -Be $true
        $script:ExoCalls[1].Params.ExternalSenderAdminAddress | Should -Be 'security@contoso.com'
        $script:ExoCalls[2].Params.Identity | Should -Be 'Default'
        $Response.Body.After | Should -Not -BeNullOrEmpty
        $Response.Body.After.EnableInternalSenderAdminNotifications | Should -Be $true
        $Response.Body.After.InternalSenderAdminAddress | Should -Be 'admin@contoso.com'
        $script:AuditCalls.Count | Should -Be 1
        $script:AuditCalls[0].After | Should -Not -BeNullOrEmpty
        $script:AuditCalls[0].After.EnableInternalSenderAdminNotifications | Should -Be $true
    }

    It 'rejects Set-MalwareFilterPolicy with forbidden FileTypes parameter' {
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{ 'x-ms-client-principal-name' = 'admin@msp.com' }
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3282878'
                dryRun       = $true
                Cmdlet       = 'Set-MalwareFilterPolicy'
                Parameters   = @{
                    Identity                               = 'Default'
                    FileTypes                              = @('exe', 'bat')
                    EnableInternalSenderAdminNotifications = $true
                    InternalSenderAdminAddress             = 'admin@contoso.com'
                }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 403
        $Response.Body.Status | Should -Be 'Failed'
        $Response.Body.Results | Should -Match 'not allowed'
        @($script:ExoCalls | ForEach-Object { $_.Cmdlet }) | Should -Be @()
    }

    It 'returns Success with AfterReadError when Get-MalwareFilterPolicy fails after Set' {
        $script:ForceMalwareFilterGetError = $true
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{ 'x-ms-client-principal-name' = 'admin@msp.com' }
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3282878'
                dryRun       = $false
                Cmdlet       = 'Set-MalwareFilterPolicy'
                Parameters   = @{
                    Identity                               = 'Default'
                    EnableInternalSenderAdminNotifications = $true
                    InternalSenderAdminAddress             = 'admin@contoso.com'
                }
            }
        } -TriggerMetadata $null
        $script:ForceMalwareFilterGetError = $false
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'Success'
        $Response.Body.After | Should -BeNullOrEmpty
        $Response.Body.AfterReadError | Should -Not -BeNullOrEmpty
        $Response.Body.AfterReadError | Should -Match 'Could not read state'
        $script:AuditCalls[0].After | Should -BeNullOrEmpty
        $script:AuditCalls[0].Result | Should -Match 'After read failed'
    }

    It 'rejects Set-MalwareFilterPolicy with invalid Identity at endpoint level and returns 400' {
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{ 'x-ms-client-principal-name' = 'admin@msp.com' }
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3282878'
                dryRun       = $true
                Cmdlet       = 'Set-MalwareFilterPolicy'
                Parameters   = @{
                    Identity                               = 'Default,Invalid'
                    EnableInternalSenderAdminNotifications = $true
                    InternalSenderAdminAddress             = 'admin@contoso.com'
                }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Status | Should -Be 'Failed'
        @($script:ExoCalls | ForEach-Object { $_.Cmdlet }) | Should -Be @()
    }

    It 'refuses Disable-Mailbox on dryRun when mailbox has no archive' {
        $script:ForceNoArchive = $true
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{ 'x-ms-client-principal-name' = 'admin@msp.com' }
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3280061'
                dryRun       = $true
                Cmdlet       = 'Disable-Mailbox'
                Parameters   = @{ Identity = 'user@contoso.com'; Archive = $true; Confirm = $false }
            }
        } -TriggerMetadata $null
        $script:ForceNoArchive = $false
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match 'no active archive'
    }

    It 'refuses Disable-Mailbox on real run when mailbox has no archive' {
        $script:ForceNoArchive = $true
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{ 'x-ms-client-principal-name' = 'admin@msp.com' }
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3280061'
                dryRun       = $false
                Cmdlet       = 'Disable-Mailbox'
                Parameters   = @{ Identity = 'user@contoso.com'; Archive = $true; Confirm = $false }
            }
        } -TriggerMetadata $null
        $script:ForceNoArchive = $false
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match 'no active archive'
    }

    It 'reports read error when Get-Mailbox fails' {
        $script:ForceMailboxReadError = $true
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{ 'x-ms-client-principal-name' = 'admin@msp.com' }
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3280061'
                dryRun       = $true
                Cmdlet       = 'Disable-Mailbox'
                Parameters   = @{ Identity = 'user@contoso.com'; Archive = $true; Confirm = $false }
            }
        } -TriggerMetadata $null
        $script:ForceMailboxReadError = $false
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match 'Failed to read mailbox'
    }

    It 'refuses Disable-Mailbox when ArchiveGuid is braced zero GUID' {
        Mock New-ExoRequest {
            if ($cmdlet -eq 'Get-Mailbox') {
                [pscustomobject]@{ Identity = 'user@contoso.com'; ArchiveGuid = '{00000000-0000-0000-0000-000000000000}'; ArchiveStatus = 'None'; ArchiveDatabase = $null }
            } else { [pscustomobject]@{ Identity = 'user@contoso.com' } }
        }
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{ 'x-ms-client-principal-name' = 'admin@msp.com' }
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3280061'
                dryRun       = $true
                Cmdlet       = 'Disable-Mailbox'
                Parameters   = @{ Identity = 'user@contoso.com'; Archive = $true; Confirm = $false }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match 'no active archive'
    }

    It 'refuses Disable-Mailbox when ArchiveGuid is string false' {
        Mock New-ExoRequest {
            if ($cmdlet -eq 'Get-Mailbox') {
                [pscustomobject]@{ Identity = 'user@contoso.com'; ArchiveGuid = 'false'; ArchiveStatus = 'None'; ArchiveDatabase = $null }
            } else { [pscustomobject]@{ Identity = 'user@contoso.com' } }
        }
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{ 'x-ms-client-principal-name' = 'admin@msp.com' }
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3280061'
                dryRun       = $true
                Cmdlet       = 'Disable-Mailbox'
                Parameters   = @{ Identity = 'user@contoso.com'; Archive = $true; Confirm = $false }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match 'no active archive'
    }

    It 'refuses Disable-Mailbox when valid GUID but ArchiveDatabase null and ArchiveStatus None' {
        Mock New-ExoRequest {
            if ($cmdlet -eq 'Get-Mailbox') {
                [pscustomobject]@{ Identity = 'user@contoso.com'; ArchiveGuid = 'a1b2c3d4-e5f6-7890-abcd-ef1234567890'; ArchiveStatus = 'None'; ArchiveDatabase = $null }
            } else { [pscustomobject]@{ Identity = 'user@contoso.com' } }
        }
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{ 'x-ms-client-principal-name' = 'admin@msp.com' }
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3280061'
                dryRun       = $false
                Cmdlet       = 'Disable-Mailbox'
                Parameters   = @{ Identity = 'user@contoso.com'; Archive = $true; Confirm = $false }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match 'no active archive'
    }

    It 'defaults dryRun true for Set-TransportRule and issues zero writes' {
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{}
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3281675'
                reason       = 'preview transport'
                Cmdlet       = 'Set-TransportRule'
                Parameters   = @{ Identity = 'RuleA'; Mode = 'Enforce' }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'DryRun'
        $Response.Body.Rollback.Cmdlet | Should -Be 'Set-TransportRule'
        @($script:ExoCalls | Where-Object { $_.Cmdlet -eq 'Set-TransportRule' }).Count | Should -Be 0
        @($script:ExoCalls | ForEach-Object { $_.Cmdlet }) | Should -Contain 'Get-TransportRule'
    }

    It 'refuses transport cmdlets without Exchange.TransportRule.ReadWrite' {
        $script:AllowedPermissions = @('Exchange.Security.ReadWrite')
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{}
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3281675'
                dryRun       = $true
                reason       = 'role check'
                Cmdlet       = 'Set-TransportRule'
                Parameters   = @{ Identity = 'RuleA'; Mode = 'Enforce' }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 403
        @($script:ExoCalls).Count | Should -Be 0
    }

    It 'sets Mode and returns rollback; no-op is not executed' {
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{}
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3281675'
                dryRun       = $false
                reason       = 'enforce'
                Cmdlet       = 'Set-TransportRule'
                Parameters   = @{ Identity = 'RuleA'; Mode = 'Enforce' }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.After.Mode | Should -Be 'Enforce'
        $Response.Body.Rollback.Parameters.Mode | Should -Be 'Audit'
        @($script:ExoCalls | Where-Object { $_.Cmdlet -eq 'Set-TransportRule' }).Count | Should -Be 1

        $script:ExoCalls = [System.Collections.Generic.List[object]]::new()
        $NoOp = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{}
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3281675'
                dryRun       = $false
                reason       = 'noop'
                Cmdlet       = 'Set-TransportRule'
                Parameters   = @{ Identity = 'RuleA'; Mode = 'Enforce' }
            }
        } -TriggerMetadata $null
        $NoOp.Body.Results | Should -Match 'No change'
        @($script:ExoCalls | Where-Object { $_.Cmdlet -eq 'Set-TransportRule' }).Count | Should -Be 0
    }

    It 'returns whole list Before/After for Priority changes' {
        $Response = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{}
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3281675'
                dryRun       = $false
                reason       = 'priority'
                Cmdlet       = 'Set-TransportRule'
                Parameters   = @{ Identity = 'RuleB'; Priority = 0 }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        @($Response.Body.Before).Count | Should -Be 2
        @($Response.Body.After).Count | Should -Be 2
    }

    It 'catches missing rule and out-of-range Priority in preview' {
        $Missing = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{}
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3281675'
                dryRun       = $true
                reason       = 'missing'
                Cmdlet       = 'Set-TransportRule'
                Parameters   = @{ Identity = 'NoSuchRule'; Mode = 'Enforce' }
            }
        } -TriggerMetadata $null
        $Missing.StatusCode | Should -Be 400

        $Range = Invoke-ExecExoAllowlistedCmdlet -Request @{
            Params  = @{ CIPPEndpoint = 'ExecExoAllowlistedCmdlet' }
            Headers = @{}
            Body    = @{
                tenantFilter = 'contoso.onmicrosoft.com'
                ticketNumber = '3281675'
                dryRun       = $true
                reason       = 'range'
                Cmdlet       = 'Set-TransportRule'
                Parameters   = @{ Identity = 'RuleA'; Priority = 99 }
            }
        } -TriggerMetadata $null
        $Range.StatusCode | Should -Be 400
    }
}

Describe 'Set-CIPPMailboxArchive' {
    BeforeAll {
        $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
        . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Set-CIPPMailboxArchive.ps1')
        function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
        function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = 'exchange failed' } }
        $script:ExoCalls = [System.Collections.Generic.List[object]]::new()
        function New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams, [switch]$useSystemMailbox)
            $script:ExoCalls.Add([pscustomobject]@{ Cmdlet = $cmdlet; Params = $cmdParams })
            [pscustomobject]@{ Identity = 'user@contoso.com' }
        }
    }

    BeforeEach {
        $script:ExoCalls = [System.Collections.Generic.List[object]]::new()
    }

    It 'calls Enable-Mailbox with Archive true when ArchiveEnabled is true' {
        $Result = Set-CIPPMailboxArchive -UserID 'user@contoso.com' -TenantFilter 'contoso.onmicrosoft.com' -ArchiveEnabled $true
        $Result | Should -Match 'enabled'
        @($script:ExoCalls | ForEach-Object { $_.Cmdlet }) | Should -Be @('Enable-Mailbox')
        $script:ExoCalls[0].Params.Archive | Should -Be $true
    }

    It 'calls Disable-Mailbox with Archive true and Confirm false when ArchiveEnabled is false' {
        $Result = Set-CIPPMailboxArchive -UserID 'user@contoso.com' -TenantFilter 'contoso.onmicrosoft.com' -ArchiveEnabled $false
        $Result | Should -Match 'disabled'
        @($script:ExoCalls | ForEach-Object { $_.Cmdlet }) | Should -Be @('Disable-Mailbox')
        $script:ExoCalls[0].Params.Archive | Should -Be $true
        $script:ExoCalls[0].Params.Confirm | Should -Be $false
    }

    It 'calls Enable-Mailbox with AutoExpandingArchive when passed' {
        $Result = Set-CIPPMailboxArchive -UserID 'user@contoso.com' -TenantFilter 'contoso.onmicrosoft.com' -ArchiveEnabled $true -AutoExpandingArchive
        $Result | Should -Match 'auto-expanding'
        @($script:ExoCalls | ForEach-Object { $_.Cmdlet }) | Should -Be @('Enable-Mailbox')
        $script:ExoCalls[0].Params.AutoExpandingArchive | Should -Be $true
    }
}

Describe 'Invoke-ExecEnableAutoExpandingArchive' {
    BeforeAll {
        class HttpResponseContext { [int]$StatusCode; [object]$Body; [object]$Headers }
        $Accelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
        if (-not $Accelerators::Get.ContainsKey('HttpStatusCode')) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }
        if (-not $Accelerators::Get.ContainsKey('HttpResponseContext')) { $Accelerators::Add('HttpResponseContext', [HttpResponseContext]) }
        $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
        . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Set-CIPPMailboxArchive.ps1')
        . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Email-Exchange/Administration/Invoke-ExecEnableAutoExpandingArchive.ps1')
        function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
        function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = if ($Exception.Exception) { $Exception.Exception.Message } else { $Exception.Message } } }
        $script:ExoCalls = [System.Collections.Generic.List[object]]::new()
        function New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams, [switch]$useSystemMailbox)
            $script:ExoCalls.Add([pscustomobject]@{ Cmdlet = $cmdlet; Params = $cmdParams })
            [pscustomobject]@{ Identity = 'user@contoso.com' }
        }
    }

    BeforeEach {
        $script:ExoCalls = [System.Collections.Generic.List[object]]::new()
    }

    It 'passes ArchiveEnabled true to Set-CIPPMailboxArchive' {
        $Response = Invoke-ExecEnableAutoExpandingArchive -Request @{
            Headers = @{}
            Body    = @{ ID = 'user@contoso.com'; tenantFilter = 'contoso.onmicrosoft.com'; username = 'user@contoso.com' }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        @($script:ExoCalls | ForEach-Object { $_.Cmdlet }) | Should -Be @('Enable-Mailbox')
        $script:ExoCalls[0].Params.AutoExpandingArchive | Should -Be $true
    }
}

Describe 'ExecDisableArchive' {
    BeforeAll {
        class HttpResponseContext { [int]$StatusCode; [object]$Body; [object]$Headers }
        $Accelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
        if (-not $Accelerators::Get.ContainsKey('HttpStatusCode')) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }
        if (-not $Accelerators::Get.ContainsKey('HttpResponseContext')) { $Accelerators::Add('HttpResponseContext', [HttpResponseContext]) }
        $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
        . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Set-CIPPMailboxArchive.ps1')
        . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Add-CIPPMoveArchiveItemsAudit.ps1')
        . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Email-Exchange/Administration/Invoke-ExecDisableArchive.ps1')
        function Get-CIPPMoveArchiveItemsPreview { param($TenantFilter, $UserPrincipalName) [pscustomobject]@{ ArchiveItemCount = 0; ArchiveTotalBytes = 0; PrimaryItemCount = 100; PrimaryTotalBytes = 1000000 } }
        function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
        function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = if ($Exception.Exception) { $Exception.Exception.Message } else { $Exception.Message } } }
        function Get-CippTable { param($tablename) @{ TableName = $tablename } }
        function Add-CIPPAzDataTableEntity { param($Table, $Entity, [switch]$Force) }
        $script:ExoCalls = [System.Collections.Generic.List[object]]::new()
        function New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams, [switch]$useSystemMailbox)
            $script:ExoCalls.Add([pscustomobject]@{ Cmdlet = $cmdlet; Params = $cmdParams })
            [pscustomobject]@{ Identity = 'user@contoso.com' }
        }
    }

    BeforeEach {
        $script:ExoCalls = [System.Collections.Generic.List[object]]::new()
    }

    It 'rejects non-numeric TicketNumber' {
        $Response = Invoke-ExecDisableArchive -Request @{
            Params  = @{ CIPPEndpoint = 'ExecDisableArchive' }
            Headers = @{}
            Query   = @{}
            Body    = @{ tenantFilter = 'contoso.onmicrosoft.com'; UserPrincipalName = 'user@contoso.com'; TicketNumber = 'abc123' }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match '6 to 8 digit'
    }

    It 'rejects TicketNumber shorter than 6 digits' {
        $Response = Invoke-ExecDisableArchive -Request @{
            Params  = @{ CIPPEndpoint = 'ExecDisableArchive' }
            Headers = @{}
            Query   = @{}
            Body    = @{ tenantFilter = 'contoso.onmicrosoft.com'; UserPrincipalName = 'user@contoso.com'; TicketNumber = '12345' }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match '6 to 8 digit'
    }

    It 'accepts Force as boolean true' {
        $Response = Invoke-ExecDisableArchive -Request @{
            Params  = @{ CIPPEndpoint = 'ExecDisableArchive' }
            Headers = @{}
            Query   = @{}
            Body    = @{ tenantFilter = 'contoso.onmicrosoft.com'; UserPrincipalName = 'user@contoso.com'; TicketNumber = '3278856'; Force = $true; Reason = 'Test reason' }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
    }

    It 'refuses Force string false when archive has items' {
        Mock Get-CIPPMoveArchiveItemsPreview { [pscustomobject]@{ ArchiveItemCount = 5; ArchiveTotalBytes = 1000; PrimaryItemCount = 100; PrimaryTotalBytes = 1000000 } }
        $Response = Invoke-ExecDisableArchive -Request @{
            Params  = @{ CIPPEndpoint = 'ExecDisableArchive' }
            Headers = @{}
            Query   = @{}
            Body    = @{ tenantFilter = 'contoso.onmicrosoft.com'; UserPrincipalName = 'user@contoso.com'; TicketNumber = '3278856'; Force = 'false' }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match 'still contains 5 item'
        @($script:ExoCalls | ForEach-Object { $_.Cmdlet }) | Should -BeNullOrEmpty
    }

    It 'rejects invalid Force value and writes audit' {
        $script:AuditEntities = [System.Collections.Generic.List[object]]::new()
        Mock Add-CIPPAzDataTableEntity { param($Table, $Entity, [switch]$Force) $script:AuditEntities.Add($Entity) }
        $Response = Invoke-ExecDisableArchive -Request @{
            Params  = @{ CIPPEndpoint = 'ExecDisableArchive' }
            Headers = @{}
            Query   = @{}
            Body    = @{ tenantFilter = 'contoso.onmicrosoft.com'; UserPrincipalName = 'user@contoso.com'; TicketNumber = '3278856'; Force = 'invalid' }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match 'boolean'
        $script:AuditEntities.Count | Should -BeGreaterThan 0
        $script:AuditEntities[0].Result | Should -Be 'Failed'
        $script:AuditEntities[0].ErrorSummary | Should -Match 'boolean'
    }

    It 'rejects ticket with trailing newline' {
        $Response = Invoke-ExecDisableArchive -Request @{
            Params  = @{ CIPPEndpoint = 'ExecDisableArchive' }
            Headers = @{}
            Query   = @{}
            Body    = @{ tenantFilter = 'contoso.onmicrosoft.com'; UserPrincipalName = 'user@contoso.com'; TicketNumber = "3278856`n" }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match '6 to 8 digit'
    }
}

Describe 'Teams app package' {
    It 'refuses a zip whose manifest id does not match' {
        Add-Type -AssemblyName System.IO.Compression
        $Stream = [System.IO.MemoryStream]::new()
        $Zip = [System.IO.Compression.ZipArchive]::new($Stream, [System.IO.Compression.ZipArchiveMode]::Create, $true)
        $Entry = $Zip.CreateEntry('manifest.json')
        $Writer = [System.IO.StreamWriter]::new($Entry.Open())
        $Writer.Write('{"id":"actual-id"}')
        $Writer.Dispose()
        $Zip.Dispose()
        $Package = [Convert]::ToBase64String($Stream.ToArray())
        $Checked = Test-CIPPTeamsAppPackage -PackageBase64 $Package -ExpectedManifestId 'expected-id'
        $Checked.Allowed | Should -BeFalse
        $Checked.Reason | Should -Match 'does not match'
    }
}

Describe 'secrets and Conditional Access' {
    It 'redacts secret fields and exact secret values' {
        $Copy = ConvertTo-CIPPGuardedWriteRedacted -Value @{ displayName = 'App'; secretText = 'super-secret-value' } -SecretValues @('super-secret-value')
        $Copy.secretText | Should -Be '[redacted]'
        ($Copy | ConvertTo-Json -Compress) | Should -Not -Match 'super-secret-value'
    }

    It 'masks a phone number on an authentication method' {
        $Masked = Protect-CIPPAuthMethod -Method ([pscustomobject]@{ phoneNumber = '+15551212'; '@odata.type' = '#microsoft.graph.phoneAuthenticationMethod' })
        $Masked.phoneNumber | Should -Be '*******12'
        $Masked.phoneNumber | Should -Not -Match '555'
    }

    It 'keeps excluded users when the patch omits them and names a drop when the patch clears them' {
        $Current = [pscustomobject]@{
            grantControls = [pscustomobject]@{ builtInControls = @('mfa') }
            conditions    = [pscustomobject]@{ users = [pscustomobject]@{ excludeUsers = @('breakglass@contoso.com'); excludeGroups = @() } }
        }
        $Merged = Merge-CIPPCAPolicyUpdate -Current $Current -Patch ([pscustomobject]@{ displayName = 'CA201' })
        @(Test-CIPPCAPolicyRemoval -Current $Current -Proposed $Merged) | Should -BeNullOrEmpty
        $Cleared = Merge-CIPPCAPolicyUpdate -Current $Current -Patch ([pscustomobject]@{ conditions = [pscustomobject]@{ users = [pscustomobject]@{ excludeUsers = @() } } })
        @(Test-CIPPCAPolicyRemoval -Current $Current -Proposed $Cleared) | Should -Contain 'excludeUsers'
        @(Test-CIPPCAPolicyRemoval -Current $Current -Proposed $Cleared -ConfirmRemoval @('excludeUsers')) | Should -BeNullOrEmpty
    }
}

Describe 'ExecAppRegistration secret handling' {
    BeforeAll {
        $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
        . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/Test-CIPPGuardedWriteRequest.ps1')
        . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/ConvertTo-CIPPGuardedWriteRedacted.ps1')
        . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/Add-CIPPGuardedWriteAudit.ps1')
        function Get-CippRequestAllowedPermissions { @() }
        function Get-CippKeyVaultName { 'manage365-vault' }
        function Set-CippKeyVaultSecret { param($VaultName, $Name, $SecretValue) $script:StoredSecretName = $Name }
        function Get-CippKeyVaultSecret {
            param($VaultName, $Name, [switch]$AsPlainText, [switch]$IncludeAttributes)
            $script:SecretReads++
            if ($script:SecretMissing) { throw 'SecretNotFound' }
            if ($script:SecretDeleteFails) { return @{ Value = 'super-secret-value'; Created = [datetimeoffset]::UtcNow } }
            return @{ Value = 'super-secret-value'; Created = $script:SecretCreated }
        }
        function Remove-CippKeyVaultSecret {
            param($VaultName, $Name)
            if ($script:SecretDeleteFails) { throw 'delete failed' }
            $script:RemovedSecret = $Name
        }
        function Get-CippTable { param($TableName) @{ TableName = $TableName } }
        function Add-CIPPAzDataTableEntity { param($Entity, [switch]$Force) $script:AuditEntity = $Entity }
        function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev) $script:LogMessage = $message }
        function New-GraphGetRequest {
            param($uri, $tenantid, $asApp)
            $script:GraphGets += [pscustomobject]@{ Uri = $uri }
            if ($uri -like '*/applications?*filter=displayName*') { return @() }
            if ($uri -like '*/applications/*requiredResourceAccess*') { return [pscustomobject]@{ requiredResourceAccess = @() } }
            if ($uri -like '*/applications/*keyCredentials*') { return [pscustomobject]@{ keyCredentials = @([pscustomobject]@{ keyId = 'cert-key-1' }) } }
            if ($uri -like '*/users/*') { return [pscustomobject]@{ id = ($uri -split '/users/')[-1].Split('?')[0] } }
            return @()
        }
        function New-GraphPOSTRequest {
            param($uri, $tenantid, $type, $body, $asApp)
            $script:GraphPosts += [pscustomobject]@{ Uri = $uri; Type = $type; Body = $body }
            if ($type -eq 'DELETE') { return $null }
            if ($uri -like '*/applications' -and $uri -notlike '*/addPassword' -and $uri -notlike '*/addKey' -and $uri -notlike '*/owners*') {
                $script:LastAppCreateBody = $body
                return [pscustomobject]@{ id = 'object-1'; appId = 'app-1'; keyCredentials = @([pscustomobject]@{ keyId = 'cert-key-1' }) }
            }
            if ($uri -like '*/servicePrincipals') { return [pscustomobject]@{ id = 'sp-1' } }
            if ($uri -like '*/addPassword') { return [pscustomobject]@{ keyId = 'key-1'; secretText = 'super-secret-value' } }
            if ($uri -like '*/owners*') { return $null }
            if ($uri -like '*/addKey') { throw 'addKey should not be used for certificate creates' }
        }
        class HttpResponseContext { [int]$StatusCode; [object]$Body; [object]$Headers }
        $Accelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
        if (-not $Accelerators::Get.ContainsKey('HttpStatusCode')) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }
        . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Tenant/Applications/Invoke-ExecAppRegistration.ps1')
        . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Tenant/Applications/Invoke-GetAppRegistrationSecret.ps1')
        . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Core/Invoke-ListMyApiRoles.ps1')
    }

    BeforeEach {
        $script:GraphGets = [System.Collections.Generic.List[object]]::new()
        $script:GraphPosts = [System.Collections.Generic.List[object]]::new()
        $script:LastAppCreateBody = $null
        $script:CIPPGuardedWriteHits = [System.Collections.Generic.List[object]]::new()
    }

    It 'stores the secret in Key Vault and leaves it out of the response, log, and audit' {
        $Request = @{
            Params  = @{ CIPPEndpoint = 'ExecAppRegistration' }
            Headers = @{}
            Body    = @{
                tenantFilter   = 'contoso.onmicrosoft.com'
                TicketNumber   = '327521'
                dryRun         = $false
                reason         = 'ticket 327521 characterization'
                DisplayName    = 'Contoso App'
                SignInAudience = 'AzureADMyOrg'
                Credential     = @{ Type = 'Secret'; ExpiryMonths = 6 }
            }
        }
        $Response = Invoke-ExecAppRegistration -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.SecretDelivery.SecretUri | Should -Match 'manage365-vault'
        $Response.Body.SecretDelivery.RetrievalEndpoint | Should -Be 'GetAppRegistrationSecret'
        $Response.Body.SecretDelivery.RetrievalExpiresAt | Should -Not -BeNullOrEmpty
        $script:StoredSecretName | Should -Be 'appreg-app-1-key-1'
        ($Response | ConvertTo-Json -Depth 8) | Should -Not -Match 'super-secret-value'
        $script:LogMessage | Should -Not -Match 'super-secret-value'
        ($script:AuditEntity | ConvertTo-Json -Depth 6) | Should -Not -Match 'super-secret-value'
        ($script:GraphPosts | Where-Object { $_.Uri -like '*/addKey' }).Count | Should -Be 0
        $script:LastAppCreateBody | Should -Match '"requiredResourceAccess":\[\]'
    }

    It 'defaults dryRun to true for ExecAppRegistration when omitted' {
        $Request = @{
            Params  = @{ CIPPEndpoint = 'ExecAppRegistration' }
            Headers = @{}
            Body    = @{
                tenantFilter   = 'contoso.onmicrosoft.com'
                ticketNumber   = '3275215'
                reason         = 'preview default'
                DisplayName    = 'Preview App'
                SignInAudience = 'AzureADMyOrg'
                Credential     = @{ Type = 'Secret'; ExpiryMonths = 6 }
            }
        }
        $Response = Invoke-ExecAppRegistration -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'DryRun'
        ($script:GraphPosts | Where-Object { $_.Type -eq 'POST' -and $_.Uri -like '*/applications' -and $_.Uri -notlike '*filter*' }).Count | Should -Be 0
    }

    It 'refuses private-key material and does not log the base64' {
        $Rsa = [System.Security.Cryptography.RSA]::Create(2048)
        $Req = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new(
            'CN=RefusePrivate',
            $Rsa,
            [System.Security.Cryptography.HashAlgorithmName]::SHA256,
            [System.Security.Cryptography.RSASignaturePadding]::Pkcs1
        )
        $WithKey = $Req.CreateSelfSigned([datetime]::UtcNow.AddDays(-1), [datetime]::UtcNow.AddYears(1))
        $PfxB64 = [Convert]::ToBase64String($WithKey.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Pfx, 'test-pass'))
        $Response = Invoke-ExecAppRegistration -Request @{
            Params  = @{ CIPPEndpoint = 'ExecAppRegistration' }
            Headers = @{}
            Body    = @{
                tenantFilter   = 'contoso.onmicrosoft.com'
                ticketNumber   = '3275215'
                dryRun         = $false
                reason         = 'pfx refuse'
                DisplayName    = 'Bad PFX App'
                SignInAudience = 'AzureADMyOrg'
                Credential     = @{ Type = 'Certificate'; CertificatePublicKeyBase64 = $PfxB64 }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        ($Response | ConvertTo-Json -Depth 6) | Should -Not -Match [regex]::Escape($PfxB64.Substring(0, [Math]::Min(40, $PfxB64.Length)))
        ($script:AuditEntity | ConvertTo-Json -Depth 6) | Should -Not -Match [regex]::Escape($PfxB64.Substring(0, [Math]::Min(40, $PfxB64.Length)))
    }

    It 'creates with public certificate keyCredentials and returns thumbprint and end date' {
        $Rsa = [System.Security.Cryptography.RSA]::Create(2048)
        $Req = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new(
            'CN=PublicOnly',
            $Rsa,
            [System.Security.Cryptography.HashAlgorithmName]::SHA256,
            [System.Security.Cryptography.RSASignaturePadding]::Pkcs1
        )
        $WithKey = $Req.CreateSelfSigned([datetime]::UtcNow.AddDays(-1), [datetime]::UtcNow.AddYears(1))
        $Public = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($WithKey.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Cert))
        $PubB64 = [Convert]::ToBase64String($Public.RawData)
        $Owner = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
        $Response = Invoke-ExecAppRegistration -Request @{
            Params  = @{ CIPPEndpoint = 'ExecAppRegistration' }
            Headers = @{}
            Body    = @{
                tenantFilter   = 'contoso.onmicrosoft.com'
                ticketNumber   = '3275215'
                dryRun         = $false
                reason         = 'cert create'
                DisplayName    = 'Cert App'
                SignInAudience = 'AzureADMyOrg'
                Notes          = 'mail-read scoped app'
                Description    = 'test'
                Owners         = @($Owner)
                Credential     = @{ Type = 'Certificate'; CertificatePublicKeyBase64 = $PubB64 }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.CredentialThumbprint | Should -Be $Public.Thumbprint
        $Response.Body.CredentialEndDateTime | Should -Not -BeNullOrEmpty
        $Response.Body.ServicePrincipalId | Should -Be 'sp-1'
        $Response.Body.PSObject.Properties.Name | Should -Not -Contain 'SecretDelivery'
        $script:LastAppCreateBody | Should -Match 'keyCredentials'
        ($script:GraphPosts | Where-Object { $_.Uri -like '*/addKey' }).Count | Should -Be 0
        ($script:GraphPosts | Where-Object { $_.Uri -like '*/owners*' }).Count | Should -Be 1
    }

    It 'refuses duplicate display names even on dry run' {
        function New-GraphGetRequest {
            param($uri, $tenantid, $asApp)
            if ($uri -like '*/applications?*filter=displayName*') {
                return @([pscustomobject]@{ id = 'existing-1'; appId = 'existing-app'; displayName = 'Dup App' })
            }
            return @()
        }
        $Response = Invoke-ExecAppRegistration -Request @{
            Params  = @{ CIPPEndpoint = 'ExecAppRegistration' }
            Headers = @{}
            Body    = @{
                tenantFilter   = 'contoso.onmicrosoft.com'
                ticketNumber   = '3275215'
                reason         = 'dup'
                DisplayName    = 'Dup App'
                SignInAudience = 'AzureADMyOrg'
                Credential     = @{ Type = 'Secret'; ExpiryMonths = 6 }
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 409
        $Response.Body.ExistingObjectId | Should -Be 'existing-1'
    }

    It 'returns a stored secret once and leaves it out of the audit row' {
        $script:CIPPGuardedWriteHits = [System.Collections.Generic.List[object]]::new()
        $script:SecretReads = 0
        $script:SecretMissing = $false
        $script:SecretDeleteFails = $false
        $script:SecretCreated = [datetimeoffset]::UtcNow
        $script:RemovedSecret = $null
        $script:LogMessage = $null
        $AppId = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
        $KeyId = '11111111-2222-3333-4444-555555555555'
        $Request = @{
            Params  = @{ CIPPEndpoint = 'GetAppRegistrationSecret' }
            Headers = @{}
            Body    = @{ tenantFilter = 'contoso.onmicrosoft.com'; ticketNumber = '3275215'; dryRun = $false; AppId = $AppId; CredentialKeyId = $KeyId }
        }
        $Response = Invoke-GetAppRegistrationSecret -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Secret | Should -Be 'super-secret-value'
        $script:RemovedSecret | Should -Be "appreg-$AppId-$KeyId"
        $script:SecretReads | Should -Be 1
        ($script:AuditEntity | ConvertTo-Json -Depth 6) | Should -Not -Match 'super-secret-value'
        $script:LogMessage | Should -Not -Match 'super-secret-value'

        $script:SecretReads = 0
        $Dry = Invoke-GetAppRegistrationSecret -Request @{
            Params  = @{ CIPPEndpoint = 'GetAppRegistrationSecret' }
            Headers = @{}
            Body    = @{ tenantFilter = 'contoso.onmicrosoft.com'; ticketNumber = '3275215'; dryRun = $true; AppId = $AppId; CredentialKeyId = $KeyId }
        } -TriggerMetadata $null
        $Dry.StatusCode | Should -Be 200
        $Dry.Body.Status | Should -Be 'DryRun'
        $Dry.Body.Secret | Should -BeNullOrEmpty
        $script:SecretReads | Should -Be 0
    }

    It 'refuses an expired secret and does not return it' {
        $script:CIPPGuardedWriteHits = [System.Collections.Generic.List[object]]::new()
        $script:SecretCreated = [datetimeoffset]::UtcNow.AddHours(-25)
        $script:SecretDeleteFails = $false
        $Response = Invoke-GetAppRegistrationSecret -Request @{
            Params  = @{ CIPPEndpoint = 'GetAppRegistrationSecret' }
            Headers = @{}
            Body    = @{
                tenantFilter    = 'contoso.onmicrosoft.com'
                ticketNumber    = '3275215'
                AppId           = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
                CredentialKeyId = '11111111-2222-3333-4444-555555555555'
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 410
        ($Response | ConvertTo-Json -Depth 6) | Should -Not -Match 'super-secret-value'
    }
}

Describe 'ListMyApiRoles' {
    BeforeAll {
        $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
        . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Core/Invoke-ListMyApiRoles.ps1')
    }

    It 'returns the permissions resolved for this request' {
        function Get-CippRequestAllowedPermissions { @('CIPP.Core.Read', 'Tenant.AppGovernance.ReadWrite') }
        $script:CippAccessUserContext = [pscustomobject]@{ Roles = @('admin') }
        $Response = Invoke-ListMyApiRoles -Request @{ Params = @{ CIPPEndpoint = 'ListMyApiRoles' } } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -Contain 'Tenant.AppGovernance.ReadWrite'
        $Response.Body.Roles | Should -Contain 'admin'
    }
}

Describe 'GuardedTenantWrites feature flag' {
    It 'ships disabled and names the new write endpoints' {
        $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
        $Flags = Get-Content (Join-Path $RepoRoot 'Config/FeatureFlags.json') -Raw | ConvertFrom-Json
        $Flag = $Flags | Where-Object { $_.Id -eq 'GuardedTenantWrites' }
        $Flag.Enabled | Should -BeFalse
        $Flag.Endpoints | Should -Contain 'ExecGraphWrite'
        $Flag.Endpoints | Should -Contain 'ExecAppRegistration'
        $Flag.Endpoints | Should -Contain 'GetAppRegistrationSecret'
        foreach ($Name in @('ExecCustomMailFilterPolicy', 'ExecPresetSecurityPolicy', 'ExecInboundConnectorEnhancedFiltering', 'ExecMailboxJunkConfiguration', 'ExecFocusedInbox', 'ExecSoftDeleteMailboxFolder', 'ExecRestoreMailboxFolder')) {
            $Flag.Endpoints | Should -Contain $Name
        }
        $Flag.Endpoints | Should -Not -Contain 'ListUserAuthMethods'
        $Flag.Endpoints | Should -Not -Contain 'ListMyApiRoles'
    }

    It 'publishes the allowlist in openapi.json' {
        $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
        $Spec = Get-Content (Join-Path $RepoRoot 'Config/openapi.json') -Raw
        foreach ($Phrase in @(
                'Remove-ServicePrincipal',
                'Remove-ManagementScope',
                'Application Mail.Read',
                'Application Calendars.Read',
                'Application Mail.ReadBasic',
                'TrustedSendersAndDomains',
                'DELETE servicePrincipals/{id}/appRoleAssignments/{id}',
                'POST chats/{id}/installedApps',
                'DELETE chats/{id}/installedApps/{id}',
                'DELETE appCatalogs/teamsApps/{id}',
                'DELETE applications/{id}',
                'DELETE servicePrincipals/{id}',
                'consentType Principal only',
                'GetAppRegistrationSecret',
                'ListMyApiRoles'
            )) {
            $Spec | Should -Match ([regex]::Escape($Phrase))
        }
    }
}

Describe 'ExecSetMailboxCustomAttributes guarded path' {
    BeforeAll {
        class HttpResponseContext { [int]$StatusCode; [object]$Body; [object]$Headers }
        $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
        . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/Test-CIPPGuardedWriteRequest.ps1')
        function Add-CIPPGuardedWriteAudit { param($Endpoint, $Tenant, $Ticket, $Caller, $Request, $Before, $After, [bool]$DryRun, [string]$Result) 'audit-1' }
        function Write-LogMessage { param($API, $tenant, $message, $sev) }
        function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = 'exchange failed' } }
        function New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams, $Select)
            $script:ExoCalls.Add([pscustomobject]@{ Cmdlet = $cmdlet; Params = $cmdParams })
            if ($cmdlet -eq 'Get-Mailbox') { return [pscustomobject]@{ CustomAttribute3 = 'old-value' } }
        }
        . (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Email-Exchange/Administration/Invoke-ExecSetMailboxCustomAttributes.ps1')
    }

    BeforeEach {
        $script:CIPPGuardedWriteHits = [System.Collections.Generic.List[object]]::new()
        $script:ExoCalls = [System.Collections.Generic.List[object]]::new()
    }

    It 'rejects a missing ticket before reading the mailbox' {
        $Response = Invoke-ExecSetMailboxCustomAttributes -Request @{
            Params = @{ CIPPEndpoint = 'ExecSetMailboxCustomAttributes' }
            Body   = @{ tenantFilter = 'contoso.onmicrosoft.com'; AttributeNumber = 3; Value = 'new'; Identity = 'user@contoso.com' }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match 'ticketNumber'
        $script:ExoCalls.Count | Should -Be 0
    }

    It 'rejects a blank tenantFilter' {
        $Response = Invoke-ExecSetMailboxCustomAttributes -Request @{
            Params = @{ CIPPEndpoint = 'ExecSetMailboxCustomAttributes' }
            Body   = @{ tenantFilter = ''; ticketNumber = '3275215'; AttributeNumber = 3; Value = 'new'; Identity = 'user@contoso.com' }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match 'tenantFilter'
    }

    It 'returns the old and new values on a dry run and does not write' {
        $Response = Invoke-ExecSetMailboxCustomAttributes -Request @{
            Params  = @{ CIPPEndpoint = 'ExecSetMailboxCustomAttributes' }
            Headers = @{}
            Body    = @{
                tenantFilter    = 'contoso.onmicrosoft.com'
                ticketNumber    = '3275215'
                dryRun          = $true
                AttributeNumber = 3
                Value           = 'new-value'
                Identity        = 'user@contoso.com'
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'DryRun'
        $Response.Body.OldValue | Should -Be 'old-value'
        $Response.Body.NewValue | Should -Be 'new-value'
        @($script:ExoCalls | ForEach-Object { $_.Cmdlet }) | Should -Be @('Get-Mailbox')
    }

    It 'writes one attribute and keeps an empty value as a clear' {
        $Response = Invoke-ExecSetMailboxCustomAttributes -Request @{
            Params  = @{ CIPPEndpoint = 'ExecSetMailboxCustomAttributes' }
            Headers = @{}
            Body    = @{
                tenantFilter    = 'contoso.onmicrosoft.com'
                ticketNumber    = '3275215'
                dryRun          = $false
                AttributeNumber = 3
                Value           = ''
                Identity        = 'user@contoso.com'
            }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.OldValue | Should -Be 'old-value'
        $Response.Body.NewValue | Should -Be ''
        @($script:ExoCalls | ForEach-Object { $_.Cmdlet }) | Should -Be @('Get-Mailbox', 'Set-Mailbox')
        $script:ExoCalls[1].Params.CustomAttribute3 | Should -Be ''
    }

    It 'still updates CustomAttribute1 for the mailbox editor without a ticket' {
        $Response = Invoke-ExecSetMailboxCustomAttributes -Request @{
            Params  = @{ CIPPEndpoint = 'ExecSetMailboxCustomAttributes' }
            Headers = @{}
            Body    = [pscustomobject]@{ tenantFilter = 'contoso.onmicrosoft.com'; userid = 'user@contoso.com'; Identity = 'user@contoso.com'; CustomAttribute1 = 'editor' }
        } -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        @($script:ExoCalls | ForEach-Object { $_.Cmdlet }) | Should -Be @('Set-Mailbox')
        $script:ExoCalls[0].Params.CustomAttribute1 | Should -Be 'editor'
    }

    It 'rejects an attribute number outside 1 to 15 and a value over 1024 characters' {
        $High = Invoke-ExecSetMailboxCustomAttributes -Request @{
            Params  = @{ CIPPEndpoint = 'ExecSetMailboxCustomAttributes' }
            Headers = @{}
            Body    = @{ tenantFilter = 'contoso.onmicrosoft.com'; ticketNumber = '3275215'; AttributeNumber = 16; Value = 'x'; Identity = 'user@contoso.com' }
        } -TriggerMetadata $null
        $High.StatusCode | Should -Be 400
        $Long = Invoke-ExecSetMailboxCustomAttributes -Request @{
            Params  = @{ CIPPEndpoint = 'ExecSetMailboxCustomAttributes' }
            Headers = @{}
            Body    = @{ tenantFilter = 'contoso.onmicrosoft.com'; ticketNumber = '3275215'; AttributeNumber = 1; Value = ('x' * 1025); Identity = 'user@contoso.com' }
        } -TriggerMetadata $null
        $Long.StatusCode | Should -Be 400
        $script:ExoCalls.Count | Should -Be 0
    }
}

Describe 'GuardedTenantWrites off returns 503' {
    BeforeAll {
        class HttpResponseContext { [int]$StatusCode; [object]$Body; [object]$Headers }
        $script:FlagRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
        function Set-CippUserAgentContext { param($Headers) }
        function Get-CIPPFeatureFlag {
            $Flags = Get-Content (Join-Path $script:FlagRoot 'Config/FeatureFlags.json') -Raw | ConvertFrom-Json
            foreach ($Flag in $Flags) {
                if ($Flag.Id -eq 'GuardedTenantWrites') { $Flag.Enabled = $false }
            }
            return $Flags
        }
        . (Join-Path $script:FlagRoot 'Modules/CIPPCore/Public/Entrypoints/HTTP Functions/New-CippCoreRequest.ps1')
    }

    It 'returns 503 for every endpoint named on the flag' {
        $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
        $Flag = Get-Content (Join-Path $RepoRoot 'Config/FeatureFlags.json') -Raw | ConvertFrom-Json | Where-Object { $_.Id -eq 'GuardedTenantWrites' }
        foreach ($Name in @($Flag.Endpoints)) {
            $Response = New-CippCoreRequest -Request @{
                Params  = @{ CIPPEndpoint = $Name }
                Headers = @{}
                Body    = @{ tenantFilter = 'contoso.onmicrosoft.com' }
            } -TriggerMetadata @{}
            [int]$Response.StatusCode | Should -Be 503
        }
    }
}

Describe 'GuardedWrite config path resolution (Freshdesk #3280061)' {
    BeforeAll {
        $script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    }

    It 'resolves ExoCmdletAllowlist.json in the source layout' {
        $SourceLayout = Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/GuardedWrite'
        $ConfigPath = Resolve-CIPPGuardedWriteConfigPath -RelativePath 'GuardedWrites/ExoCmdletAllowlist.json' -PSScriptRoot $SourceLayout
        $ConfigPath | Should -Not -BeNullOrEmpty
        Test-Path -LiteralPath $ConfigPath -PathType Leaf | Should -BeTrue
        $Allowlist = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
        $Allowlist.PSObject.Properties['Set-AcceptedDomain'] | Should -Not -BeNullOrEmpty
        $Allowlist.'Set-AcceptedDomain' | Should -Contain 'Identity'
        $Allowlist.'Set-AcceptedDomain' | Should -Contain 'DomainType'
    }

    It 'resolves GraphAllowlist.json in the source layout' {
        $SourceLayout = Join-Path $script:RepoRoot 'Modules/CIPPCore/Public/GuardedWrite'
        $ConfigPath = Resolve-CIPPGuardedWriteConfigPath -RelativePath 'GuardedWrites/GraphAllowlist.json' -PSScriptRoot $SourceLayout
        $ConfigPath | Should -Not -BeNullOrEmpty
        Test-Path -LiteralPath $ConfigPath -PathType Leaf | Should -BeTrue
        $Allowlist = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
        $Allowlist | Should -Not -BeNullOrEmpty
        ($Allowlist | Where-Object { $_.method -eq 'POST' -and $_.path -match 'oauth2PermissionGrants' }) | Should -Not -BeNullOrEmpty
    }

    It 'resolves ExoCmdletAllowlist.json in a simulated compiled layout' {
        $TempRoot = Join-Path $TestDrive 'SimulatedCompiled'
        $ModulePath = Join-Path $TempRoot 'Modules/CIPPCore'
        $ConfigPath = Join-Path $TempRoot 'Config/GuardedWrites'
        New-Item -ItemType Directory -Path $ModulePath -Force | Out-Null
        New-Item -ItemType Directory -Path $ConfigPath -Force | Out-Null
        Copy-Item -Path (Join-Path $script:RepoRoot 'Config/GuardedWrites/ExoCmdletAllowlist.json') `
            -Destination (Join-Path $ConfigPath 'ExoCmdletAllowlist.json') -Force
        $ResolvedPath = Resolve-CIPPGuardedWriteConfigPath -RelativePath 'GuardedWrites/ExoCmdletAllowlist.json' -PSScriptRoot $ModulePath
        $ResolvedPath | Should -Not -BeNullOrEmpty
        Test-Path -LiteralPath $ResolvedPath -PathType Leaf | Should -BeTrue
        $Allowlist = Get-Content -LiteralPath $ResolvedPath -Raw | ConvertFrom-Json
        $Allowlist.'Set-AcceptedDomain' | Should -Contain 'Identity'
    }

    It 'resolves GraphAllowlist.json in a simulated compiled layout' {
        $TempRoot = Join-Path $TestDrive 'SimulatedCompiled'
        $ModulePath = Join-Path $TempRoot 'Modules/CIPPCore'
        $ConfigPath = Join-Path $TempRoot 'Config/GuardedWrites'
        New-Item -ItemType Directory -Path $ModulePath -Force | Out-Null
        New-Item -ItemType Directory -Path $ConfigPath -Force | Out-Null
        Copy-Item -Path (Join-Path $script:RepoRoot 'Config/GuardedWrites/GraphAllowlist.json') `
            -Destination (Join-Path $ConfigPath 'GraphAllowlist.json') -Force
        $ResolvedPath = Resolve-CIPPGuardedWriteConfigPath -RelativePath 'GuardedWrites/GraphAllowlist.json' -PSScriptRoot $ModulePath
        $ResolvedPath | Should -Not -BeNullOrEmpty
        Test-Path -LiteralPath $ResolvedPath -PathType Leaf | Should -BeTrue
        $Allowlist = Get-Content -LiteralPath $ResolvedPath -Raw | ConvertFrom-Json
        $Allowlist | Should -Not -BeNullOrEmpty
    }

    It 'uses CIPPRootPath when set' {
        $TempRoot = Join-Path $TestDrive 'CIPPRootPathTest'
        $ConfigPath = Join-Path $TempRoot 'Config/GuardedWrites'
        New-Item -ItemType Directory -Path $ConfigPath -Force | Out-Null
        Copy-Item -Path (Join-Path $script:RepoRoot 'Config/GuardedWrites/ExoCmdletAllowlist.json') `
            -Destination (Join-Path $ConfigPath 'ExoCmdletAllowlist.json') -Force
        $OriginalCIPPRootPath = $env:CIPPRootPath
        try {
            $env:CIPPRootPath = $TempRoot
            $ResolvedPath = Resolve-CIPPGuardedWriteConfigPath -RelativePath 'GuardedWrites/ExoCmdletAllowlist.json' `
                -PSScriptRoot '/this/path/does/not/exist'
            $ResolvedPath | Should -Be (Join-Path $TempRoot 'Config/GuardedWrites/ExoCmdletAllowlist.json')
            Test-Path -LiteralPath $ResolvedPath -PathType Leaf | Should -BeTrue
        } finally {
            $env:CIPPRootPath = $OriginalCIPPRootPath
        }
    }

    It 'throws a clear error when no config file is found' {
        { Resolve-CIPPGuardedWriteConfigPath -RelativePath 'GuardedWrites/NonExistent.json' `
                -PSScriptRoot '/nonexistent/path' -ErrorAction Stop
        } | Should -Throw -ExpectedMessage '*GuardedWrite config file not found*'
    }

    It 'Get-CIPPExoAllowlistedCmdletPlan loads the allowlist and accepts Set-AcceptedDomain' {
        $Plan = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' `
            -Parameters @{ Identity = 'contoso.com'; DomainType = 'Authoritative' }
        $Plan.Allowed | Should -BeTrue
        $Plan.Cmdlet | Should -Be 'Set-AcceptedDomain'
    }

    It 'Get-CIPPGraphWritePlan loads the allowlist and accepts oauth2PermissionGrants' {
        $Plan = Get-CIPPGraphWritePlan -Method POST -Path 'oauth2PermissionGrants' -ApiVersion v1.0 -Body @{}
        $Plan.Allowed | Should -BeTrue
        $Plan.Method | Should -Be 'POST'
    }

    It 'throws when allowlist JSON is malformed' {
        $TempRoot = Join-Path $TestDrive 'MalformedJSON'
        $ConfigPath = Join-Path $TempRoot 'Config/GuardedWrites'
        New-Item -ItemType Directory -Path $ConfigPath -Force | Out-Null
        Set-Content -Path (Join-Path $ConfigPath 'ExoCmdletAllowlist.json') -Value '{ invalid json' -Force
        $OriginalCIPPRootPath = $env:CIPPRootPath
        try {
            $env:CIPPRootPath = $TempRoot
            {
                Get-CIPPExoAllowlistedCmdletPlan -Cmdlet 'Set-AcceptedDomain' `
                    -Parameters @{ Identity = 'contoso.com'; DomainType = 'Authoritative' }
            } | Should -Throw -ExpectedMessage '*Failed to load or parse*'
        } finally {
            $env:CIPPRootPath = $OriginalCIPPRootPath
        }
    }
}
