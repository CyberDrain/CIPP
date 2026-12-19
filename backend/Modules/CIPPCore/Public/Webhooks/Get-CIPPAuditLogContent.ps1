function Get-CIPPAuditLogContent {
    <#
    .SYNOPSIS
        Downloads Office 365 Management Activity content, several files at a time.
    .DESCRIPTION
        Returns one @{ Records; Error } per content uri, in input order. A file that fails does not stop the others.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string[]]$ContentUri,
        [Parameter(Mandatory = $true)][string]$TenantFilter,
        [int]$MaxConcurrency = 8
    )

    $Token = Get-GraphToken -tenantid $TenantFilter -scope 'https://manage.office.com/.default'
    $Headers = [System.Collections.Generic.Dictionary[string, string]]::new()
    $Headers['Authorization'] = [string]$Token.Authorization
    $Headers['User-Agent'] = Get-CippUserAgent

    # in groups, so only one group's raw responses are held at a time
    $GroupSize = $MaxConcurrency * 4
    for ($Offset = 0; $Offset -lt $ContentUri.Count; $Offset += $GroupSize) {
        $Requests = [System.Collections.Generic.List[CIPP.CIPPConcurrentRequest]]::new()
        foreach ($Uri in $ContentUri[$Offset..([Math]::Min($Offset + $GroupSize, $ContentUri.Count) - 1)]) {
            $Request = [CIPP.CIPPConcurrentRequest]::new()
            $Request.Uri = $Uri
            $Request.Headers = $Headers
            $Requests.Add($Request)
        }
        foreach ($Sent in [CIPP.CIPPRestClient]::SendConcurrent($Requests, $MaxConcurrency, 3, ($PSCmdlet.PipelineStopToken ?? $global:CraftPipelineStopToken))) {
            if ($Sent.IsSuccess) {
                try {
                    @{ Records = @([CIPP.CippJson]::ConvertFromResponse($Sent.Result)); Error = $null }
                } catch {
                    @{ Records = @(); Error = "Could not read the downloaded log: $($_.Exception.Message)" }
                }
            } else {
                @{ Records = @(); Error = $Sent.Error ?? ('HTTP {0}: {1}' -f $Sent.StatusCode, $(if ($Sent.Result.HasContent) { $Sent.Result.Content })) }
            }
        }
    }
}
