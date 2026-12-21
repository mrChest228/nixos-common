{ vars }:
''
        # Usage: cfg commit [message] [--host (-h) <host|cur|com>] [--all (-a)] [--single (-s)] [--no-add (-n)]
        #        cfg commit -m <message> <paths...>   only these files and directories (cfg status lists what changed)
        # The commit is made without a question, so it prints no changed lines: cfg status --diff shows them before.
        # What stops the sync before the commit (a conflict with remote, remote changes to files that stay
        # uncommitted) does not stop the commit: it is made and kept here until cfg sync.
        def "main commit" [...words: string, --message(-m): string, --host(-h): string, --all(-a), --single(-s), --no-add(-n), --no-lock, --paths] {
            if $all and $single { error make { msg: "--all and --single can't be used together" } }
            # --paths: how the command passes its arguments to itself under the locks, the message first ("": none)
            if not $paths and $message == null and ($words | length) > 1 { error make { msg: "several arguments: give the message with -m, the rest are the paths to commit" } }
            # one word is the message; a path there is a forgotten -m, and would commit everything under that name
            if not $paths and $message == null and ($words | length) == 1 and ($words.0 | path expand | path exists) { error make { msg: $"($words.0) is a path: cfg commit -m <message> ($words.0)" } }
            let given = if $paths { $words | skip 1 } else if $message == null { [] } else { $words }
            let message = if $paths { $words.0 | if $in == "" { null } else { $in } } else { $message | default ($words | get -o 0) }
            let base = if $host == null { $env.PWD } else { hostRepo $host }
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
                ] | flatten)
                withRepoLocks wait "cfg commit" $touched commit --no-lock --paths ...$flags -- ($message | default "") ...$paths
            }
            checkNoForeign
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
