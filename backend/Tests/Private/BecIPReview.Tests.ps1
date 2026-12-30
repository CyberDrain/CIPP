BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext { [int]$StatusCode; [object]$Body }
    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    function New-GraphBulkRequest { param($Requests, $tenantid, $asapp, $Version, $NoPaginateIds) }
    function Get-CIPPBecReport { param($TenantFilter, $CaseId, [switch]$IncludeResults) }
    function Set-CIPPBecReport { param($TenantFilter, $CaseId, $Properties, $Results) }
    function Get-CIPPBecMailActivity { param($TenantFilter, $UserPrincipalName, $StartDate, $EndDate, $Heuristics, $Anchor) }
    function Invoke-CIPPBecIPAnalysis { param($TenantFilter, $UserId, $UserPrincipalName, $Results, $Heuristics, $WindowStart, $UsageLocation, $Anchor, $Baseline, $KnownPeers, $Overrides, $ExtraPeers, $TechnicianIPs) }
    function Get-CIPPBecAttackerActivity { param($TenantFilter, $UserPrincipalName, $StartDate, $EndDate, $Heuristics, $Verdicts, $SignIns, $NonInteractiveSignIns, $MailRecords, $SharingChanges, $KnownSubjects, $Anchor) }
    function Get-CIPPBecDelegatedAccess { param($TenantFilter, $UserPrincipalName, $UserDisplayName, $PermissionChanges, $MailActivity, $AttackerMail) }
    function Get-CIPPBecBlastRadius { param($TenantFilter, $UserId, $UserPrincipalName, $Verdicts, $Peers, $StartDate, $EndDate, $Heuristics, $Anchor) }
    function Start-CIPPBecIPReviewJob { param($TenantFilter, $CaseId, $Overrides, $CorrelateUserIds, $UserPrincipalName, $Headers) }
    function New-CIPPAsyncDeployment { param($JobId, $Names, $StepTitles, $Source, $TaskId, $TenantFilter) }
    function Set-CIPPAsyncDeploymentStep { param($JobId, $Name, $StepIndex, $StepStatus, $Message) }
    function Set-CIPPAsyncDeploymentStatus { param($JobId, $Name, $Status, $Logs) }
    function Get-CIPPTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAzDataTableEntity { param($Filter, $Property, $TableName) }
    function Get-CIPPTenantLookup { @{} }
    function Get-CIPPPartnerUserLookup { @{} }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $sev, $LogData) }
    function Get-NormalizedError { param($message) $message }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = [string]$Exception.Exception.Message } }
    $env:CIPPRootPath = $RepoRoot
    foreach ($File in @('ConvertTo-CIPPODataFilterValue.ps1', 'Authentication/ConvertTo-CIPPIPRange.ps1', 'BEC/ConvertTo-CIPPBecHostAddress.ps1', 'BEC/New-CIPPBecCollectorResult.ps1', 'BEC/Get-CIPPBecHeuristics.ps1', 'BEC/Get-CIPPBecErrorInfo.ps1', 'BEC/Get-CIPPBecScore.ps1', 'BEC/Get-CIPPBecAnalysisWindow.ps1', 'BEC/Set-CIPPBecIPVerdictStamp.ps1', 'BEC/Get-CIPPBecCorrelatedUserPeers.ps1', 'BEC/Find-CIPPBecApprovedTravel.ps1', 'AuditLogs/Resolve-CIPPAuditActor.ps1', 'BEC/Invoke-CIPPBecIPReview.ps1')) {
        . (Join-Path $RepoRoot "Modules/CIPPCore/Public/$File")
    }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/AsyncDeployment/Test-CIPPAsyncDeploymentOwner.ps1')
    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-ExecBECIPReview.ps1' | Select-Object -First 1).FullName

    function New-Request { param($Body) [pscustomobject]@{ Params = [pscustomobject]@{ CIPPEndpoint = 'ExecBECIPReview' }; Headers = $null; Query = $null; Body = [pscustomobject]$Body } }
    function New-Case {
        [pscustomobject]@{
            UserId = 'u1'; UserPrincipalName = 'victim@contoso.com'; DisplayName = 'Victim'; Status = 'Completed'
            Results = [pscustomobject]@{
                ExtractedAt        = '2026-09-23T00:00:00Z'
                AnalysisWindowDays = 7
                LocationAnalysis   = [pscustomobject]@{ UsageLocation = 'AU' }
                SuspectUserSignIns = @([pscustomobject]@{ IPAddress = '198.51.100.7' }, [pscustomobject]@{ IPAddress = '203.0.113.10' })
                IPBaseline         = [pscustomobject]@{ Successful = 40 }
                IPPeers            = @([pscustomobject]@{ IP = '198.51.100.7'; OtherUsersBefore = 0 })
                IPVerdicts         = @([pscustomobject]@{ IP = '198.51.100.7'; Verdict = 'Unknown' })
                IPReviewHistory    = @([pscustomobject]@{ At = 'earlier'; By = 'someone' })
                Completeness       = [pscustomobject]@{ SignIns = [pscustomobject]@{ Complete = $true } }
                MailboxPermissionChanges = @()
                SharingChanges     = @()
            }
        }
    }
}

