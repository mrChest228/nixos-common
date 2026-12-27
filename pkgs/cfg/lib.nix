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
                # a file that is gone is deleted, whatever was staged before that
                let letter = if $status in [ "DD" "AU" "UD" "UA" "DU" "AA" "UU" ] { "U" } else if $worktreeStatus == "D" { "D" } else { [$indexStatus $worktreeStatus] | each { |mark| $marks | get --optional $mark } | where { |mark| $mark != null } | first | default "?" }
                let path = ($line | str substring 3..)
                # Git lists the old name of a renamed or copied file as the next entry
                let oldPath = if $indexStatus in [ "R" "C" ] {
                    $i = $i + 1
                    $entries | get $i
                } else { null }
                let displayPath = if $oldPath == null { $path } else { $"($oldPath) -> ($path)" }
                let unstaged = ($status == "??") or (($status | str substring 1..1) != " ")
                if not $unstaged_only or $unstaged { $files = ($files | append (fileRecord $repo $letter $path $displayPath)) }
                $i = $i + 1
            }
            # git rm --cached: Git lists the file twice, as deleted and as new. It is one file that changed.
            let twice = ($files | get name | uniq --repeated)
            $files | where { |file| $file.name not-in $twice or $file.letter == "?" } | each { |file| if $file.name in $twice { $file | merge { letter: "M" } } else { $file } }
        }
        # the paths as given on a command line -> { repo: [ what Git is asked for inside it ] }. A relative path
        # is looked up from where the command runs, or in every repository of --hosts (repos):
        # cfg commit fix --hosts com VICTUS --paths sys/nix.nix
        # config, config/ and config/* are the same directory with all that is in it. A mask (*.nix, sys/*.nix)
        # is left to Git, with the meaning it has in a shell: * does not go into directories, ** does.
        def pathSpecs [paths: list<string>, repos: any = null] {
            let bases = ($repos | default [ $env.PWD ])
            let plain = { |path: string| $path | str replace --regex '(.)/\*?$' '$1' }
            let wanted = ($paths | each { |path| $bases | each { |base| { given: $path, full: ($base | path join (do $plain $path) | path expand) } } } | flatten | uniq)
            $wanted | reduce --fold {} { |path, found|
                let full = $path.full
                let repo = (repoFromPath $full)
                if $repo == null { error make { msg: $"($path.given): not inside a config repository" } }
                let root = ($repo | path expand)
                let inside = if $full == $root { "." } else { $full | path relative-to $root }
                $found | upsert $repo (($found | get -o $repo | default []) | append (if $inside =~ '[*?\[]' { $":\(glob\)($inside)" } else { $inside }))
            }
        }
        # The paths a command was given must be files Git knows or sees: a mistyped name is an error before
        # anything is done. With --hosts a path may be in some of the repositories only; in none is a mistake.
        # picked: what pathSpecs gives -> the same without the paths their repository does not have
        def knownSpecs [picked: record] {
            # a file here, or one whose removal is staged (git rm)
            let known = { |repo: string, spec: string|
                [ [ ls-files --cached --others --exclude-standard ] [ diff --cached --name-only ] ] | any { |list| gitSafe $repo ...$list -- $spec | complete | get stdout | is-not-empty }
            }
            let places = ($picked | items { |repo, specs| $specs | each { |spec| { repo: $repo, spec: $spec, known: (do $known $repo $spec) } } } | flatten)
            for spec in ($places | get spec | uniq) {
                let here = ($places | where spec == $spec)
                if not ($here | any { |place| $place.known }) {
                    error make { msg: $"($spec | str replace ":\(glob\)" ""): no such file in ($here.repo | path basename | str join ", "); a path is every word up to the next flag" }
                }
            }
            $picked | items { |repo, specs| { repo: $repo, specs: ($places | where repo == $repo and known | get spec) } } | reduce --fold {} { |one, all| $all | insert $one.repo $one.specs }
        }
        # --hosts as readArguments gives it -> the repositories it names; null when the flag is not there
        def hostsRepos [hosts: any] {
            if $hosts == null { return null }
            if ($hosts | is-empty) { error make { msg: "--hosts needs a name: --hosts com VICTUS" } }
            $hosts | each { |name| hostRepo $name } | uniq
        }
        # Words of a command line, for what a Nushell signature cannot take: a flag followed by several words,
        # and a number like -2, which Nushell reads as a flag it does not know.
        #   valued: { name: [ --long -l ] }, the flags followed by a value
        #   switches: the same for those without one
        #   lists: the same for those followed by any number of words, up to the next flag or the end
        #   --back: the command takes a number like -2
        # -> { words, back: the number without its minus or null, <name>: value, true or list }
        def readArguments [args: list<string>, valued: record, switches: record, lists: record = {}, --back] {
            let names = { |forms: record, arg: string| $forms | transpose name forms | where { |flag| $arg in $flag.forms } | get -o 0.name }
            mut found: record = { words: [], back: null }
            mut literal = false
            mut list = "words"  # where the words go: into the list of the last lists-flag, if nothing ended it
            mut i = 0
            while $i < ($args | length) {
                let arg = ($args | get $i)
                if $literal or not ($arg | str starts-with "-") {
                    $found = ($found | upsert $list (($found | get $list) | append $arg))
                    $i += 1
                    continue
                }
                # "--": what follows is words, even with a minus first; they go where the words went before it
                if $arg == "--" { $literal = true; $i += 1; continue }
                # any flag ends the list of the one before it
                $list = (do $names $lists $arg | default "words")
                if $list != "words" {
                    $found = ($found | upsert $list ($found | get -o $list | default []))
                } else if $back and $arg =~ '^-\d+$' {
                    $found = ($found | upsert back ($arg | str substring 1.. | into int))
                } else if (do $names $valued $arg) != null {
                    $i += 1
                    if $i >= ($args | length) { error make { msg: $"($arg) needs a value" } }
                    $found = ($found | upsert (do $names $valued $arg) ($args | get $i))
                } else if (do $names $switches $arg) != null {
                    $found = ($found | upsert (do $names $switches $arg) true)
                } else {
                    error make { msg: $"($arg): no such flag" }
                }
                $i += 1
            }
            $found
        }
        # Something is staged (git add) before cfg commit: is it what the command is about to commit? An error
        # when it is not; a question when the command would add files to what the user staged by hand.
        # specs: the paths of --paths inside the repository, [] without it. A rename is a removed file and a
        # new one here (--no-renames), so one moved over the border of --paths has a half outside them.
        #   --no-add            the index is committed as it is
        #   --no-add --paths    the same, after a check: nothing staged outside the paths, nothing unstaged in them
        #   --paths             nothing may be staged outside the paths: Git would commit the paths without it
        #   neither, or --paths with changes that are not staged: "Add these files to staged too? [Y/n]"
        def checkStaged [repo: string, specs: list<string>, --no-add] {
            let names = { |...scope: string| gitSafe $repo diff --cached --name-only --no-renames -z -- ...$scope | complete | get stdout | split row (char nul) | where { |name| $name != "" } }
            let staged = (do $names)
            if ($specs | is-empty) and ($no_add or ($staged | is-empty)) { return }
            if ($staged | is-empty) and not $no_add { return }
            let outside = if ($specs | is-empty) { [] } else { $staged | where { |name| $name not-in (do $names ...$specs) } }
            let unstaged = (worktreeFiles $repo $specs --unstaged-only)
            let unstage = $"git -C ($repo) restore --staged .  takes everything out of staged"
            let list = { |files: list<string>| $files | each { |name| $"\n    (cleanDiagnostic $name)" } | str join }
            if ($outside | is-not-empty) {
                error make { msg: $"($repo): staged outside --paths:(do $list $outside)\ncommit them first \(cfg commit --no-add\), or: ($unstage)" }
            }
            if ($unstaged | is-empty) { return }
            if $no_add {
                error make { msg: $"($repo): --no-add with --paths, and under the paths there are changes that are not staged:(do $list $unstaged.name)\nuse one of the two: --no-add commits what is staged, --paths the files as they are now; or: ($unstage)" }
            }
            printRepoHeading $repo
            print $"($REPORT_INDENT.branch)staged by hand:"
            for name in $staged { print $"($REPORT_INDENT.item)($REPORT_COLOR.darkGray)(cleanDiagnostic $name)($REPORT_COLOR.reset)" }
            print $"($REPORT_INDENT.branch)changed and not staged:"
            printLocalFiles $unstaged
            print $"($REPORT_INDENT.branch)instead: cfg commit --no-add  commits only what is staged"
            print $"($REPORT_INDENT.branch)         ($unstage)"
            if not (askYes "Add these files to staged too?") { error make { msg: $"($repo): nothing committed" } }
        }
        # specs: null commits every change; a list of paths inside the repository commits only them (none:
        # nothing), whatever else is changed
        def commitRepo [repo: string, message: string, specs: any, --no-add] {
            if $specs == [] { return { files: (worktreeFiles $repo), committed: false, hash: "" } }
            let specs = ($specs | default [])
            # a file with Git's conflict markers in it would be committed and pushed as it is
            let conflicts = (worktreeFiles $repo $specs | where letter == "U")
            if ($conflicts | is-not-empty) {
                error make { msg: $"($repo): a conflict is left in:($conflicts.name | each { |name| $"\n    (cleanDiagnostic $name)" } | str join)\nedit the files, then git -C ($repo) add <file>; cfg status --diff full shows the conflict" }
            }
            checkStaged $repo $specs --no-add=$no_add
            # after checkStaged the index holds nothing the command must leave out, so the index is what is committed
            if $no_add { } else if ($specs | is-not-empty) {
                let added = (gitSafe $repo add -- ...$specs | complete)
                if $added.exit_code != 0 { error make { msg: $"($repo): ($added.stderr | str trim | str replace 'fatal: ' "")" } }
            } else { gitSafe $repo add . }
            let files = if $no_add and ($specs | is-empty) { worktreeFiles $repo --unstaged-only } else { [] }
            let staged = (gitSafe $repo diff --cached --name-only -- ...$specs | complete | get stdout)
            let committed = not ($staged | is-empty)
            if $committed {
                requireHostKey
                silent { gitSafe $repo commit -m $message }
            } else if ($specs | is-empty) and (acceptUnsignedHead $repo) {
                return { files: $files, committed: true, hash: (gitOut $repo rev-parse HEAD) }
            }
            { files: (if ($specs | is-empty) { $files } else { worktreeFiles $repo }), committed: $committed, hash: (if $committed { gitOut $repo rev-parse HEAD } else { "" }) }
        }
        # cfg commit with nothing to commit. A commit without files is made in one case only: the last commit
        # of the branch has no known signature (made by plain git, or by a host whose key is not known here).
        # The empty commit of this host on top signs the history under it, in this branch, for every other host.
        # Asked in a terminal, after the commit is shown; a signed last commit needs nothing, so nothing repeats.
        def acceptUnsignedHead [repo: string] {
            if not (signersKnown) { return false }
            let head = (gitSafe $repo rev-parse -q --verify HEAD | complete | get stdout | str trim)
            if $head == "" { return false }
            let signer = (commitSigners $repo [ $head ] | get -o $head)
            if $signer == null or $signer.known { return false }
            printRepoHeading $repo
            printBranchHeading (repoBranch $repo)
            printHistoryCommit $repo "A" (historyCommits $repo [ $head ] | get 0) --diff short
            if not (is-terminal --stdin) {
                print -e $"($REPORT_COLOR.yellowBold)($repo): the last commit has no known signature; cfg commit in a terminal signs the history under it($REPORT_COLOR.reset)"
                return false
            }
            let reply = (input "Nothing to commit. Sign the history under this commit? [y/N]: " | str lowercase)
            if $reply not-in [ "y" "ye" "yes" ] or not (confirmHuman "sign the history?") { return false }
            requireHostKey
            gitSafe $repo commit --quiet --allow-empty -m $"${vars.host}: accepted ($head | str substring 0..7)"
            true
        }
        # --local: the sync before the commit was stopped, so nothing is pushed
        # --diff: show the lines of the commit made here (cfg commit --diff); "no" or nothing: only its files
        def commitAndPush [repo: string, message: string, remoteDiff?: record, --specs: any, --no-add, --local, --diff: string] {
            let lines = if $diff in [ null "no" ] { null } else { $diff }
            let changes = (commitRepo $repo $message $specs --no-add=$no_add)
            let branch = (repoBranch $repo)
            # the commit made here, kept here
            let kept = { |reason: string|
                if $changes.committed {
                    printRepoHeading $repo
                    printBranchHeading $branch
                    printLocalDiff $repo $changes.files (historyCommits $repo [ $changes.hash ]) --diff $lines
                }
                if $reason == "held" { warnHeld $repo } else { print -e $"($REPORT_COLOR.yellowBold)($repo): not pushed; cfg sync goes on from here($REPORT_COLOR.reset)" }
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
                let result = ($pushed | merge { pushedDiff: $lines, localFiles: $changes.files, remoteDiff: $remoteDiff, pushed: (if $changes.committed { historyCommits $repo [ $changes.hash ] } else { [] }) })
                printRepoHeading $repo
                printBranchResult $repo $branch $result
                if ($commits | is-not-empty) or $changes.committed { print -e $"($REPORT_COLOR.yellowBold)($repo): not pushed($REPORT_COLOR.reset)" }
                return true
            }
            let pending = if $pushed.state == "pushed" or $pushed.state == "offline" { $commits } else { [] }
            let state = if ($remoteDiff != null) and not $remoteDiff.kept { "rewritten" } else { $pushed.state }
            let state = if $state == "offline" { "local-ahead" } else { $state }
            let result = { state: $state, branch: $branch, diff: $remoteDiff, localFiles: $changes.files, pushed: $pending, pushedDiff: $lines }
            if (branchHasReport $result) { printRepoHeading $repo }
            printBranchResult $repo $branch $result
        }
        # commit message format: "<HOST>: <message>" (or "Commit <date>" when no message is given)
        def buildMessage [message?: string] {
            $"${vars.host}: " + if ($message | is-empty) { $"Commit (date now | format date '%Y-%m-%d %H:%M:%S %:z')" } else { $message }
        }
''
