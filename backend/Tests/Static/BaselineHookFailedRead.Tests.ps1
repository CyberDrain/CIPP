# A prepare hook that catches a failed read must say why it cannot grade. A bare @{ Current = $null } means
# "nothing exists yet", so the engine runs the executor and records a change that never happened.

BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $Hooks = @(Get-ChildItem -Path (Join-Path $BackendRoot 'Modules/CIPPBaselines/Public/PrepareHooks') -Filter '*.ps1' -File)
    if ($Hooks.Count -lt 100) { throw "Expected the prepare hook source set to be present; found $($Hooks.Count) files" }

    $IsBareNull = {
        param($Hash)
        $Keys = @(foreach ($Pair in $Hash.KeyValuePairs) { "$($Pair.Item1)" })
        $Current = foreach ($Pair in $Hash.KeyValuePairs) { if ("$($Pair.Item1)" -eq 'Current') { $Pair.Item2.Extent.Text } }
        $Current -eq '$null' -and $Keys -notcontains 'NoDataReason' -and $Keys -notcontains 'ConfigError'
    }
    $script:Asts = foreach ($File in $Hooks) { [pscustomobject]@{ Name = $File.Name; Ast = [System.Management.Automation.Language.Parser]::ParseFile($File.FullName, [ref]$null, [ref]$null) } }

    $script:Offenders = foreach ($Hook in $script:Asts) {
        foreach ($Catch in $Hook.Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.CatchClauseAst] }, $true)) {
            foreach ($Hash in $Catch.Body.FindAll({ $args[0] -is [System.Management.Automation.Language.HashtableAst] }, $true)) {
                if (& $IsBareNull $Hash) { '{0}:{1}' -f $Hook.Name, $Hash.Extent.StartLineNumber }
            }
        }
    }

    # After a try whose catch already reports the failure, "the call returned nothing" cannot mean "nothing exists".
    $script:EmptyAnswers = foreach ($Hook in $script:Asts) {
        foreach ($Assignment in $Hook.Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.AssignmentStatementAst] -and $args[0].Left -is [System.Management.Automation.Language.VariableExpressionAst] }, $true)) {
            $Try = $Assignment.Right.Find({ $args[0] -is [System.Management.Automation.Language.TryStatementAst] }, $true)
            if (-not $Try -or -not @($Try.CatchClauses).Where({ $_.Body.Find({ $args[0] -is [System.Management.Automation.Language.ReturnStatementAst] }, $true) })) { continue }
            $Name = $Assignment.Left.VariablePath.UserPath
            foreach ($If in $Hook.Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.IfStatementAst] -and $args[0].Extent.StartOffset -gt $Assignment.Extent.EndOffset }, $true)) {
                foreach ($Clause in $If.Clauses) {
                    if (-not $Clause.Item1.Find({ $args[0] -is [System.Management.Automation.Language.VariableExpressionAst] -and $args[0].VariablePath.UserPath -eq $Name }, $true)) { continue }
                    foreach ($Hash in $Clause.Item2.FindAll({ $args[0] -is [System.Management.Automation.Language.HashtableAst] }, $true)) {
                        if (& $IsBareNull $Hash) { '{0}:{1}' -f $Hook.Name, $Hash.Extent.StartLineNumber }
                    }
                }
            }
        }
    }
}

Describe 'Prepare hooks report a failed read' {
    It 'never turn a caught failure into a bare Current = $null' {
        @($script:Offenders) | Should -BeNullOrEmpty -Because 'a bare null reads as create-if-missing; return NoDataReason so the run records an Error'
    }

    It 'never answer an empty result after a reported failure with a bare Current = $null' {
        @($script:EmptyAnswers) | Should -BeNullOrEmpty -Because 'a call that returned nothing could not be compared; return NoDataReason so the run records an Error'
    }
}
