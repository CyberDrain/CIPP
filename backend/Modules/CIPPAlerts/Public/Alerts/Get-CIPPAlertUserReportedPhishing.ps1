function Get-CIPPAlertUserReportedPhishing {
    <#
    .FUNCTIONALITY
        Entrypoint
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [Alias('input')]
        $InputValue,
        $TenantFilter
    )

    try {
        [int]$HoursBack = if ($InputValue.HoursBack) { [int]$InputValue.HoursBack } else { 24 }
        $Now = (Get-Date).ToUniversalTime()

        # A report can take up to two hours to appear in the audit log
        $Search = Search-CIPPBecAuditLog -TenantFilter $TenantFilter -StartDate $Now.AddHours(-$HoursBack - 2) -EndDate $Now -RecordType 'MailSubmission' -Operations 'UserSubmission', 'CustomSubmission', 'AttackSimUserSubmission'
        if (-not $Search.Complete) { throw "The audit log search did not finish: $($Search.Cap)" }

        # A reported phishing simulation is logged under both operations with the same SubmissionId
        $Seen = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($Record in $Search.Records) {
            if (-not $Record.AuditData) { throw 'A report in the audit log could not be read.' }
            if ($Record.Operation -eq 'AttackSimUserSubmission') { $null = $Seen.Add([string]($Record.AuditData.SubmissionId ?? $Record.AuditData.Id)) }
        }

        if ($Search.Records) {
            $CippConfigTable = Get-CippTable -tablename Config
            $CippConfig = Get-CIPPAzDataTableEntity @CippConfigTable -Filter "PartitionKey eq 'InstanceProperties' and RowKey eq 'CIPPURL'"
            $CIPPUrl = 'https://{0}' -f $CippConfig.Value
        }

        $AlertData = foreach ($Record in $Search.Records) {
            $Submission = $Record.AuditData
            $Id = [string]($Submission.SubmissionId ?? $Submission.Id)
            # SubmissionType 0 is junk and 3 is not junk
            if ($Submission.SubmissionType -in 0, 3 -or -not $Seen.Add($Id)) { continue }

            [PSCustomObject]@{
                Id                  = $Id
                ReportedBy          = $Submission.UserId
                ReportedAt          = '{0:yyyy-MM-ddTHH:mm:ssZ}' -f $Submission.CreationTime
                ResultCategory      = $Submission.RescanResult.RescanVerdict
                UserReportedViewUrl = "$CIPPUrl/email/administration/quarantine/user-reported?tenantFilter=$TenantFilter"
                Tenant              = $TenantFilter
            }
        }
        Write-AlertTrace -cmdletName $MyInvocation.MyCommand -tenantFilter $TenantFilter -data $AlertData
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-AlertMessage -message "User-reported phishing alert failed for $($TenantFilter): $($ErrorMessage.NormalizedError)" -tenant $TenantFilter -LogData $ErrorMessage
    }
}
