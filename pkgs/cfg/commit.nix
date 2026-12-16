{ vars }:
''
        # Usage: cfg commit [message] [--host (-h) <host|cur|com>] [--all (-a)] [--single (-s)] [--no-add (-n)] [--diff (-d)]
        # --diff: the changed lines under each file of the new commit, except the files of cfg.diffIgnore
        def "main commit" [message?: string, --host(-h): string, --all(-a), --single(-s), --no-add(-n), --diff(-d), --no-lock] {
            if $all and $single { error make { msg: "--all and --single can't be used together" } }
            let target = (currentRepo $host --single=$single)
            let common = "${vars.configPath}/common"
            let doCommon = not ($single and $target != $common)
            let repos = if $target == $common { [] } else if $all { hostRepos } else { [ $target ] }
            let touched = (if $doCommon { [ $common ] } else { [] }) ++ $repos
            if not $no_lock {
                let flags = ([
                    [ "--host" ($target | path basename) ]
                    (if $all { [ "--all" ] } else { [] })
                    (if $single { [ "--single" ] } else { [] })
                    (if $no_add { [ "--no-add" ] } else { [] })
                    (if $diff { [ "--diff" ] } else { [] })
                ] | flatten)
                let msgArgs = if $message == null { [] } else { [ "--" $message ] }
                withRepoLocks wait "cfg commit" $touched commit --no-lock ...$flags ...$msgArgs
            }
            checkNoForeign
            let msg = (buildMessage $message)
            mut anyPrinted = false

            if $doCommon {
                let sync = (syncBeforeLocalChange $common --pause)
                if $sync.online { clearCatastropheMarker $common (repoBranch $common) }
                let printed = (commitAndPush $common $msg $sync.diff? --no-add=$no_add --patch=$diff)
                $anyPrinted = $anyPrinted or $printed
            }

            if $target == $common {
                repairRepoPerms $touched
                if not $anyPrinted { printEverythingUpToDate }
                return
            }

            for repo in $repos {
                let sync = (syncBeforeLocalChange $repo --pause)
                if $sync.online { clearCatastropheMarker $repo (repoBranch $repo) }
                # re-lock only when common's HEAD actually moved
                if not $single and (lockedRev $repo) != (gitOut $common rev-parse HEAD) {  # common's current commit
                    updateCommonLock $repo
                }
                let printed = (commitAndPush $repo (if $all and $repo != $target { $"${vars.host}: Common flake has been updated" } else { $msg }) $sync.diff? --no-add=$no_add --patch=$diff)
                $anyPrinted = $anyPrinted or $printed
            }
            repairRepoPerms $touched
            if not $anyPrinted { printEverythingUpToDate }
        }
''
