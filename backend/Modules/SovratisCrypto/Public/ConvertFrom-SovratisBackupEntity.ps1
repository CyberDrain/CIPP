function ConvertFrom-SovratisBackupEntity {
    <#
    .SYNOPSIS
        Restore-side hook: turns a row read from a backup into the clear entity Add-CIPPAzDataTableEntity expects.
    .DESCRIPTION
        CIPP backups carry the envelopes of protected properties, never their clear values (New-CIPPBackup protects the
        rows again, and backups made before that copied the stored envelopes). The restore writes through
        Add-CIPPAzDataTableEntity, which encrypts, so an envelope must be opened first or it would be encrypted twice.

          - table not in the policy, or encryption not enforced: the row passes through untouched
          - no protected property holds an envelope (a file with clear values): passes through, the write encrypts it
          - otherwise the row goes through Unprotect-SovratisEntity. A row that cannot be decrypted (moved, modified,
            wrong key) is dropped with a non-terminating error and nothing is emitted
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Table,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Entity
    )
    $Policy = (Get-SovratisEncryptionPolicy)[$Table]
    if (-not $Policy -or (Get-SovratisEncryptionMode) -ne 'Enforce') { return $Entity }
    foreach ($Property in $Policy.Properties) {
        $Value = $Entity[$Property]
        if ($Value -is [string] -and (Invoke-SovratisEncryption -Operation IsEnvelope -Data $Value)) {
            return (Unprotect-SovratisEntity -Table $Table -Entity $Entity)
        }
    }
    return $Entity
}