AfterAll { $env:CIPPRootPath = $null }

Describe 'Get-CIPPBecCorrelatedUserPeers' {
    It 'keeps only the addresses of the case, split into before and only in the window' {
        Mock New-GraphBulkRequest {
            @(
                [pscustomobject]@{ id = 'i0'; status = 200; body = [pscustomobject]@{ value = @(
                            [pscustomobject]@{ ipAddress = '203.0.113.10'; userPrincipalName = 'colleague@contoso.com'; createdDateTime = '2026-09-01T00:00:00Z' }
                            [pscustomobject]@{ ipAddress = '192.0.2.99'; userPrincipalName = 'colleague@contoso.com'; createdDateTime = '2026-09-01T00:00:00Z' }
                        ) } }
                [pscustomobject]@{ id = 'n0'; status = 200; body = [pscustomobject]@{ value = @([pscustomobject]@{ ipAddress = '198.51.100.7'; userPrincipalName = 'colleague@contoso.com'; createdDateTime = '2026-09-20T00:00:00Z' }) } }
            )
        }
        $Peers = Get-CIPPBecCorrelatedUserPeers -TenantFilter 'contoso.com' -UserIds @('11111111-1111-1111-1111-111111111111') -IPs @('203.0.113.10', '198.51.100.7') -StartDate '2026-08-15' -WindowStart '2026-09-16'
        $Peers.ContainsKey('192.0.2.99') | Should -BeFalse
        $Peers['203.0.113.10'].OtherUsersBefore | Should -Be 1
        $Peers['198.51.100.7'].OtherUsersInWindowOnly | Should -Be 1
    }
}

