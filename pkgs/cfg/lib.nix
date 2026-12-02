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
            { letter: $letter, path: ($displayPath | default $path), date: $date }
        }
        def worktreeFiles [repo: string, --unstaged-only] {
            let entries = (gitSafe $repo status --porcelain=v1 -z | complete | get stdout | split row (char nul) | where { |entry| $entry != "" })
            mut files = []
            mut i = 0
            loop {
                if $i >= ($entries | length) { break }
                let line = ($entries | get $i)
                let status = ($line | str substring 0..1)
                let marks = { A: "A", M: "M", D: "D", R: "R", C: "C", T: "T", U: "U" }
                let indexStatus = ($status | str substring 0..0)
                let worktreeStatus = ($status | str substring 1..1)
                let letter = [$indexStatus $worktreeStatus] | each { |mark| $marks | get --optional $mark } | where { |mark| $mark != null } | first | default "?"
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
        def commitRepo [repo: string, message: string, --no-add, --preview] {
            if not $no_add { gitSafe $repo add . }
            let files = if $no_add { worktreeFiles $repo --unstaged-only } else { [] }
            let staged = (gitSafe $repo diff --cached --name-only | complete | get stdout)
            let committed = not ($staged | is-empty)
            if $committed {
                if $preview and (is-terminal --stdout) {
                    let diff = (gitSafe $repo --no-pager diff --cached --no-color --no-ext-diff --no-textconv --stat --patch -- | complete)
                    if $diff.exit_code != 0 { error make { msg: $"($repo): could not preview staged changes\n($diff.stderr)" } }
                    printRepoHeading $repo
                    print $"($REPORT_INDENT.section)($REPORT_COLOR.section)Staged changes:($REPORT_COLOR.reset)"
                    for line in ($diff.stdout | lines) { printPatchLine (cleanDiagnostic $line) }
                }
                silent { gitSafe $repo commit -m $message }
            }
            { files: $files, committed: $committed }
        }
        def commitAndPush [repo: string, message: string, remoteDiff?: record, --no-add, --preview] {
            let changes = (commitRepo $repo $message --no-add=$no_add --preview=$preview)
            if (repoHeld $repo) {
                warnHeld $repo
                return true
            }
            let branch = (repoBranch $repo)
            let remote = (gitOut $repo rev-parse -q --verify $"origin/($branch)")
            let local = (gitOut $repo rev-parse HEAD)
            let commits = (commitsToPush $repo $remote $local)
            let pushed = (repoPush $repo --report)
            if $pushed.state == "catastrophe" {
                let result = (($pushed | upsert localFiles $changes.files) | upsert remoteDiff $remoteDiff)
                if (branchHasReport $result) { printRepoHeading $repo }
                return (printBranchResult $repo $branch $result)
            }
            let pending = if $pushed.state == "pushed" or $pushed.state == "offline" { $commits } else { [] }
            let state = if ($remoteDiff != null) and not $remoteDiff.kept { "rewritten" } else { $pushed.state }
            let state = if $state == "offline" { "local-ahead" } else { $state }
            let result = { state: $state, branch: $branch, diff: $remoteDiff, localFiles: $changes.files, pushed: $pending }
            if (branchHasReport $result) { printRepoHeading $repo }
            printBranchResult $repo $branch $result
        }
        # commit message format: "<HOST>: <message>" (or "Commit <date>" when no message is given)
        def buildMessage [message?: string] {
            $"${vars.host}: " + if ($message | is-empty) { $"Commit (date now | format date '%Y-%m-%d %H:%M:%S %:z')" } else { $message }
        }
''
