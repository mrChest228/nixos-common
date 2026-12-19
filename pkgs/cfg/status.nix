{ vars }:
''
        # Usage: cfg status [paths...] [--host (-h) <host|cur|com>] [--all (-a)] [--diff (-d)] [--full (-f)]
        # What is changed and not committed: under the given files and directories, else in the repository of
        # --host, else in the one the current directory is in, else in this host's. --all: in every repository.
        # --diff: the changed lines too, as cfg sync and cfg commit --diff print them; a file with a conflict
        # shows its three versions. --full: no limit on the lines of a file. Reads only: no lock, no network.
        # the branch being rebased has no HEAD of its own until the rebase ends
        def statusBranch [repo: string] {
            let branch = (repoBranch $repo)
            if $branch != "" { return $branch }
            try { open --raw ([ (gitDirectory $repo) "rebase-merge" "head-name" ] | path join) | str trim | str replace "refs/heads/" "" } catch { "no branch" }
        }
        def "main status" [...paths: string, --host(-h): string, --all(-a), --diff(-d), --full(-f)] {
            let picked = (pathSpecs $paths)
            let repos = if ($paths | is-not-empty) { $picked | columns } else if $all { configRepos } else { [ (currentRepo $host --single) ] }
            mut printed = false
            for repo in $repos {
                let specs = ($picked | get -o $repo | default [])
                let files = (worktreeFiles $repo $specs)
                let state = ([ (repoOperation $repo (gitDirectory $repo)) (if (repoHeld $repo) { $"on hold by ((holdNote $repo).by)" } else { null }) ] | compact)
                if ($files | is-empty) and ($state | is-empty) { continue }
                $printed = true
                printRepoHeading $repo
                print $"($REPORT_INDENT.branch)($REPORT_COLOR.branch)(statusBranch $repo):($REPORT_COLOR.reset)(if ($state | is-empty) { "" } else { $"  ($REPORT_COLOR.yellowBold)($state | str join ', ')($REPORT_COLOR.reset)" })"
                let rows = if $diff { worktreePatch $repo $specs --full=$full } else { {} }
                for file in $files {
                    printFileLine $REPORT_INDENT.section (if $file.letter == "?" { "A" } else { $file.letter }) $file.path $file.date
                    if not $diff { continue }
                    let full = ([ $repo $file.name ] | path join)
                    if $file.letter == "U" and ($full | path type) == "file" {
                        printConflictRows (conflictBlocks (open --raw $full)).rows $REPORT_INDENT.item
                    } else {
                        printHunkRows ($rows | get -o $file.name | default []) $REPORT_INDENT.item
                    }
                }
            }
            if not $printed { print $"($REPORT_COLOR.darkGray)nothing to commit($REPORT_COLOR.reset)" }
        }
''
