function Get-CIPPTokenPrewarm {
    <#
    .SYNOPSIS
        Gets a Graph, Exchange and SharePoint token for a tenant and returns which services CIPP can use
    .DESCRIPTION
        A service is $false only when its token fails with an error an admin has to fix in the tenant: the
        CIPP app is missing or not consented, the service's principal is missing or disabled, or Conditional
        Access blocks it. Any other failure leaves it $true so callers still try. When Graph fails the other services are not asked.
        The result is kept on the tenant's row and logged only when it changes.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$TenantFilter)

    $Access = @{ Graph = $true; Exchange = $true; SharePoint = $true }
    $Failures = [System.Collections.Generic.List[string]]::new()
    $Details = [System.Collections.Generic.List[string]]::new()

    foreach ($Service in 'Graph', 'Exchange', 'SharePoint') {
        try {
            switch ($Service) {
                'Graph' { $null = Get-GraphToken -tenantid $TenantFilter }
                'Exchange' { $null = Get-GraphToken -tenantid $TenantFilter -scope 'https://outlook.office365.com/.default' }
                'SharePoint' {
                    $AdminUrl = (Get-SharePointAdminLink -Public $false -TenantFilter $TenantFilter).AdminUrl
                    $null = Get-GraphToken -tenantid $TenantFilter -scope "$AdminUrl/.default" -AsApp $true -UseCertificate
                }
            }
        } catch {
            if ($_.Exception.Message -match 'AADSTS(7000229|65001|700016|50020|90002|500011|500014|53003)\b') {
                $Access[$Service] = $false
                $Failures.Add("$Service $($Matches[0])")
                $Details.Add("${Service}: $($_.Exception.Message)")
            }
        }
        if (-not $Access.Graph) {
            $Access.Exchange = $false
            $Access.SharePoint = $false
            break
        }
    }

    # Codes only: the full message carries a trace id and timestamp that differ on every attempt.
    $State = $Failures -join ', '
    try {
        $Table = Get-CIPPTable -TableName Tenants
        $SafeTenant = ConvertTo-CIPPODataFilterValue -Value $TenantFilter -Type String
        $Row = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'Tenants' and (defaultDomainName eq '$SafeTenant' or customerId eq '$SafeTenant')" -Property PartitionKey, RowKey, TokenAccessError
        if ($Row.RowKey -and "$($Row.TokenAccessError)" -ne $State) {
            Update-AzDataTableEntity -Force @Table -Entity @{ PartitionKey = 'Tenants'; RowKey = $Row.RowKey; TokenAccessError = $State }
            if ($State) {
                Write-LogMessage -API 'Access Check' -tenant $TenantFilter -message "CIPP cannot get a token for this tenant ($State). Work that needs these services is skipped until CIPP's access is fixed." -sev Warning -LogData @($Details)
            } else {
                Write-LogMessage -API 'Access Check' -tenant $TenantFilter -message "CIPP can get tokens for this tenant again (was: $($Row.TokenAccessError))." -sev Info
            }
        }
    } catch {
        Write-Information "Could not record token access for ${TenantFilter}: $($_.Exception.Message)"
    }

    return $Access
}