Describe 'Invoke-CIPPBecIPReview' {
    BeforeEach {
        Mock Get-CIPPBecReport { New-Case }
        Mock Set-CIPPBecReport { $script:Saved = @{ Results = $Results; Properties = $Properties } }
        Mock Get-CIPPBecMailActivity { $R = New-CIPPBecCollectorResult -Data @([pscustomobject]@{ Operation = 'MailItemsAccessed'; ClientIP = '198.51.100.7'; Count = 4 }); $R | Add-Member -NotePropertyName Summary -NotePropertyValue ([pscustomobject]@{ Records = 4 }) -Force; $R | Add-Member -NotePropertyName Records -NotePropertyValue @([pscustomobject]@{ AuditData = [pscustomobject]@{ Operation = 'MailItemsAccessed' } }) -Force; $R }
        Mock Invoke-CIPPBecIPAnalysis {
            $script:AnalysisArgs = @{ Overrides = $Overrides; Baseline = $Baseline; KnownPeers = $KnownPeers; ExtraPeers = $ExtraPeers; WindowStart = $WindowStart; TechnicianIPs = $TechnicianIPs }
            [pscustomobject]@{
                Baseline = New-CIPPBecCollectorResult -Data $Baseline; Guidance = New-CIPPBecCollectorResult -Data @(); PeersResult = New-CIPPBecCollectorResult -Data @()
                Peers = @{}; Geo = @{}; Events = @()
                Verdicts = @([pscustomobject]@{ IP = '198.51.100.7'; Verdict = 'Compromised'; SuccessfulSignIns = 1; Activities = 4 })
            }
        }
        Mock Get-CIPPBecAttackerActivity {
            $script:AttackerArgs = @{ MailRecords = $MailRecords; Verdicts = $Verdicts }
            $Mail = New-CIPPBecCollectorResult -Data @([pscustomobject]@{ Operation = 'MailItemsAccessed'; IPVerdict = 'Compromised'; MailboxOwner = 'victim@contoso.com' })
            $Mail | Add-Member -NotePropertyName Summary -NotePropertyValue ([pscustomobject]@{ MessagesOpened = 1 }) -Force
            $Forms = New-CIPPBecCollectorResult -Data @(); $Forms | Add-Member -NotePropertyName Summary -NotePropertyValue $null -Force
            [pscustomobject]@{ Mail = $Mail; Files = (New-CIPPBecCollectorResult -Data @()); LinkUsage = (New-CIPPBecCollectorResult -Data @()); Forms = $Forms }
        }
        Mock Get-CIPPBecDelegatedAccess { New-CIPPBecCollectorResult -Data @() }
        Mock Get-CIPPBecBlastRadius { $script:BlastVerdicts = $Verdicts; New-CIPPBecCollectorResult -Data @([pscustomobject]@{ UserPrincipalName = 'cfo@contoso.com'; Reached = $true }) }
        Mock New-GraphBulkRequest { @() }
        $script:Steps = [System.Collections.Generic.List[object]]::new()
        Mock Set-CIPPAsyncDeploymentStep { $script:Steps.Add(@{ Index = $StepIndex; Status = $StepStatus; Message = $Message }) }
        Mock Set-CIPPAsyncDeploymentStatus { $script:FinalStatus = $Status }
        Mock New-CIPPAsyncDeployment { $JobId }
        Mock Write-LogMessage { }
    }

    It 're-judges with the overrides, the stored baseline and peers, and replaces only the address-dependent sections' {
        $Headers = @{ 'x-ms-client-principal' = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{"userDetails":"tech@msp.com"}')); 'x-forwarded-for' = '192.0.2.77:51000, 10.0.0.1' }
        $Message = Invoke-CIPPBecIPReview -TenantFilter 'contoso.com' -CaseId 'BEC-1' -Overrides @([pscustomobject]@{ IP = '198.51.100.0/24'; Verdict = 'Compromised'; Note = 'AiTM proxy' }, [pscustomobject]@{ IP = '203.0.113.10'; Verdict = 'Auto' }) -DeploymentId 'job-1' -Headers $Headers
        $Message | Should -Match 'threat level'
        @($script:AnalysisArgs.Overrides).Count | Should -Be 1 -Because 'Auto means no override'
        $script:AnalysisArgs.Overrides[0].Range | Should -Be '198.51.100.0/24'
        $script:AnalysisArgs.Baseline.Successful | Should -Be 40
        $script:AnalysisArgs.KnownPeers[0].IP | Should -Be '198.51.100.7'
        ([datetime]$script:AnalysisArgs.WindowStart).ToUniversalTime().ToString('yyyy-MM-dd') | Should -Be '2026-09-16' -Because 'the case keeps its original window'
        @($script:AttackerArgs.MailRecords).Count | Should -Be 1 -Because 'the fresh mailbox records feed the detail pass'
        $R = $script:Saved.Results
        $R.IPVerdicts[0].Verdict | Should -Be 'Compromised'
        $R.IPOverrides[0].Note | Should -Be 'AiTM proxy'
        $script:BlastVerdicts[0].Verdict | Should -Be 'Compromised' -Because 'the blast radius follows the re-judged verdicts'
        $R.BlastRadius[0].UserPrincipalName | Should -Be 'cfo@contoso.com'
        $R.SuspectUserSignIns[0].IPVerdict | Should -Be 'Compromised'
        $R.IPReviewHistory.Count | Should -Be 2
        $R.IPReviewHistory[-1].By | Should -Be 'tech@msp.com'
        # the reviewer's address (first x-forwarded-for hop, port stripped) joins the case's technicians
        $script:AnalysisArgs.TechnicianIPs[0].IP | Should -Be '192.0.2.77'
        $script:AnalysisArgs.TechnicianIPs[0].By | Should -Be 'tech@msp.com'
        $R.IPTechnicians[0].IP | Should -Be '192.0.2.77'
        $R.Completeness.SignIns.Complete | Should -BeTrue -Because 'sections the review does not touch keep their markers'
        $R.Completeness.AttackerMailActivity.Complete | Should -BeTrue
        $script:Saved.Properties.Level | Should -Not -BeNullOrEmpty
        $script:Saved.Properties.LastIPReviewAt | Should -Not -BeNullOrEmpty
        @($script:Steps | Where-Object Status -EQ 'succeeded').Index | Should -Be @(0..5)
        $script:FinalStatus | Should -Be 'succeeded'
    }

    It 'puts the actor and location back on the re-read mailbox activity, so foreign access still scores' {
        Mock Get-CIPPBecReport {
            $Case = New-Case
            $Case.Results | Add-Member -NotePropertyName TravelWindows -NotePropertyValue @([pscustomobject]@{ PolicyName = 'Trip'; Countries = @('NZ'); Start = '2026-09-17T00:00:00Z'; End = '2026-09-18T00:00:00Z' })
            $Case
        }
        Mock Get-CIPPBecMailActivity {
            $Row = { param($IP, $Actor) [pscustomobject]@{ Operation = 'MailItemsAccessed'; ClientIP = $IP; Actor = $Actor; Count = 1; FirstSeen = '2026-09-17T10:00:00Z' } }
            $R = New-CIPPBecCollectorResult -Data @((& $Row '198.51.100.7' 'victim@contoso.com'), (& $Row '203.0.113.10' 'user_0123456789abcdef0123456789abcdef@contoso.onmicrosoft.com'), (& $Row '192.0.2.5' 'victim@contoso.com'), (& $Row '' 'victim@contoso.com'))
            $R | Add-Member -NotePropertyMembers @{ Summary = [pscustomobject]@{ Records = 4 }; Records = @() } -Force
            $R
        }
        Mock Invoke-CIPPBecIPAnalysis {
            $script:KindsJudged = @($Results.MailActivity.ActorKind)
            $Result = New-CIPPBecCollectorResult -Data @()
            [pscustomobject]@{
                Baseline = $Result; Guidance = $Result; PeersResult = $Result; Peers = @{}; Verdicts = @()
                Geo = @{ '198.51.100.7' = @{ CountryOrRegion = 'NL'; City = 'Rotterdam' }; '203.0.113.10' = @{ CountryOrRegion = 'AU'; City = 'Perth' }; '192.0.2.5' = @{ CountryOrRegion = 'NZ'; City = 'Napier' } }
            }
        }
        $null = Invoke-CIPPBecIPReview -TenantFilter 'contoso.com' -CaseId 'BEC-1'
        $Rows = $script:Saved.Results.MailActivity
        $Rows.Country | Should -Be @('NL', 'AU', 'NZ', $null)
        $Rows[0].City | Should -Be 'Rotterdam'
        $Rows.ForeignLocation | Should -Be @($true, $false, $false, $null) -Because 'NZ is covered by an approved trip and an unknown place is not foreign'
        $script:KindsJudged | Should -Be @('User', 'Partner', 'User', 'User') -Because 'the verdicts weigh who acted'
        ($script:Saved.Results.Score.Breakdown | Where-Object Signal -EQ 'SuspiciousMailActivity').Count | Should -Be 1
    }

    It 'reviews a case over its exact stored window, not ExtractedAt minus whole days' {
        Mock Get-CIPPBecReport { $Case = New-Case; $Case.Results | Add-Member -NotePropertyMembers @{ AnalysisWindowDays = 1; AnalysisWindowKind = 'Hours'; AnalysisWindowStart = '2026-09-22T20:00:00Z'; AnalysisWindowEnd = '2026-09-22T23:59:00Z' } -Force; $Case }
        $null = Invoke-CIPPBecIPReview -TenantFilter 'contoso.com' -CaseId 'BEC-1'
        ([datetime]$script:AnalysisArgs.WindowStart).ToUniversalTime().ToString('o') | Should -Be '2026-09-22T20:00:00.0000000Z'
        Should -Invoke Get-CIPPBecMailActivity -ParameterFilter { $StartDate.ToUniversalTime().ToString('o') -eq '2026-09-22T20:00:00.0000000Z' -and $EndDate.ToUniversalTime().ToString('o') -eq '2026-09-22T23:59:00.0000000Z' }
    }

    It 'correlates chosen accounts across the addresses of the case' {
        Mock Get-CIPPBecCorrelatedUserPeers { $script:CorrelateArgs = @{ UserIds = $UserIds; IPs = $IPs }; @{ '198.51.100.7' = [pscustomobject]@{ IP = '198.51.100.7'; OtherUsersBefore = 3 } } }
        $null = Invoke-CIPPBecIPReview -TenantFilter 'contoso.com' -CaseId 'BEC-1' -CorrelateUserIds @('c1', 'c2')
        @($script:CorrelateArgs.UserIds) | Should -Be @('c1', 'c2')
        @($script:CorrelateArgs.IPs | Sort-Object) | Should -Be @('198.51.100.7', '203.0.113.10')
        $script:AnalysisArgs.ExtraPeers['198.51.100.7'].OtherUsersBefore | Should -Be 3
    }

    It 'fails the step that broke and leaves the case untouched' {
        Mock Invoke-CIPPBecIPAnalysis { throw 'Graph 503' }
        { Invoke-CIPPBecIPReview -TenantFilter 'contoso.com' -CaseId 'BEC-1' -DeploymentId 'job-1' } | Should -Throw '*Graph 503*'
        ($script:Steps | Where-Object Status -EQ 'failed').Index | Should -Be 3
        $script:FinalStatus | Should -Be 'failed'
        Should -Invoke Set-CIPPBecReport -Times 0
    }

    Context 'when the audit log search does not finish' {
        BeforeAll {
            function New-ActivityResult {
                param([int]$Records, [string]$Cap, [string]$ErrorText)
                $Data = @(if ($Records) { [pscustomobject]@{ Operation = 'Send'; ClientIP = '198.51.100.7'; Count = $Records } })
                $Result = New-CIPPBecCollectorResult -Data $Data -Complete $false -Cap $Cap -Error $ErrorText
                $Result | Add-Member -NotePropertyMembers @{ Summary = [pscustomobject]@{ Records = $Records }; Records = @() } -Force
                $Result
            }
            function New-CaseWithMail {
                param([int]$Records)
                $Case = New-Case
                $Case.Results | Add-Member -NotePropertyMembers @{
                    MailActivity        = @(if ($Records) { [pscustomobject]@{ Operation = 'MailItemsAccessed'; ClientIP = '198.51.100.7'; Count = $Records } })
                    MailActivitySummary = [pscustomobject]@{ Records = $Records }
                }
                $Case
            }
            $script:TimedOut = 'stopped after 0 record(s) on a page error: The request timed out after 100s.'
        }

        It 'stops and keeps the collected mail activity when <Case>' -ForEach @(
            @{ Case = 'the first page times out'; Records = 0; Cap = 'stopped after 0 record(s) on a page error: The request timed out after 100s.'; ErrorText = '' }
            @{ Case = 'only the smaller of the two searches answers'; Records = 2; Cap = 'stopped after 0 record(s) on a page error: The request timed out after 100s.'; ErrorText = '' }
            @{ Case = 'the search throws'; Records = 0; Cap = ''; ErrorText = 'user activity search: The request timed out after 100s.' }
        ) {
            Mock Get-CIPPBecReport { New-CaseWithMail -Records 49 }
            Mock Get-CIPPBecMailActivity { New-ActivityResult -Records $Records -Cap $Cap -ErrorText $ErrorText }
            { Invoke-CIPPBecIPReview -TenantFilter 'contoso.com' -CaseId 'BEC-1' -DeploymentId 'job-1' } | Should -Throw '*nothing on the case was changed*timed out after 100s*'
            ($script:Steps | Where-Object Status -EQ 'failed').Index | Should -Be 2
            $script:FinalStatus | Should -Be 'failed'
            Should -Invoke Set-CIPPBecReport -Times 0 -Exactly
        }

        It 'still reviews a case that has no mail activity to lose' {
            Mock Get-CIPPBecReport { New-CaseWithMail -Records 0 }
            Mock Get-CIPPBecMailActivity { New-ActivityResult -Records 0 -Cap $script:TimedOut }
            $null = Invoke-CIPPBecIPReview -TenantFilter 'contoso.com' -CaseId 'BEC-1'
            $script:Saved.Results.Completeness.MailActivity.Complete | Should -BeFalse
        }

        It 'still reviews a busy mailbox whose search stops at its record cap' {
            Mock Get-CIPPBecReport { New-CaseWithMail -Records 50000 }
            Mock Get-CIPPBecMailActivity { New-ActivityResult -Records 49998 -Cap '10 pages of 5000 records in a 60-minute slice' }
            $null = Invoke-CIPPBecIPReview -TenantFilter 'contoso.com' -CaseId 'BEC-1'
            Should -Invoke Set-CIPPBecReport -Times 1 -Exactly
        }

        Context 'in the attacker activity searches' {
            BeforeEach {
                $script:Failing = ''
                $script:SearchCap = $script:TimedOut
                $script:SearchError = $null
                Mock Get-CIPPBecReport {
                    $Case = New-Case
                    $Case.Results | Add-Member -NotePropertyMembers @{
                        AttackerFileActivity = @([pscustomobject]@{ Operation = 'FileDownloaded'; File = 'a.docx' })
                        LinkUsage            = @([pscustomobject]@{ Operation = 'AnonymousLinkUsed'; File = 'a.docx' })
                        FormsActivity        = @([pscustomobject]@{ Operation = 'CreateForm'; FormName = 'a' })
                        FormsSummary         = [pscustomobject]@{ Forms = @([pscustomobject]@{ FormId = 'f1'; Responses = 40; Views = 60; PhishingFlagged = $true; Complete = $true }) }
                        BlastRadius          = @([pscustomobject]@{ UserPrincipalName = 'cfo@contoso.com'; Reached = $true; SuccessfulSignIns = 1; Actions = 3 })
                    }
                    $Case
                }
                Mock Get-CIPPBecAttackerActivity {
                    $Sets = @{}
                    foreach ($Name in 'Mail', 'Files', 'LinkUsage', 'Forms') {
                        $Sets[$Name] = if ($Name -eq $script:Failing) { New-CIPPBecCollectorResult -Data @() -Complete $false -Cap $script:SearchCap -Error $script:SearchError } else { New-CIPPBecCollectorResult -Data @([pscustomobject]@{ Operation = 'x' }) }
                        $Sets[$Name] | Add-Member -NotePropertyName Summary -NotePropertyValue $null
                    }
                    $Reached = $script:Failing -ne 'form responses'
                    $Sets.Forms.Summary = [pscustomobject]@{ Forms = @([pscustomobject]@{ FormId = 'f1'; FormName = 'a'; Responses = $(if ($Reached) { 40 } else { 0 }); Views = $(if ($Reached) { 60 } else { 0 }); PhishingFlagged = $Reached; Complete = $Reached }) }
                    [pscustomobject]$Sets
                }
                Mock Get-CIPPBecBlastRadius {
                    $Lost = $script:Failing -eq 'Blast'
                    New-CIPPBecCollectorResult -Data @([pscustomobject]@{ UserPrincipalName = 'cfo@contoso.com'; Reached = $true; SuccessfulSignIns = 1; Actions = $(if ($Lost) { 1 } else { 3 }) }) -Complete (-not $Lost) -Cap $(if ($Lost) { $script:SearchCap })
                }
            }

            It 'stops and keeps the case when the <_> search times out' -ForEach 'Files', 'LinkUsage', 'Forms', 'Blast' {
                $script:Failing = $_
                { Invoke-CIPPBecIPReview -TenantFilter 'contoso.com' -CaseId 'BEC-1' -DeploymentId 'job-1' } | Should -Throw '*nothing on the case was changed*timed out after 100s*'
                ($script:Steps | Where-Object Status -EQ 'failed').Index | Should -Be 4
                Should -Invoke Set-CIPPBecReport -Times 0 -Exactly
            }

            It 'stops when the responses to a form cannot be read, which would reset its phishing flag' {
                $script:Failing = 'form responses'
                { Invoke-CIPPBecIPReview -TenantFilter 'contoso.com' -CaseId 'BEC-1' } | Should -Throw '*nothing on the case was changed*responses to form a*'
                Should -Invoke Set-CIPPBecReport -Times 0 -Exactly
            }

            It 'stops when a search fails with an error instead of a cap' {
                $script:Failing = 'Files'; $script:SearchCap = $null; $script:SearchError = 'File activity search failed: boom'
                { Invoke-CIPPBecIPReview -TenantFilter 'contoso.com' -CaseId 'BEC-1' } | Should -Throw '*nothing on the case was changed*boom*'
                Should -Invoke Set-CIPPBecReport -Times 0 -Exactly
            }

            It 'still saves fewer rows when the search did not fail' {
                $script:Failing = 'Files'
                $script:SearchCap = '10 pages of 5000 records in a 60-minute slice'
                $null = Invoke-CIPPBecIPReview -TenantFilter 'contoso.com' -CaseId 'BEC-1'
                @($script:Saved.Results.AttackerFileActivity).Count | Should -Be 0
            }
        }
    }

    It 'runs without live progress when <Case>' -ForEach @(
        @{ Case = 'the job id holds a row of another tenant'; Setup = { Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ PartitionKey = 'job-1'; RowKey = 'BEC-1'; Source = 'BECIPReview'; TenantFilter = 'other.com' } } } }
        @{ Case = 'the job id holds a row of another kind of job'; Setup = { Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ PartitionKey = 'job-1'; RowKey = 'BEC-1'; Source = 'Onboarding'; TenantFilter = 'contoso.com' } } } }
        @{ Case = 'the tenant list cannot be read'; Setup = { Mock Get-CIPPTenantLookup { throw 'Storage 503' } } }
    ) {
        . $Setup
        $script:FinalStatus = $null
        $Message = Invoke-CIPPBecIPReview -TenantFilter 'contoso.com' -CaseId 'BEC-1' -DeploymentId 'job-1'
        $Message | Should -Match 'threat level'
        Should -Invoke New-CIPPAsyncDeployment -Times 0 -Exactly
        $script:Steps.Count | Should -Be 0
        $script:FinalStatus | Should -BeNullOrEmpty
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Warning' -and $message -like '*Live progress is not shown*' }
    }

    It 'refuses a case that has not completed' {
        Mock Get-CIPPBecReport { [pscustomobject]@{ Status = 'Running' } }
        { Invoke-CIPPBecIPReview -TenantFilter 'contoso.com' -CaseId 'BEC-1' } | Should -Throw '*not a completed investigation*'
    }
}

