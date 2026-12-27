{ vars, bin }:
''
        const SYNC_USAGE = "Usage: cfg sync [--host (-h) <host|cur|com|path>...] [--all (-a) | --branch (-b) <branch>...] [--quiet (-q)]"
        # fetch + rebase, then push, per branch. Default: the current branch of every repo (or of those of
        # --host); --all: every local branch; --branch: those branches where they exist locally, without
        # checkout. --host and --branch take every word up to the next flag: --host com VICTUS --branch main server.
        # The only command that may take a rewritten history, and only after confirmRewrite/confirmLocalRewrite
        # showed the damage in a terminal and got a "yes". --quiet is what cfg-sync.service runs: all branches,
        # markers instead of repeated catastrophe reports, no questions.
        # --wrapped: --host and --branch take several words, which a Nushell flag cannot, so the words are read by readArguments
        def --wrapped "main sync" [...args: string] {
            let given = (readArguments $args {} { all: [ "--all" "-a" ], quiet: [ "--quiet" "-q" ], no_lock: [ "--no-lock" ], batch: [ "--batch" ], help: [ "--help" ] } { host: [ "--host" "-h" ], branch: [ "--branch" "-b" ] })
            if ($given.help? | default false) { print $SYNC_USAGE; return }
            if ($given.words | is-not-empty) { error make { msg: $"($given.words | first): cfg sync takes no words without a flag\n($SYNC_USAGE)" } }
            let all = ($given.all? | default false)
            let quiet = ($given.quiet? | default false)
            let no_lock = ($given.no_lock? | default false)
            let batch = ($given.batch? | default false)
            let branch = ($given.branch? | default [] | uniq)
            if $given.host? == [] or $given.branch? == [] { error make { msg: $"--host and --branch need a name\n($SYNC_USAGE)" } }
            if $all and ($branch | is-not-empty) { error make { msg: "--all and --branch can't be used together" } }
            let repos = if $given.host? == null { configRepos } else { $given.host | each { |name| hostRepo $name } | uniq }
            # the service first asks, without a lock, which repositories have anything to do; only those are locked
            let repos = if $quiet and not $no_lock { $repos | par-each --keep-order { |repo| if (repoIdle $repo) { null } else { $repo } } | compact } else { $repos }
            if ($repos | is-empty) { return }
            if not $no_lock {
                let mode = if $quiet { "sync-quiet" } else { "sync" }
                let flags = ([
                    (if $quiet { [ "--quiet" ] } else { [] })
                    (if $all { [ "--all" ] } else { [] })
                    (if ($branch | is-empty) { [] } else { [ "--branch" ...$branch ] })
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
                            syncOneRepo $repo $gitDir $branch --all=$all --quiet=$quiet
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
        const DIRTY_QUIET = 10min
        # Nothing for the service to do, found without a lock and without writing to the repository: no hold, no
        # unfinished Git operation, a clean worktree, nothing reported earlier that may now be over, and every
        # local branch equal both to its origin/<branch> and to the branch on origin itself (one ls-remote).
        # Offline or in doubt: not idle, the locked sync decides.
        def repoIdle [repo: string] {
            try {
                if (repoHeld $repo) { return false }
                let name = ($repo | path basename)
                if ($NOTICE_DIR | path exists) and (ls $NOTICE_DIR | get name | path basename | any { |file| $file == $name or ($file | str starts-with $"($name).") or ($file | str starts-with $"($name)_") }) { return false }
                let gitDir = (^${bin.git} -C $repo rev-parse --absolute-git-dir | str trim)
                if (repoOperation $repo $gitDir --index) != null { return false }
                if (gitSafe $repo --no-optional-locks status --porcelain=v1 | complete | get stdout | str trim) != "" { return false }
                if (repoHasPendingRefs $repo) { return false }
                let listed = (gitSafe $repo ls-remote --heads origin | complete)
                if $listed.exit_code != 0 { return false }
                let origin = ($listed.stdout | lines | parse "{oid}\t{ref}")
                gitOut $repo for-each-ref '--format=%(objectname) %(refname)' refs/heads/ | lines | split column " " oid ref | all { |local|
                    ($origin | where ref == $local.ref | get -o 0.oid) == $local.oid
                }
            } catch { false }
        }
        const HOLD_REMINDER = 1hr
        def syncHeld [repo: string, --quiet] {
            let marker = (holdPath $repo)
            let note = (open --raw $marker | str trim | split row " ")
            let since = (try { $note | get 1 | into datetime } catch { ls -D $marker | get 0.modified })
            if $quiet {
                # one reminder, once the hold is an hour old and no file has changed for an hour: the holder is
                # not at work and may have forgotten it. Never repeated.
                let changed = (lastDirtyChange $repo (gitDirectory $repo))
                if $changed != null and ((date now) - $changed) < $HOLD_REMINDER { return { ok: true, printed: false, skipped: true } }
                let age = ((date now) - $since | format duration hr | str replace --regex '\.\d+' "")
                notice $"($repo | path basename).hold" $"($repo): on hold for ($age) \(by ($note.0)\); cfg unhold resumes sync" $HOLD_REMINDER null --subject $"hold ($note | str join ' ')" --since=$since --urgency normal
                { ok: true, printed: false, skipped: true }
            } else {
                syncSkip $repo $"on hold by ($note.0) since ($since | format date '%Y-%m-%d %H:%M'); cfg unhold resumes sync"
            }
        }
        # Uncommitted changes and the service. Someone is editing while files keep changing: the service leaves the
        # repository alone, silently for the first 10 minutes, then with a notice on every run (commit, or cfg hold
        # for a long job). After 10 minutes without a change it syncs with autostash, saying so once.
        # A manual `cfg sync` never waits. Returns true when the service must skip the repository now.
        # when the uncommitted changes were last touched; null for a clean worktree
        def lastDirtyChange [repo: string, gitDir: string] {
            # --no-optional-locks: a plain status rewrites the index to refresh it, which would look like staging
            let paths = (gitSafe $repo --no-optional-locks status --porcelain=v1 --no-renames -z | complete | get stdout | split row (char nul) | where { |entry| $entry != "" } | each { |entry| $entry | str substring 3.. })
            if ($paths | is-empty) { return null }
            # a deleted file has no time of its own: its directory changed then; staging touches the index
            $paths | each { |path|
                let full = ([$repo $path] | path join)
                let seen = if ($full | path exists) { $full } else { $full | path dirname }
                try { ls -D $seen | get 0.modified } catch { null }
            } | append (try { ls -D ([$gitDir "index"] | path join) | get 0.modified } catch { null }) | compact | math max
        }
        def dirtyWait [repo: string, gitDir: string] {
            let name = ($repo | path basename)
            let key = $"($name).dirty"
            let last = (lastDirtyChange $repo $gitDir)
            if $last == null {
                clearNotice $key
                clearNotice $"($key)-sync"
                return false
            }
            let now = (date now)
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
        def syncOneRepo [repo: string, gitDir: string, selected: list<string>, --all, --quiet] {
            # a Git at work right now (index.lock): the service skips, a manual sync waits for it in gitSafe
            let operation = (repoOperation $repo $gitDir --index=$quiet)
            if $operation != null { return (syncSkip $repo $operation --quiet=$quiet) }
            clearNotice $"($repo | path basename).skip"
            clearNotice $"($repo | path basename).skip-log"
            if $quiet and (dirtyWait $repo $gitDir) { return { ok: true, printed: false, skipped: false } }
            if $quiet and (fetchedWithin $gitDir 90sec) and not (repoHasPendingRefs $repo) { return { ok: true, printed: false, skipped: false } }
            if (foreignHmDirs [ $repo ] | is-not-empty) { return (syncSkip $repo "foreign hm directory; fix ownership before syncing" --quiet=$quiet) }
            let current = (repoBranch $repo)
            let branches = if ($selected | is-not-empty) {
                $selected | where { |branch| $branch == $current or $branch in (repoBranches $repo) }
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
        # the checked-out branch: rebase the worktree (autostash), then push; --quiet never accepts rewrites and
        # never leaves a conflict in the files
        def syncCurrentBranch [repo: string, branch: string, --quiet] {
            let fetched = (try { repoSync $repo --resolve=(not $quiet) } catch { |e|
                let conflict = (conflictOf ($e.msg? | default ""))
                if $conflict == null { error make { msg: ($e.msg? | default $"($e)") } }
                return { online: true, state: "conflict", branch: $branch, conflict: $conflict }
            })
            let sync = if $fetched.state? == "catastrophe" and not $quiet and (confirmRewrite $repo $branch $fetched.accepted $fetched.candidate) {
                let applied = (applyRepoSync $repo $fetched.gitDir $branch $fetched.accepted $fetched.candidate $fetched.diff --rewritten --resolve)
                # Accepted by a human here: an empty commit of this host on top says so to every other host, which
                # then takes the branch without a question of its own
                if $fetched.diff.reason? == "signature" and (commitSigners $repo [ (gitOut $repo rev-parse HEAD) ] | values | any { |signer| not $signer.known }) {
                    gitSafe $repo commit --quiet --allow-empty -m $"${vars.host}: accepted ($fetched.candidate | str substring 0..7)"
                }
                $applied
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
