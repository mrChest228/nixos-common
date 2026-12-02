{ vars }:
''
        # Usage: cfg sync [--host (-h) <host|cur|com>] [--all (-a)] [--branch (-b) <branch>] [--quiet (-q)]
        # fetch + rebase, then push, per branch. Default: the current branch of every repo (or of --host);
        # --all: every local branch; --branch: that branch where it exists locally, without checkout.
        # The only command that may take a rewritten history, and only after confirmRewrite/confirmLocalRewrite
        # showed the damage in a terminal and got a "yes". --quiet is what cfg-sync.service runs: all branches,
        # markers instead of repeated catastrophe reports, no questions.
        def "main sync" [--host(-h): string, --all(-a), --branch(-b): string, --quiet(-q), --no-lock, --batch] {
            if $all and ($branch | is-not-empty) { error make { msg: "--all and --branch can't be used together" } }
            let repos = if ($host | is-not-empty) { [ (hostRepo $host) ] } else { configRepos }
            if not $no_lock {
                let mode = if $quiet { "sync-quiet" } else { "sync" }
                let flags = ([
                    (if $quiet { [ "--quiet" ] } else { [] })
                    (if $all { [ "--all" ] } else { [] })
                    (if ($branch | is-empty) { [] } else { [ "--branch" $branch ] })
                ] | flatten)
                withRepoLocks $mode "cfg sync" $repos ...$flags
            }
            mut ok = true
            mut anyPrinted = false
            mut skipped = false
            for repo in $repos {
                let outcome = (try {
                    if (repoHeld $repo) {
                        syncSkip $repo "sync is held; run cfg unhold to resume" --quiet=$quiet
                    } else {
                        withRepoGitDirectory $repo { |gitDir|
                            syncOneRepo $repo $gitDir ($branch | default "") --all=$all --quiet=$quiet
                        }
                    }
                } catch { |e|
                    reportProblem $repo ($e.msg? | default $"($e)") --quiet=$quiet
                    { ok: false, printed: false, skipped: false }
                })
                $ok = $ok and $outcome.ok
                $anyPrinted = $anyPrinted or $outcome.printed
                $skipped = $skipped or $outcome.skipped
            }
            if not $ok { exit 1 }
            if $batch {
                if $anyPrinted { exit 0 }
                if $skipped { exit 77 }
                exit 76
            }
            if not $quiet and not $anyPrinted and not $skipped { printEverythingUpToDate }
        }
        def syncSkip [repo: string, reason: string, --quiet] {
            if $quiet {
                syncEvidence $repo "sync" $"Skipped: ($reason)" --quiet
            } else {
                print -e $"($REPORT_COLOR.yellowBold)($repo): sync skipped: ($reason)($REPORT_COLOR.reset)"
            }
            { ok: true, printed: false, skipped: true }
        }
        def syncOneRepo [repo: string, gitDir: string, selected: string, --all, --quiet] {
            let operation = (repoOperation $repo $gitDir --index)
            if $operation != null { return (syncSkip $repo $operation --quiet=$quiet) }
            if $quiet and (fetchedWithin $gitDir 90sec) and not (repoHasPendingRefs $repo) { return { ok: true, printed: false, skipped: false } }
            if $quiet and (with-env { GIT_OPTIONAL_LOCKS: "0" } { gitOut $repo status --porcelain } | is-not-empty) {
                return (syncSkip $repo "uncommitted changes" --quiet)
            }
            if (foreignHmDirs [ $repo ] | is-not-empty) { return (syncSkip $repo "foreign hm directory; fix ownership before syncing" --quiet=$quiet) }
            let current = (repoBranch $repo)
            let branches = if ($selected | is-not-empty) {
                if $selected == $current or $selected in (repoBranches $repo) { [ $selected ] } else { [] }
            } else if $all or $quiet { repoBranches $repo } else { [ $current ] }
            let batch = (runRepoBranches $repo $branches { |repo, branch|
                if $branch == $current {
                    syncCurrentBranch $repo $branch --quiet=$quiet
                } else if $quiet {
                    repoSyncBranch $repo $branch
                } else {
                    repoSyncBranch $repo $branch --on-rewrite { |a, c| confirmRewrite $repo $branch $a $c } --on-local-rewrite { |a, c| confirmLocalRewrite $repo $branch $a $c }
                }
            } --quiet=$quiet)
            let printed = (printRepoResults $repo $batch.results --quiet=$quiet)
            repairRepoPerms [ $repo ]
            { ok: $batch.ok, printed: $printed, skipped: false }
        }
        # the checked-out branch: rebase the worktree (autostash), then push; --quiet never accepts rewrites
        def syncCurrentBranch [repo: string, branch: string, --quiet] {
            let fetched = (repoSync $repo)
            let sync = if $fetched.state? == "catastrophe" and not $quiet and (confirmRewrite $repo $branch $fetched.accepted $fetched.candidate) {
                applyRepoSync $repo $fetched.gitDir $branch $fetched.accepted $fetched.candidate $fetched.diff --rewritten
            } else {
                $fetched
            }
            if $sync.state? == "catastrophe" { return $sync }
            if not $sync.online { return ($sync | upsert branch $branch) }
            let files = (worktreeFiles $repo)
            let tips = (currentTips $repo $branch)
            let commits = (commitsToPush $repo $tips.remote $tips.local)
            let pushed = if $quiet {
                repoPush $repo --report --tips $tips --expected-branch $branch
            } else {
                repoPush $repo --report --tips $tips --expected-branch $branch --on-rewrite { |a, c| confirmLocalRewrite $repo $branch $a $c }
            }
            if $pushed.state == "catastrophe" { ($pushed | upsert localFiles $files) | upsert remoteDiff $sync.diff? } else { branchReport $sync $pushed $branch $files $commits }
        }
''
