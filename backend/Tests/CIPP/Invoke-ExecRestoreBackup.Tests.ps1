# Restore writes rows into the table each row names, so the table must be one a CIPP backup
# exports, role/credential tables need superadmin, and the caller must hold all tenants.

BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Join-Path $BackendRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Settings/Invoke-ExecRestoreBackup.ps1'
    $BackupPath = Join-Path $BackendRoot 'Modules/CIPPCore/Public/New-CIPPBackup.ps1'

    ([PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')).GetMethod('Add').Invoke(
        $null, @('HttpStatusCode', [System.Net.HttpStatusCode]))

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    function Get-CippTable { param($tablename) }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Get-CIPPBackup { param($Type, $Name) }
    function Read-CIPPBackupBlob { param($Resource) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Test-CIPPAccessUserRole { param($User) $User }
    function Get-CippRequestAllowedPermissions { }
    function Test-CIPPAccess { param($Request, [switch]$TenantList) }
    function Clear-CippAccessScopeCache { }

    . $FunctionPath

    # Tables New-CIPPBackup exports for a CIPP backup, read from its source.
    $Ast = [System.Management.Automation.Language.Parser]::ParseFile($BackupPath, [ref]$null, [ref]$null)
    $Assign = $Ast.Find({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$BackupTables' }, $true)
    $script:ExportedTables = @($Assign.Right.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true).Value)

    function New-TestRequest {
        param($Body, [string[]]$HeaderRoles)
        $Principal = @{ userDetails = 'caller@contoso.com'; userRoles = $HeaderRoles } | ConvertTo-Json -Compress
        [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'ExecRestoreBackup' }
            Headers = @{ 'x-ms-client-principal' = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Principal)) }
            Body    = $Body
            Query   = @{}
        }
    }

    function New-Row {
        param([string]$Table, [string]$RowKey = 'probe')
        [pscustomobject]@{ table = $Table; PartitionKey = 'probe'; RowKey = $RowKey }
    }
}

Describe 'Invoke-ExecRestoreBackup selection' {
    BeforeEach {
        $script:Written = [System.Collections.Generic.List[string]]::new()
        Mock Get-CippTable { @{ TableName = $tablename } }
        Mock Add-CIPPAzDataTableEntity { $script:Written.Add("$($TableName)|$($Entity.PartitionKey)|$($Entity.RowKey)") }
        Mock Get-CippRequestAllowedPermissions { , @('CIPP.AppSettings.ReadWrite') }
        Mock Test-CIPPAccess { @('AllTenants') }
        Mock Write-LogMessage {}
        $script:Rows = @(
            [pscustomobject]@{ table = 'Domains'; PartitionKey = 'd'; RowKey = 'one' }
            [pscustomobject]@{ table = 'Domains'; PartitionKey = 'd'; RowKey = 'two' }
            [pscustomobject]@{ table = 'templates'; PartitionKey = 'CATemplate'; RowKey = 'ca1' }
            [pscustomobject]@{ table = 'templates'; PartitionKey = 'CATemplate'; RowKey = 'ca2' }
            [pscustomobject]@{ table = 'TenantGroups'; PartitionKey = 'g'; RowKey = 'grp' }
        )
        Mock Get-CIPPBackup { [pscustomobject]@{ Backup = ($script:Rows | ConvertTo-Json -Compress) } }
    }

    It 'restores whole categories by type and single rows by key' {
        $Body = [pscustomobject]@{ BackupName = 'CippBackup_2026-11-25-0100'; SelectedTypes = @('Domains'); SelectedItems = @('templates|CATemplate|ca2') }
        $null = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body $Body -HeaderRoles 'admin') -TriggerMetadata $null
        @($script:Written) | Should -Be @('Domains|d|one', 'Domains|d|two', 'templates|CATemplate|ca2')
    }

    It 'restores nothing when both lists are empty' {
        $Body = [pscustomobject]@{ BackupName = 'CippBackup_2026-11-25-0100'; SelectedTypes = @(); SelectedItems = @() }
        $null = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body $Body -HeaderRoles 'admin') -TriggerMetadata $null
        $script:Written.Count | Should -Be 0
    }

    It 'restores everything when no selection is sent' {
        $Body = [pscustomobject]@{ BackupName = 'CippBackup_2026-11-25-0100' }
        $null = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body $Body -HeaderRoles 'admin') -TriggerMetadata $null
        $script:Written.Count | Should -Be 5
    }
}

