function New-CippSandboxInitialSessionState {
    <#
    .SYNOPSIS
        Builds the ConstrainedLanguage InitialSessionState used to run custom tests.

    .DESCRIPTION
        - LanguageMode = ConstrainedLanguage. This is what actually contains user scripts:
          it blocks New-Object on arbitrary types and all .NET method/reflection access,
          which the previous AST allowlist could not.
        - Command allowlist: only the cmdlets in Get-CippCustomScriptAllowedCommand (and their
          aliases) exist in the session. No providers, external programs or module auto-loading.
        - Get-CIPPTestData is added as a CLM-safe proxy that serves only the host-injected,
          tenant-locked cache data ($CIPPSandboxData). It is Constant so a test cannot shadow
          it to feed bogus data to a later test in the same suite.

        The ISS is a reusable template; callers create a fresh runspace from it per execution.
    #>
    [CmdletBinding()]
    param()

    $Allowed = Get-CippCustomScriptAllowedCommand

    $InitialSessionState = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    $InitialSessionState.LanguageMode = [System.Management.Automation.PSLanguageMode]::ConstrainedLanguage

    $Keep = @($InitialSessionState.Commands | Where-Object {
            ($_ -is [System.Management.Automation.Runspaces.SessionStateCmdletEntry] -and $_.Name -in $Allowed) -or
            ($_ -is [System.Management.Automation.Runspaces.SessionStateAliasEntry] -and $_.Definition -in $Allowed)
        })
    $InitialSessionState.Commands.Clear()
    foreach ($Entry in $Keep) { $InitialSessionState.Commands.Add($Entry) }

    # No providers: no file or Env: access, and native programs cannot start.
    $InitialSessionState.Providers.Clear()
    $InitialSessionState.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new('PSModuleAutoLoadingPreference', 'None', ''))

    # Default parameter values could add -Parallel to a call the validator has already passed.
    $InitialSessionState.Variables.Remove('PSDefaultParameterValues', $null)
    $InitialSessionState.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new('PSDefaultParameterValues', $null, '', [System.Management.Automation.ScopedItemOptions]'Constant, AllScope'))

    # ConstrainedLanguage trusts [xml], whose Load and Save reach files and URLs directly.
    $XmlType = [System.Management.Automation.Runspaces.TypeData]::new('System.Xml.XmlDocument')
    # Created from text so the script cannot reach this module through the method's script block.
    $XmlBlocked = [scriptblock]::Create("throw 'Loading and saving XML documents is not allowed in custom tests.'")
    foreach ($Method in 'Load', 'Save') {
        $XmlType.Members.Add($Method, [System.Management.Automation.Runspaces.ScriptMethodData]::new($Method, $XmlBlocked))
    }
    $InitialSessionState.Types.Add([System.Management.Automation.Runspaces.SessionStateTypeEntry]::new($XmlType, $false))

    # CLM-safe data proxy. No script-level .NET — indexes the injected hashtable only.
    $ProxyBody = @'
param([string]$TenantFilter, [string]$Type, [string[]]$Fields)
$Key = if ($Fields) { '{0}|{1}' -f $Type, ($Fields -join ',') } elseif ($Type) { $Type } else { '' }
if ($CIPPSandboxData -and $CIPPSandboxData.ContainsKey($Key)) {
    return $CIPPSandboxData[$Key]
}
return @()
'@

    $ProxyEntry = [System.Management.Automation.Runspaces.SessionStateFunctionEntry]::new(
        'Get-CIPPTestData',
        $ProxyBody,
        [System.Management.Automation.ScopedItemOptions]::Constant,
        $null
    )
    $ProxyEntry.Visibility = [System.Management.Automation.SessionStateEntryVisibility]::Public
    $InitialSessionState.Commands.Add($ProxyEntry)

    return $InitialSessionState
}
