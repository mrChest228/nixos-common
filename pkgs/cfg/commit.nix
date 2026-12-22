{ vars }:
''
        # The message is the one word before the flags; without it the commit is named
        # "<HOST>: Commit <date and time>" (buildMessage). -p: only these files, directories and masks, every
        # word up to the next flag or the end (cfg status lists what changed).
        # --diff is "no" unless given: the commit is made without a question, so the lines would be shown when
        # nothing can be done about them. cfg status -d short shows them before, cfg status -0 the commit after.
        # What stops the sync before the commit (a conflict with remote, remote changes to files that stay
        # uncommitted) does not stop the commit: it is made and kept here until cfg sync.
        const COMMIT_USAGE = "Usage: cfg commit [message] [--paths (-p) <paths...>] [--host (-h) <host|cur|com|path>] [--all (-a)] [--single (-s)] [--no-add (-n)] [--diff (-d) <no|short|full>]"
        # --wrapped: -p takes a list, which a Nushell flag cannot, so the words are read by readArguments
        def --wrapped "main commit" [...args: string] {
            let given = (readArguments $args { host: [ "--host" "-h" ], diff: [ "--diff" "-d" ] } { all: [ "--all" "-a" ], single: [ "--single" "-s" ], no_add: [ "--no-add" "-n" ], no_lock: [ "--no-lock" ], help: [ "--help" ] } { paths: [ "--paths" "-p" ] })
            if ($given.help? | default false) { print $COMMIT_USAGE; return }
            let host = $given.host?
            let all = ($given.all? | default false)
            let single = ($given.single? | default false)
            let no_add = ($given.no_add? | default false)
            let no_lock = ($given.no_lock? | default false)
            if $all and $single { error make { msg: "--all and --single can't be used together" } }
            let diff = (diffMode $given.diff? "no")
            if ($given.words | length) > 1 { error make { msg: $"one message, in quotes if it has spaces; paths go after -p: cfg commit \"($given.words | str join ' ')\" or cfg commit \"($given.words.0)\" -p ($given.words | skip 1 | each { |word| if ($word | str starts-with '-') { $'./($word)' } else { $word } } | str join ' ')" } }
            # -p takes a file as it is in the directory, -n what is staged of it: Git cannot commit one staged file alone
            if $no_add and $given.paths? != null { error make { msg: "-n with -p: -p commits the files as they are now, not what is staged of them; use one of the two" } }
            if $given.paths? == [] { error make { msg: "-p needs paths: cfg commit [message] -p <paths...>" } }
            let message = ($given.words | get -o 0 | if ($in | is-empty) { null } else { $in })
            let base = if $host == null { $env.PWD } else { hostRepo $host }
            let paths = ($given.paths? | default [] | each { |path| $base | path join $path | path expand })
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
                # the same command under the locks; the paths are absolute by now
                withRepoLocks wait "cfg commit" $touched commit ...(if $message == null { [] } else { [ $message ] }) --no-lock ...$flags ...(if ($paths | is-empty) { [] } else { [ "--paths" ...$paths ] })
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