Describe 'Invoke-ExecRestoreBackup table access' {
    BeforeEach {
        $script:Written = [System.Collections.Generic.List[string]]::new()
        $script:Opened = [System.Collections.Generic.List[string]]::new()
        $script:Permissions = @('CIPP.AppSettings.ReadWrite')
        $script:TenantList = @('AllTenants')
        Mock Get-CippTable { $script:Opened.Add([string]$tablename); @{ TableName = $tablename } }
        Mock Add-CIPPAzDataTableEntity { $script:Written.Add([string]$TableName) }
        Mock Get-CippRequestAllowedPermissions { , $script:Permissions }
        Mock Test-CIPPAccess { $script:TenantList }
        Mock Write-LogMessage {}
    }

    Context 'admin caller' {
        It 'does not restore an allowedUsers row' {
            $Response = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body @(New-Row 'allowedUsers') -HeaderRoles 'admin') -TriggerMetadata $null
            $script:Written | Should -Not -Contain 'allowedUsers'
            $Response.Body.Results | Should -Match 'allowedUsers'
        }

        It 'does not restore an ApiClients row, whatever the casing' {
            $Rows = @((New-Row 'ApiClients'), (New-Row 'APICLIENTS' 'probe2'))
            $null = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body $Rows -HeaderRoles 'admin') -TriggerMetadata $null
            $script:Written.Count | Should -Be 0
        }

        It 'still cannot restore the tables that already required superadmin' {
            $Rows = @('AccessRoleGroups', 'allowedAppRoles', 'AccessIPRanges', 'CustomRoles', 'DevSecrets' | ForEach-Object { New-Row $_ })
            $null = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body $Rows -HeaderRoles 'admin') -TriggerMetadata $null
            $script:Written.Count | Should -Be 0
        }

        It 'does not restore the tables and partitions whose own settings pages need superadmin' {
            $Rows = @(
                (New-Row 'PartnerTenants'), (New-Row 'DiagnosticsPresets')
                [pscustomobject]@{ table = 'AppPermissions'; PartitionKey = 'CIPP-SAM'; RowKey = 'CIPP-SAM' }
                [pscustomobject]@{ table = 'Config'; PartitionKey = 'TimeSettings'; RowKey = 'TimeSettings' }
                [pscustomobject]@{ table = 'templates'; PartitionKey = 'JITRoleTemplate'; RowKey = 'jit-1' }
                (New-Row 'ScheduledTasks')
                [pscustomobject]@{ table = 'AppPermissions'; PartitionKey = 'Templates'; RowKey = 'set-1' }
            )
            $Response = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body $Rows -HeaderRoles 'admin') -TriggerMetadata $null
            @($script:Written) | Should -Be @('AppPermissions')
            $Response.Body.Results | Should -Match 'AppPermissions \(CIPP-SAM\)'
            $Response.Body.Results | Should -Match 'PartnerTenants'
        }

        It 'never opens or writes a table a CIPP backup does not contain' {
            $null = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body @(New-Row 'SomethingNew') -HeaderRoles 'admin') -TriggerMetadata $null
            $script:Opened | Should -Not -Contain 'SomethingNew'
            $script:Written.Count | Should -Be 0
        }

        It 'restores ordinary backup tables and reports the skipped ones' {
            $Rows = @((New-Row 'templates'), (New-Row 'Config'), (New-Row 'standards'), (New-Row 'ApiClients'))
            $Response = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body $Rows -HeaderRoles 'admin') -TriggerMetadata $null
            @($script:Written) | Should -Be @('templates', 'Config', 'standards')
            $Response.StatusCode | Should -Be 200
            $Response.Body.Results | Should -Match 'Successfully restored 3 rows'
            $Response.Body.Results | Should -Match 'ApiClients'
        }

        It 'applies the same rules to a stored backup restored by name' {
            $Stored = @((New-Row 'templates'), (New-Row 'allowedUsers'), (New-Row 'ApiClients')) | ConvertTo-Json -Compress
            Mock Get-CIPPBackup { [pscustomobject]@{ Backup = $Stored } }
            $null = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body ([pscustomobject]@{ BackupName = 'CippBackup_x' }) -HeaderRoles 'admin') -TriggerMetadata $null
            @($script:Written) | Should -Be @('templates')
        }
    }

    Context 'superadmin caller' {
        BeforeEach { $script:Permissions = @('CIPP.AppSettings.ReadWrite', 'CIPP.SuperAdmin.ReadWrite') }

        It 'finds the role tables and their IP ranges in what New-CIPPBackup exports' {
            # A restored role without its IP ranges would work from any address.
            $script:ExportedTables | Should -Contain 'CustomRoles'
            $script:ExportedTables | Should -Contain 'AccessIPRanges'
        }

        It 'restores every table New-CIPPBackup exports' {
            $script:ExportedTables.Count | Should -BeGreaterThan 20
            $Rows = @($script:ExportedTables | ForEach-Object { New-Row $_ })
            $null = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body $Rows -HeaderRoles 'superadmin') -TriggerMetadata $null
            @($script:Written) | Should -Be $script:ExportedTables
        }

        It 'still refuses a table that is not part of a CIPP instance backup' {
            $null = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body @(New-Row 'SomethingNew') -HeaderRoles 'superadmin') -TriggerMetadata $null
            $script:Written.Count | Should -Be 0
        }

        It 'does not restore DevSecrets, which no backup contains' {
            $Response = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body @(New-Row 'DevSecrets') -HeaderRoles 'superadmin') -TriggerMetadata $null
            $script:Written | Should -Not -Contain 'DevSecrets'
            $Response.Body.Results | Should -Match 'DevSecrets'
        }

        It 'restores the superadmin-only partitions' {
            $Rows = @(
                [pscustomobject]@{ table = 'AppPermissions'; PartitionKey = 'CIPP-SAM'; RowKey = 'CIPP-SAM' }
                [pscustomobject]@{ table = 'PartnerTenants'; PartitionKey = 'Partners'; RowKey = 'p1' }
            )
            $null = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body $Rows -HeaderRoles 'superadmin') -TriggerMetadata $null
            @($script:Written) | Should -Be @('AppPermissions', 'PartnerTenants')
        }

        It 'restores an allowedUsers row' {
            $null = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body @(New-Row 'allowedUsers') -HeaderRoles 'superadmin') -TriggerMetadata $null
            $script:Written | Should -Contain 'allowedUsers'
        }

        It 'is treated as its impersonated role' {
            # Request permissions follow the impersonated role; the signed-in principal still says superadmin.
            $script:Permissions = @('CIPP.AppSettings.ReadWrite')
            $null = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body @(New-Row 'ApiClients') -HeaderRoles 'superadmin') -TriggerMetadata $null
            $script:Written.Count | Should -Be 0
        }
    }

    Context 'caller limited to some tenants' {
        It 'refuses the whole restore before writing anything' {
            $script:TenantList = @('customer-a')
            $Response = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body @(New-Row 'templates') -HeaderRoles 'authenticated', 'restore-role') -TriggerMetadata $null
            $Response.StatusCode | Should -Be 403
            $script:Written.Count | Should -Be 0
        }
    }
}

