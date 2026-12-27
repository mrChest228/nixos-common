{ vars }:
''
        # The message is every word outside --paths; without it the commit is named
        # "<HOST>: Commit <date and time>" (buildMessage). -p: only these files, directories and masks, every
        # word up to the next flag or the end (cfg status lists what changed). What is staged by hand: checkStaged.
        # --diff is "no" unless given: the commit is made without a question, so the lines would be shown when
        # nothing can be done about them. cfg status -d short shows them before, cfg status -0 the commit after.
        # What stops the sync before the commit (a conflict with remote, remote changes to files that stay
        # uncommitted) does not stop the commit: it is made and kept here until cfg sync.
        const COMMIT_USAGE = "Usage: cfg commit [message] [--paths (-p) <paths...>] [--hosts (-h) <host|cur|com|path>...] [--all (-a)] [--single (-s)] [--no-add (-n)] [--diff (-d) <no|short|full>]"
        # --wrapped: -p takes a list, which a Nushell flag cannot, so the words are read by readArguments
        def --wrapped "cfg commit" [...args: string] {
            let given = (readArguments $args { diff: [ "--diff" "-d" ] } { all: [ "--all" "-a" ], single: [ "--single" "-s" ], no_add: [ "--no-add" "-n" ], no_lock: [ "--no-lock" ], help: [ "--help" ] } { paths: [ "--paths" "-p" ], hosts: [ "--hosts" "-h" ] })
            if ($given.help? | default false) { print $COMMIT_USAGE; return }
            let all = ($given.all? | default false)
            let single = ($given.single? | default false)
            let no_add = ($given.no_add? | default false)
            let no_lock = ($given.no_lock? | default false)
            if $all and $single { error make { msg: "--all and --single can't be used together" } }
            let common = "${vars.configPath}/common"
            # the repositories of --hosts; without it the one the command runs in
            let named = (hostsRepos $given.hosts?)
            let targets = ($named | default [ (currentRepo --single=$single) ])
            let diff = (diffMode $given.diff? "no")
            if $given.paths? == [] { error make { msg: "-p needs paths: cfg commit [message] -p <paths...>" } }
            # the words without a flag are the message, joined with spaces
            let message = ($given.words | str join " " | if ($in | is-empty) { null } else { $in })
            # a path that is not absolute is looked for in every repository the command names
            let picked = (pathSpecs ($given.paths? | default []) (if $all { configRepos } else { $named }))
            # absolute: the command runs once more under the locks
            let paths = ($picked | items { |repo, specs| $specs | each { |spec| $repo | path join ($spec | str replace ":(glob)" "") } } | flatten)
            let doCommon = not $single or $common in $targets
            let repos = if $targets == [ $common ] { [] } else if $all { hostRepos } else { $targets | where { |repo| $repo != $common } }
            let touched = (if $doCommon { [ $common ] } else { [] }) ++ $repos
            for repo in ($picked | columns) {
                if $repo not-in $touched { error make { msg: $"($repo) is not committed by this command; see --hosts" } }
            }
            if not $no_lock {
                let flags = ([
                    [ "--hosts" ...($targets | path basename) ]
                    (if $all { [ "--all" ] } else { [] })
                    (if $single { [ "--single" ] } else { [] })
                    (if $no_add { [ "--no-add" ] } else { [] })
                    (if ($paths | is-empty) { [] } else { [ "--paths" ...$paths ] })
                    [ "--diff" $diff ]
                    # last and after "--": a message may start with a minus
                    (if $message == null { [] } else { [ "--" $message ] })
                ] | flatten)
                # the same command under the locks; the paths are absolute by now
                withRepoLocks wait "cfg commit" $touched commit --no-lock ...$flags
            }
            checkNoForeign
            let msg = (buildMessage $message)
            # with paths, a repository none of them is in commits nothing
            let found = (knownSpecs $picked)
            let specs = { |repo: string| if ($paths | is-empty) { null } else { $found | get -o $repo | default [] } }
            mut anyPrinted = false

            if $doCommon {
                let sync = (syncBeforeLocalChange $common --pause --local)
                if $sync.online { clearCatastropheMarker $common (repoBranch $common) }
                let printed = (commitAndPush $common $msg $sync.diff? --specs (do $specs $common) --no-add=$no_add --local=($sync.blocked? | default false) --diff $diff)
                $anyPrinted = $anyPrinted or $printed
            }

            if ($repos | is-empty) {
                repairRepoPerms $touched
                if not $anyPrinted { printEverythingUpToDate }
                return
            }

            for repo in $repos {
                let sync = (syncBeforeLocalChange $repo --pause --local)
                if $sync.online { clearCatastropheMarker $repo (repoBranch $repo) }
                # re-lock only when common's HEAD actually moved
                let locked = (lockedRev $repo)  # null: the repository does not take common as an input
                let relock = not $single and $locked != null and $locked != (gitOut $common rev-parse HEAD)
                if $relock { updateCommonLock $repo }
                let chosen = (do $specs $repo)
                let chosen = if $chosen != null and $relock { $chosen | append "flake.lock" | uniq } else { $chosen }
                let printed = (commitAndPush $repo (if $all and $repo not-in $targets { $"${vars.host}: Common flake has been updated" } else { $msg }) $sync.diff? --specs $chosen --no-add=$no_add --local=($sync.blocked? | default false) --diff $diff)
                $anyPrinted = $anyPrinted or $printed
            }
            repairRepoPerms $touched
            if not $anyPrinted { printEverythingUpToDate }
        }
''
