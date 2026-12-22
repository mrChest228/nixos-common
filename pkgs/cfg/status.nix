{ vars }:
''
        # cfg status: what is changed and not committed: under the given files and directories, else in the
        # repository of --host, else in the one the current directory is in, else in this host's. --all: in every repository.
        # cfg status -N: the commit N before the last one of the branch (-0 is the last one, as in cfg rename), with its lock
        # changes and files; --branch: of that branch instead of the checked-out one.
        # Above the files, as in the report of cfg sync: "remote", the commits downloaded by the last sync and
        # not taken into the branch (not signed by a known host, in conflict, on hold); "local", the commits not
        # yet on remote, and the files.
        # --diff: the changed lines too (DIFF_MODES); a file with a conflict shows its three versions.
        # "no" unless given for what is not committed, "short" for a commit. Reads only: no lock, no network.
        const STATUS_USAGE = "Usage: cfg status [paths...] [-N] [--branch (-b) <branch>] [--host (-h) <host|cur|com|path>] [--all (-a)] [--diff (-d) <no|short|full>]"
        # the branch being rebased has no HEAD of its own until the rebase ends
        def statusBranch [repo: string] {
            let branch = (repoBranch $repo)
            if $branch != "" { return $branch }
            try { open --raw ([ (gitDirectory $repo) "rebase-merge" "head-name" ] | path join) | str trim | str replace "refs/heads/" "" } catch { "no branch" }
        }
        # one commit of each repository: `back` commits from the end of `branch` (null: the checked-out one)
        def statusCommit [repos: list<string>, back: int, branch: any, diff: string] {
            for repo in $repos {
                let name = ($branch | default (statusBranch $repo))
                let found = (gitSafe $repo rev-parse -q --verify $"($branch | default HEAD)~($back)^{commit}" | complete)
                printRepoHeading $repo
                printBranchHeading $name
                if $found.exit_code != 0 {
                    print $"($REPORT_INDENT.item)($REPORT_COLOR.darkGray)no commit -($back) here($REPORT_COLOR.reset)"
                } else {
                    printHistoryCommit $repo "A" (historyCommits $repo [ ($found.stdout | str trim) ] | get 0) --diff $diff
                }
            }
        }
        # The commits of the checked-out branch that the last sync left on one side only, oldest first:
        # remote: downloaded, not in the branch; local: in the branch, not on remote as it was downloaded.
        def notSynced [repo: string] {
            let fetched = $"($FETCHED_REFS)(repoBranch $repo)"
            if (gitSafe $repo rev-parse -q --verify $fetched | complete | get exit_code) != 0 { return { remote: [], local: [] } }
            let commits = { |range: string| historyCommits $repo (gitSafe $repo rev-list --reverse $range | complete | get stdout | lines) }
            { remote: (do $commits $"HEAD..($fetched)"), local: (do $commits $"($fetched)..HEAD") }
        }
        # --wrapped: Nushell would refuse -1 as a flag it does not know, so the words are read by readArguments
        def --wrapped "main status" [...args: string] {
            let given = (readArguments $args { host: [ "--host" "-h" ], diff: [ "--diff" "-d" ], branch: [ "--branch" "-b" ] } { all: [ "--all" "-a" ], help: [ "--help" ] })
            if ($given.help? | default false) { print $STATUS_USAGE; return }
            let paths = $given.words
            let host = $given.host?
            let all = ($given.all? | default false)
            let diff = (diffMode $given.diff? (if $given.back == null { "no" } else { "short" }))
            if $given.back == null and $given.branch? != null { error make { msg: "--branch goes with a commit: cfg status -0 --branch <branch>" } }
            if $given.back != null and ($paths | is-not-empty) { error make { msg: "a commit is shown whole: no paths with -N" } }
            if $given.back != null { return (statusCommit (if $all { configRepos } else { [ (currentRepo $host --single) ] }) $given.back $given.branch? $diff) }
            let picked = (pathSpecs $paths $host)
            let repos = if ($paths | is-not-empty) { $picked | columns } else if $all { configRepos } else { [ (currentRepo $host --single) ] }
            mut printed = false
            for repo in $repos {
                let specs = ($picked | get -o $repo | default [])
                let files = (worktreeFiles $repo $specs)
                let state = ([ (repoOperation $repo (gitDirectory $repo)) (if (repoHeld $repo) { $"on hold by ((holdNote $repo).by)" } else { null }) ] | compact)
                let moved = if ($paths | is-empty) { notSynced $repo } else { { remote: [], local: [] } }
                if ($files | is-empty) and ($state | is-empty) and ($moved.remote | is-empty) and ($moved.local | is-empty) { continue }
                $printed = true
                printRepoHeading $repo
                print $"($REPORT_INDENT.branch)($REPORT_COLOR.branch)(statusBranch $repo):($REPORT_COLOR.reset)(if ($state | is-empty) { "" } else { $"  ($REPORT_COLOR.yellowBold)($state | str join ', ')($REPORT_COLOR.reset)" })"
                if ($moved.remote | is-not-empty) {
                    printSectionHeading "remote"
                    for commit in $moved.remote { printHistoryCommit $repo "A" $commit --diff $given.diff? }
                }
                if ($moved.local | is-not-empty) or (($moved.remote | is-not-empty) and ($files | is-not-empty)) { printSectionHeading "local" }
                for commit in $moved.local { printHistoryCommit $repo "A" $commit --diff $given.diff? }
                let rows = if $diff == "no" { {} } else { worktreePatch $repo $specs --full=($diff == "full") }
                for file in $files {
                    printFileLine $REPORT_INDENT.section (if $file.letter == "?" { "A" } else { $file.letter }) $file.path $file.date
                    if $diff == "no" { continue }
                    let full = ([ $repo $file.name ] | path join)
                    if $file.letter == "U" and ($full | path type) == "file" {
                        printConflictRows (conflictBlocks --merged=(([ (gitDirectory $repo) MERGE_HEAD ] | path join | path exists)) (readable (open --raw $full))).rows $REPORT_INDENT.item --full=($diff == "full")
                    } else {
                        printHunkRows ($rows | get -o $file.name | default []) $REPORT_INDENT.item
                    }
                }
            }
            if not $printed { print $"($REPORT_COLOR.darkGray)nothing to commit($REPORT_COLOR.reset)" }
        }
''