Describe 'Invoke-ExecRestoreBackup DLP template completeness mark' {
    BeforeEach {
        $script:Entities = [System.Collections.Generic.List[object]]::new()
        Mock Get-CippTable { @{ TableName = $tablename } }
        Mock Add-CIPPAzDataTableEntity { $script:Entities.Add($Entity) }
        Mock Get-CippRequestAllowedPermissions { , @('CIPP.AppSettings.ReadWrite') }
        Mock Test-CIPPAccess { @('AllTenants') }
        Mock Write-LogMessage {}
        $script:Json = "{`n  `"name`": `"Finance DLP`"`n}"
        $script:Hash = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($script:Json))).ToLowerInvariant()
        $script:DlpRow = [pscustomobject]@{ table = 'templates'; PartitionKey = 'DlpCompliancePolicyTemplate'; RowKey = 'dlp1'; JSON = $script:Json; CompleteSnapshotHash = $script:Hash }
    }

    It 'drops the mark from a template restored from an uploaded backup file' {
        $null = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body @($script:DlpRow) -HeaderRoles 'admin') -TriggerMetadata $null
        $script:Entities.Count | Should -Be 1
        $script:Entities[0].JSON | Should -BeExactly $script:Json
        $script:Entities[0].Keys | Should -Not -Contain 'CompleteSnapshotHash'
    }

    It 'keeps the mark on a template restored from one of this CIPP''s stored backups' {
        $Stored = @($script:DlpRow) | ConvertTo-Json -Compress
        Mock Get-CIPPBackup { [pscustomobject]@{ Backup = $Stored } }
        $null = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body ([pscustomobject]@{ BackupName = 'CippBackup_x' }) -HeaderRoles 'admin') -TriggerMetadata $null
        $script:Entities.Count | Should -Be 1
        $script:Entities[0].JSON | Should -BeExactly $script:Json
        $script:Entities[0].CompleteSnapshotHash | Should -BeExactly $script:Hash
    }
}

Describe 'Invoke-ExecRestoreBackup gzipped backups' {
    BeforeEach {
        $script:Entities = [System.Collections.Generic.List[object]]::new()
        Mock Get-CippTable { @{ TableName = $tablename } }
        Mock Add-CIPPAzDataTableEntity { $script:Entities.Add($Entity) }
        Mock Get-CippRequestAllowedPermissions { , @('CIPP.AppSettings.ReadWrite') }
        Mock Test-CIPPAccess { @('AllTenants') }
        Mock Write-LogMessage {}
        $script:Large = 'x' * 200000
        Mock Get-CIPPBackup { [pscustomobject]@{ RowKey = 'CIPPBackup_2026-12-15-0100'; BlobResourcePath = 'cipp-backups/CIPPBackup_2026-12-15-0100.ndjson.gz'; BackupIsBlobLink = $true } }
        Mock Read-CIPPBackupBlob {
            [pscustomobject]@{ PartitionKey = 'contoso.com'; RowKey = 'BEC-1'; Results = $script:Large; table = 'BecResults' }
            [pscustomobject]@{ PartitionKey = 'd'; RowKey = 'one'; table = 'Domains' }
        }
    }

    It 'streams the rows from the blob and writes a large row whole, for the writer to split' {
        $Response = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body ([pscustomobject]@{ BackupName = 'CippBackup_2026-12-15-0100' }) -HeaderRoles 'admin') -TriggerMetadata $null
        Should -Invoke Read-CIPPBackupBlob -Times 1 -Exactly -ParameterFilter { $Resource -eq 'cipp-backups/CIPPBackup_2026-12-15-0100.ndjson.gz' }
        $Response.Body.Results | Should -Match 'Successfully restored 2 rows'
        $script:Entities[0].Results.Length | Should -Be 200000
        $script:Entities[0].Keys | Should -Not -Contain 'table'
    }

    It 'applies the selection to the streamed rows' {
        $Body = [pscustomobject]@{ BackupName = 'CippBackup_2026-12-15-0100'; SelectedTypes = @('Domains'); SelectedItems = @() }
        $null = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body $Body -HeaderRoles 'admin') -TriggerMetadata $null
        @($script:Entities.RowKey) | Should -Be @('one')
    }

    It 'restores a chunk of rows posted from an uploaded file the same way' {
        $Rows = @([pscustomobject]@{ table = 'BecResults'; PartitionKey = 'contoso.com'; RowKey = 'BEC-2'; Results = $script:Large })
        $Response = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body $Rows -HeaderRoles 'admin') -TriggerMetadata $null
        $Response.Body.Results | Should -Match 'Successfully restored 1 rows'
        Should -Invoke Read-CIPPBackupBlob -Times 0 -Exactly
    }

    It 'reports a missing backup as not found' {
        Mock Get-CIPPBackup { }
        $Response = Invoke-ExecRestoreBackup -Request (New-TestRequest -Body ([pscustomobject]@{ BackupName = 'CippBackup_gone' }) -HeaderRoles 'admin') -TriggerMetadata $null
        $Response.StatusCode | Should -Be 404
    }
}
