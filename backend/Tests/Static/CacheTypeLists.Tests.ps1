# The cache pickers read the frontend list, so a type that is only added to the backend cannot be synced from there.

Describe 'CIPPDB cache type lists' {
    BeforeAll {
        $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath)))
        $script:Backend = Get-Content (Join-Path $RepoRoot 'backend/Config/CIPPDBCacheTypes.json') -Raw | ConvertFrom-Json
        $script:Frontend = Get-Content (Join-Path $RepoRoot 'frontend/src/data/CIPPDBCacheTypes.json') -Raw | ConvertFrom-Json
    }

    It 'offers every backend type that has a sync of its own, except the one with user content' {
        # collectedBy: rows another collector writes along the way
        $Missing = $Backend.Where({ -not $_.collectedBy -and $_.type -notin $Frontend.type }).type
        # OneDriveRootShortcuts holds the names of shortcuts in users' own OneDrive, so it is not offered
        $Missing | Should -Be 'OneDriveRootShortcuts'
    }

    It 'lists each type once' {
        ($Frontend.type | Group-Object).Where({ $_.Count -gt 1 }).Name | Should -BeNullOrEmpty
    }
}
