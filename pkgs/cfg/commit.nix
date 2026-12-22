{ vars }:
''
        # Usage: cfg commit [message] [--host (-h) <host|cur|com|path>] [--all (-a)] [--single (-s)] [--no-add (-n)] [--diff (-d) <no|short|full>]
        #        cfg commit [-m <message>] <paths...>   only these files and directories (cfg status lists what changed)
        # Without a message the commit is named "<HOST>: Commit <date and time>" (buildMessage).
        # Words without -m: one word that is not a path is the message. Words that all are paths (a file or a
        # directory of a config repository, a mask) are what to commit, under the automatic name. Anything
        # else needs -m. A word that is a config repository itself stands for --host: cfg commit /etc/nixos/VICTUS
        # commits that host and common, as cfg commit --host VICTUS does.
        # --diff is "no" unless given: the commit is made without a question, so the lines would be shown when
        # nothing can be done about them. cfg status -d short shows them before, cfg status -0 the commit after.
        # What stops the sync before the commit (a conflict with remote, remote changes to files that stay
        # uncommitted) does not stop the commit: it is made and kept here until cfg sync.
        def "main commit" [...words: string, --message(-m): string, --host(-h): string, --all(-a), --single(-s), --no-add(-n), --diff(-d): string, --no-lock, --paths] {
            if $all and $single { error make { msg: "--all and --single can't be used together" } }
            let diff = (diffMode $diff "no")
            let base = if $host == null { $env.PWD } else { hostRepo $host }
            # a word that is a config repository: the --host of this commit (quotes change nothing, the word arrives without them)
            let roots = if $paths { [] } else { $words | where { |word| let full = ($base | path join $word | path expand); ($full | path exists) and (repoFromPath $full | default "" | path expand) == $full } }
            if ($roots | length) > 1 or (($roots | is-not-empty) and $host != null) { error make { msg: "one repository at a time: cfg commit --host <host|cur|com|path>, or --all" } }
            let host = if ($roots | is-empty) { $host } else { $base | path join $roots.0 | path expand }
            let words = ($words | where { |word| $word not-in $roots })
            let isPath = { |word: string| let full = ($base | path join $word | path expand); ($word =~ '[*?]') or (($full | path exists) and (repoFromPath $full) != null) }
            # --paths: how the command passes its arguments to itself under the locks, the message first ("": none)
            let allPaths = not $paths and ($words | is-not-empty) and ($words | all { |word| do $isPath $word })
            if not $paths and $message == null and ($words | length) > 1 and not $allPaths { error make { msg: "several arguments: give the message with -m, the rest are the paths to commit" } }
            let given = if $paths { $words | skip 1 } else if $message != null or $allPaths { $words } else { [] }
            let message = if $paths { $words.0 | if $in == "" { null } else { $in } } else if $allPaths { $message } else { $message | default ($words | get -o 0) }
            let paths = ($given | each { |path| $base | path join $path | path expand })
            let target = (currentRepo $host --single=$single)
            let common = "${vars.configPath}/common"
            let doCommon = not ($single and $target != $common)
            let repos = if $target == $common { [] } else if $all { hostRepos } else { [ $target ] }
            let touched = (if $doCommon { [ $common ] } else { [] }) ++ $repos
            let picked = (pathSpecs $paths $host)
            for repo in ($picked | columns) {
                if $repo not-in $touched { error make { msg: $"($repo) is not committed by this command; see --host" } }
            }
            if not $no_lock {
                let flags = ([
                    [ "--host" ($target | path basename) ]
                    (if $all { [ "--all" ] } else { [] })
                    (if $single { [ "--single" ] } else { [] })
                    (if $no_add { [ "--no-add" ] } else { [] })
                    [ "--diff" $diff ]
                ] | flatten)
                withRepoLocks wait "cfg commit" $touched commit --no-lock --paths ...$flags -- ($message | default "") ...$paths
            }
            checkNoForeign
            # read by printLocalDiff, which prints the commits made and pushed here
            if $diff != "no" { $env.CFG_COMMIT_DIFF = $diff }
            let msg = (buildMessage $message)
            # with paths, a repository none of them is in commits nothing
            let specs = { |repo: string| if ($paths | is-empty) { null } else { $picked | get -o $repo | default [] } }
            mut anyPrinted = false

            if $doCommon {
                let sync = (syncBeforeLocalChange $common --pause --local)
                if $sync.online { clearCatastropheMarker $common (repoBranch $common) }
                let printed = (commitAndPush $common $msg $sync.diff? --specs (do $specs $common) --no-add=$no_add --local=($sync.blocked? | default false))
                $anyPrinted = $anyPrinted or $printed
            }

            if $target == $common {
                repairRepoPerms $touched
                if not $anyPrinted { printEverythingUpToDate }
                return
            }

            for repo in $repos {
                let sync = (syncBeforeLocalChange $repo --pause --local)
                if $sync.online { clearCatastropheMarker $repo (repoBranch $repo) }
                # re-lock only when common's HEAD actually moved
                let relock = not $single and (lockedRev $repo) != (gitOut $common rev-parse HEAD)  # common's current commit
                if $relock { updateCommonLock $repo }
                let chosen = (do $specs $repo)
                let chosen = if $chosen != null and $relock { $chosen | append "flake.lock" | uniq } else { $chosen }
                let printed = (commitAndPush $repo (if $all and $repo != $target { $"${vars.host}: Common flake has been updated" } else { $msg }) $sync.diff? --specs $chosen --no-add=$no_add --local=($sync.blocked? | default false))
                $anyPrinted = $anyPrinted or $printed
            }
            repairRepoPerms $touched
            if not $anyPrinted { printEverythingUpToDate }
        }
''