Describe 'Invoke-ExecBECIPReview' {
    BeforeEach {
        Mock Get-CIPPBecReport { [pscustomobject]@{ Status = 'Completed'; UserPrincipalName = 'victim@contoso.com' } }
        Mock Start-CIPPBecIPReviewJob { 'job-1' }
        Mock Write-LogMessage { }
    }

    It 'validates and normalises the overrides, keeps the chosen accounts, and returns the DeploymentId' {
        $Response = Invoke-ExecBECIPReview -Request (New-Request @{ tenantFilter = 'contoso.com'; CaseId = 'BEC-1'; Overrides = @([pscustomobject]@{ IP = ' 198.51.100.0/24 '; Verdict = [pscustomobject]@{ value = 'Compromised' }; Note = 'proxy' }, [pscustomobject]@{ IP = '203.0.113.10'; Verdict = 'Auto' }); CorrelateUsers = @([pscustomobject]@{ value = 'c1'; label = 'Colleague' }, 'c1') }) -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.DeploymentId | Should -Be 'job-1'
        Should -Invoke Start-CIPPBecIPReviewJob -Times 1 -ParameterFilter { @($Overrides).Count -eq 1 -and $Overrides[0].IP -eq '198.51.100.0/24' -and $Overrides[0].Verdict -eq 'Compromised' -and (@($CorrelateUserIds) -join ',') -eq 'c1' -and $UserPrincipalName -eq 'victim@contoso.com' }
    }

    It 'refuses a re-run when no verdict changed and no account is to be correlated' {
        Mock Get-CIPPBecReport { [pscustomobject]@{ Status = 'Completed'; Results = [pscustomobject]@{ IPOverrides = @([pscustomobject]@{ Range = '198.51.100.0/24'; Verdict = 'Compromised'; Note = 'old note' }) } } }
        $Same = Invoke-ExecBECIPReview -Request (New-Request @{ tenantFilter = 'contoso.com'; CaseId = 'BEC-1'; Overrides = @([pscustomobject]@{ IP = '198.51.100.0/24'; Verdict = 'Compromised'; Note = 'reworded' }) }) -TriggerMetadata $null
        $Same.StatusCode | Should -Be 400
        $Same.Body.Results[0].resultText | Should -Match 'Nothing changed'
        Mock Get-CIPPBecReport { [pscustomobject]@{ Status = 'Completed'; Results = [pscustomobject]@{ IPOverrides = @() } } }
        $AllAuto = Invoke-ExecBECIPReview -Request (New-Request @{ tenantFilter = 'contoso.com'; CaseId = 'BEC-1'; Overrides = @([pscustomobject]@{ IP = '198.51.100.7'; Verdict = 'Auto' }) }) -TriggerMetadata $null
        $AllAuto.StatusCode | Should -Be 400 -Because 'all Auto is what the case already ran with'
        $AllAuto.Body.Results[0].resultText | Should -Match 'at least one address'
        Mock Get-CIPPBecReport { [pscustomobject]@{ Status = 'Completed'; Results = [pscustomobject]@{ IPOverrides = @([pscustomobject]@{ Range = '198.51.100.7'; Verdict = 'Safe' }) } } }
        (Invoke-ExecBECIPReview -Request (New-Request @{ tenantFilter = 'contoso.com'; CaseId = 'BEC-1'; Overrides = @([pscustomobject]@{ IP = '198.51.100.7'; Verdict = 'Auto' }) }) -TriggerMetadata $null).StatusCode | Should -Be 400 -Because 'going back to all Auto is not a re-run either'
        Should -Invoke Start-CIPPBecIPReviewJob -Times 0
        (Invoke-ExecBECIPReview -Request (New-Request @{ tenantFilter = 'contoso.com'; CaseId = 'BEC-1'; CorrelateUsers = @('c1') }) -TriggerMetadata $null).StatusCode | Should -Be 200 -Because 'correlating accounts is a change'
    }

    It 'rejects an invalid address or verdict, an unknown case and an unfinished one without queueing' {
        (Invoke-ExecBECIPReview -Request (New-Request @{ tenantFilter = 'contoso.com'; CaseId = 'BEC-1'; Overrides = @([pscustomobject]@{ IP = 'example.com'; Verdict = 'Safe' }) }) -TriggerMetadata $null).StatusCode | Should -Be 400
        (Invoke-ExecBECIPReview -Request (New-Request @{ tenantFilter = 'contoso.com'; CaseId = 'BEC-1'; Overrides = @([pscustomobject]@{ IP = '198.51.100.7'; Verdict = 'Maybe' }) }) -TriggerMetadata $null).StatusCode | Should -Be 400
        Mock Get-CIPPBecReport { $null }
        (Invoke-ExecBECIPReview -Request (New-Request @{ tenantFilter = 'contoso.com'; CaseId = 'BEC-9' }) -TriggerMetadata $null).StatusCode | Should -Be 404
        Mock Get-CIPPBecReport { [pscustomobject]@{ Status = 'Running' } }
        (Invoke-ExecBECIPReview -Request (New-Request @{ tenantFilter = 'contoso.com'; CaseId = 'BEC-1' }) -TriggerMetadata $null).StatusCode | Should -Be 400
        Should -Invoke Start-CIPPBecIPReviewJob -Times 0
    }
}
