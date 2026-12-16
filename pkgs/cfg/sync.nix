{ vars, bin }:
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
                        syncHeld $repo --quiet=$quiet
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
        # the service writes a new reason to the journal once, and reminds the users an hour later, then every 30 minutes
        def syncSkip [repo: string, reason: string, --quiet] {
            if $quiet {
                let text = $"($repo): sync skipped: ($reason)"
                notice $"($repo | path basename).skip-log" $text 0sec 1wk --journal-only
                notice $"($repo | path basename).skip" $text 1hr 30min --urgency normal
            } else {
                print -e $"($REPORT_COLOR.yellowBold)($repo): sync skipped: ($reason)($REPORT_COLOR.reset)"
            }
            { ok: true, printed: false, skipped: true }
        }
        def syncHeld [repo: string, --quiet] {
            let marker = (holdPath $repo)
            let note = (open --raw $marker | str trim | split row " ")
            let since = (try { $note | get 1 | into datetime } catch { ls -D $marker | get 0.modified })
            if $quiet {
                let age = ((date now) - $since | format duration hr | str replace --regex '\.\d+' "")
                notice $"($repo | path basename).hold" $"($repo): on hold for ($age) \(by ($note.0)\); cfg unhold resumes sync" 1hr 30min --subject $"hold ($note | str join ' ')" --since=$since --urgency normal
                { ok: true, printed: false, skipped: true }
            } else {
                syncSkip $repo $"on hold by ($note.0) since ($since | format date '%Y-%m-%d %H:%M'); cfg unhold resumes sync"
            }
        }
        # Uncommitted changes and the service. Someone is editing while files keep changing: the service leaves the
        # repository alone, silently for the first 10 minutes, then with a notice on every run (commit, or cfg hold
        # for a long job). After 10 minutes without a change it syncs with autostash, saying so once.
        # A manual `cfg sync` never waits. Returns true when the service must skip the repository now.
        const DIRTY_QUIET = 10min
        def dirtyWait [repo: string, gitDir: string] {
            let name = ($repo | path basename)
            let key = $"($name).dirty"
            # --no-optional-locks: a plain status rewrites the index to refresh it, which would look like staging
            let paths = (gitSafe $repo --no-optional-locks status --porcelain=v1 --no-renames -z | complete | get stdout | split row (char nul) | where { |entry| $entry != "" } | each { |entry| $entry | str substring 3.. })
            if ($paths | is-empty) {
                clearNotice $key
                clearNotice $"($key)-sync"
                return false
            }
            # a deleted file has no time of its own: its directory changed then; staging touches the index
            let stamps = ($paths | each { |path|
                let full = ([$repo $path] | path join)
                let seen = if ($full | path exists) { $full } else { $full | path dirname }
                try { ls -D $seen | get 0.modified } catch { null }
            } | append (try { ls -D ([$gitDir "index"] | path join) | get 0.modified } catch { null }) | compact)
            let now = (date now)
            let last = ($stamps | math max)
            let saved = (try { open --raw (noticePath $key) | from json | get since | into datetime } catch { $now })
            if ($now - $last) < $DIRTY_QUIET {
                clearNotice $"($key)-sync"
                let minutes = (($now - $saved) / 1min | math floor)
                notice $key $"($repo): uncommitted changes for ($minutes) min and still changing, sync waits; commit, or cfg hold for a long job" $DIRTY_QUIET 0sec --subject editing --since=$saved --urgency normal
                return true
            }
            clearNotice $key
            notice $"($key)-sync" $"($repo): uncommitted changes untouched for 10 min, syncing around them \(autostash\)" 0sec 1wk --urgency low
            false
        }
        def syncOneRepo [repo: string, gitDir: string, selected: string, --all, --quiet] {
            let operation = (repoOperation $repo $gitDir --index)
            if $operation != null { return (syncSkip $repo $operation --quiet=$quiet) }
            clearNotice $"($repo | path basename).skip"
            clearNotice $"($repo | path basename).skip-log"
            if $quiet and (dirtyWait $repo $gitDir) { return { ok: true, printed: false, skipped: false } }
            if $quiet and (fetchedWithin $gitDir 90sec) and not (repoHasPendingRefs $repo) { return { ok: true, printed: false, skipped: false } }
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
            if $batch.ok { clearErrorNotices $repo }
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
