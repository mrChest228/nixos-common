{ vars, bin }:
''
        def --wrapped gitOut [repo: string, ...args: string] {
            gitSafe $repo ...$args | complete | get stdout | str trim
        }
        def repoOperation [repo: string, gitDir: string, --index] {
            let states = {
                "rebase-merge": "rebase in progress"
                "rebase-apply": "rebase or am in progress"
                MERGE_HEAD: "merge in progress"
                CHERRY_PICK_HEAD: "cherry-pick in progress"
                REVERT_HEAD: "revert in progress"
                BISECT_START: "bisect in progress"
                sequencer: "Git sequencer in progress"
            }
            if $index and ([$gitDir "index.lock"] | path join | path exists) { return "Git index.lock exists" }
            for state in ($states | transpose marker reason) {
                if ([$gitDir $state.marker] | path join | path exists) { return $state.reason }
            }
            if (gitSafe $repo symbolic-ref -q HEAD | complete | get exit_code) != 0 { return "detached HEAD" }
            null
        }
        def checkRepoState [repo: string] {
            let gitDir = (gitDirectory $repo)
            let operation = (repoOperation $repo $gitDir)
            if $operation != null { error make { msg: $"($repo): ($operation), finish it first" } }
            $gitDir
        }
        # name of the checked-out branch; every repo is synced with the same-named branch on origin
        def repoBranch [repo: string] {
            gitOut $repo symbolic-ref -q --short HEAD
        }
        def lockedRev [repo: string] {
            try {
                open $"($repo)/flake.lock" | from json | get nodes.common.locked.rev
            } catch {
                null
            }
        }
        # re-locks the common input inside a host flake; nix output is shown only on failure
        def updateCommonLock [repo: string] {
            cd $repo
            let res = (^${bin.nix} flake update --refresh common | complete)
            if $res.exit_code != 0 {
                    print $"($res.stdout)\n($REPORT_COLOR.red)($res.stderr)($REPORT_COLOR.reset)"
                error make { msg: $"($repo): nix flake update common failed" }
            }
        }
        def fileRecord [repo: string, letter: string, path: string, displayPath?: string] {
            let fullPath = [$repo $path] | path join
            let date = if ($fullPath | path exists) {
                try { ls -D $fullPath | get 0 | get modified | format date '%Y-%m-%d %H:%M:%S' } catch { "?" }
            } else { "?" }
            { letter: $letter, path: ($displayPath | default $path), name: $path, date: $date }
        }
        # specs: only the changes under these paths of the repository
        def worktreeFiles [repo: string, specs: list<string> = [], --unstaged-only] {
            let entries = (gitSafe $repo status --porcelain=v1 -z -- ...$specs | complete | get stdout | split row (char nul) | where { |entry| $entry != "" })
            mut files = []
            mut i = 0
            loop {
                if $i >= ($entries | length) { break }
                let line = ($entries | get $i)
                let status = ($line | str substring 0..1)
                let marks = { A: "A", M: "M", D: "D", R: "R", C: "C", T: "T", U: "U" }
                let indexStatus = ($status | str substring 0..0)
                let worktreeStatus = ($status | str substring 1..1)
                # both letters set by a merge that stopped: the file holds a conflict
                let letter = if $status in [ "DD" "AU" "UD" "UA" "DU" "AA" "UU" ] { "U" } else { [$indexStatus $worktreeStatus] | each { |mark| $marks | get --optional $mark } | where { |mark| $mark != null } | first | default "?" }
                let path = ($line | str substring 3..)
                let oldPath = if $letter in [ "R" "C" ] {
                    $i = $i + 1
                    $entries | get $i
                } else { null }
                let displayPath = if $oldPath == null { $path } else { $"($oldPath) -> ($path)" }
                let unstaged = ($status == "??") or (($status | str substring 1..1) != " ")
                if not $unstaged_only or $unstaged { $files = ($files | append (fileRecord $repo $letter $path $displayPath)) }
                $i = $i + 1
            }
            $files
        }
        # the paths as given on a command line -> { repo: [ paths inside it ] }
        def pathSpecs [paths: list<string>] {
            $paths | reduce --fold {} { |path, found|
                let full = ($path | path expand)
                let repo = (repoFromPath $full)
                if $repo == null { error make { msg: $"($path): not inside a config repository" } }
                let root = ($repo | path expand)
                $found | upsert $repo (($found | get -o $repo | default []) | append (if $full == $root { "." } else { $full | path relative-to $root }))
            }
        }
        # specs: null commits every change; a list of paths inside the repository commits only them (none:
        # nothing), whatever else is changed or staged
        def commitRepo [repo: string, message: string, specs: any, --no-add] {
            if $specs == [] { return { files: (worktreeFiles $repo), committed: false, hash: "" } }
            let specs = ($specs | default [])
            if ($specs | is-not-empty) {
                let added = (gitSafe $repo add -- ...$specs | complete)
                if $added.exit_code != 0 { error make { msg: $"($repo): ($added.stderr | str trim | str replace 'fatal: ' "")" } }
            } else if not $no_add { gitSafe $repo add . }
            let files = if $no_add and ($specs | is-empty) { worktreeFiles $repo --unstaged-only } else { [] }
            let staged = (gitSafe $repo diff --cached --name-only -- ...$specs | complete | get stdout)
            let committed = not ($staged | is-empty)
            if $committed {
                requireHostKey
                if ($specs | is-empty) { silent { gitSafe $repo commit -m $message } } else { silent { gitSafe $repo commit -m $message --only -- ...$specs } }
            }
            { files: (if ($specs | is-empty) { $files } else { worktreeFiles $repo }), committed: $committed, hash: (if $committed { gitOut $repo rev-parse HEAD } else { "" }) }
        }
        # --patch (cfg commit --diff): the report shows the changed lines of the commit made here under its files,
        # the same in a terminal, a tty and a pipe
        # --local: the sync before the commit was stopped, so nothing is pushed
        def commitAndPush [repo: string, message: string, remoteDiff?: record, --specs: any, --no-add, --patch, --local] {
            let changes = (commitRepo $repo $message $specs --no-add=$no_add)
            let patched = if $patch { $changes.hash } else { "" }
            let branch = (repoBranch $repo)
            # the commit made here, kept here
            let kept = { |reason: string|
                if $changes.committed {
                    printRepoHeading $repo
                    printBranchHeading $branch
                    printLocalDiff $repo $changes.files (historyCommits $repo [ $changes.hash ]) $patched
                }
                if $reason == "held" { warnHeld $repo } else { print -e $"($REPORT_COLOR.yellowBold)($repo): not pushed; cfg sync merges with remote($REPORT_COLOR.reset)" }
                true
            }
            if $local { return (do $kept "stopped") }
            if (repoHeld $repo) { return (do $kept "held") }
            let tips = (currentTips $repo $branch)
            let commits = (commitsToPush $repo $tips.remote $tips.local)
            # remote moved since the sync and what it has does not fit: the commit stays here
            let pushed = (try { repoPush $repo --report --tips $tips --expected-branch $branch } catch { |e|
                if not (printSyncStop $repo $e) { error make { msg: ($e.msg? | default $"($e)") } }
                return (do $kept "stopped")
            })
            if $pushed.state == "catastrophe" {
                let result = ($pushed | merge { localFiles: $changes.files, remoteDiff: $remoteDiff, patched: $patched, pushed: (if $changes.committed { historyCommits $repo [ $changes.hash ] } else { [] }) })
                printRepoHeading $repo
                printBranchResult $repo $branch $result
                if ($commits | is-not-empty) or $changes.committed { print -e $"($REPORT_COLOR.yellowBold)($repo): not pushed($REPORT_COLOR.reset)" }
                return true
            }
            let pending = if $pushed.state == "pushed" or $pushed.state == "offline" { $commits } else { [] }
            let state = if ($remoteDiff != null) and not $remoteDiff.kept { "rewritten" } else { $pushed.state }
            let state = if $state == "offline" { "local-ahead" } else { $state }
            let result = { state: $state, branch: $branch, diff: $remoteDiff, localFiles: $changes.files, pushed: $pending, patched: $patched }
            if (branchHasReport $result) { printRepoHeading $repo }
            printBranchResult $repo $branch $result
        }
        # commit message format: "<HOST>: <message>" (or "Commit <date>" when no message is given)
        def buildMessage [message?: string] {
            $"${vars.host}: " + if ($message | is-empty) { $"Commit (date now | format date '%Y-%m-%d %H:%M:%S %:z')" } else { $message }
        }
''
