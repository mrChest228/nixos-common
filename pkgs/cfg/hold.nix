{ bin }:
''
        const HOLD_DIR = "/var/lib/nixos-config/holds"
        def holdPath [repo: string] {
            [$HOLD_DIR ($repo | path basename)] | path join
        }
        def repoHeld [repo: string] {
            holdPath $repo | path exists
        }
        # who holds the repository and since when, as written by cfg hold: "<user> <time>"
        def holdNote [repo: string] {
            let note = (open --raw (holdPath $repo) | str trim | split row " ")
            { by: $note.0, since: ($note | get -o 1 | default "") }
        }
        def warnHeld [repo: string] {
            print -e $"($REPORT_COLOR.yellowBold)($repo): repo on hold by ((holdNote $repo).by), not pushed($REPORT_COLOR.reset)"
        }
        # What stops a sync without being a fault: a conflict with remote, remote changes to files edited
        # here, or the branch deleted on remote. Shown as a report; true when the error was one of them.
        def printSyncStop [repo: string, error: record] {
            let text = ($error.msg? | default $"($error)")
            let conflict = (conflictOf $text)
            if $conflict != null {
                printRepoHeading $repo
                printBranchHeading (repoBranch $repo)
                printConflict $repo $conflict
            } else if ($text | str contains "uncommitted changes here") or ($text | str contains "was deleted on remote") {
                print -e $"($REPORT_COLOR.yellowBold)($text)($REPORT_COLOR.reset)"
            } else {
                return false
            }
            true
        }
        # --local: such a stop does not stop the caller, which goes on without the remote, as on a held repository
        def syncBeforeLocalChange [repo: string, --pause, --local] {
            if (repoHeld $repo) {
                checkRepoState $repo | ignore
                return { online: false }
            }
            try { repoSync $repo --pause=$pause } catch { |e|
                if not (printSyncStop $repo $e) { error make { msg: ($e.msg? | default $"($e)") } }
                if not $local { exit 1 }
                { online: false, blocked: true }
            }
        }
        def holdTargets [target: string] {
            if $target == "all" { return (configRepos | where { |r| ($r | path join ".git" | path exists) }) }
            if ($target | str contains "/") or $target == "." {
                let path = ($target | path expand)
                if not ($path | path exists) { error make { msg: $"($target): path does not exist" } }
                let repo = (repoFromPath $path)
                if $repo == null { error make { msg: $"($target): not inside a config repository" } }
                return [ $repo ]
            }
            [ (hostRepo $target) ]
        }
        def changeHold [targets: list<string>, hold: bool, --no-lock] {
            let repos = (if ($targets | is-empty) { [ (currentRepo --single) ] } else { $targets | each { |target| holdTargets $target } | flatten | uniq })
            let action = if $hold { "hold" } else { "unhold" }
            if not $no_lock {
                withRepoLocks wait $"cfg ($action)" $repos $action ...$repos --no-lock
            }
            let names = ($repos | each { |repo| $repo | path basename } | str join ", ")
            if not (confirmHuman $"($action) sync for ($names)?") { exit 1 }
            ^${bin.mkdir} -p -m 0700 -- $HOLD_DIR
            let actor = ($env.SUDO_USER? | default "root")
            for repo in $repos {
                let marker = (holdPath $repo)
                if $hold {
                    # an existing marker keeps its time: the reminders count from the first hold
                    if not ($marker | path exists) { $"($actor) (date now | format date '%Y-%m-%dT%H:%M:%S%:z')" | save $marker }
                } else if ($marker | path exists) { rm $marker }
                clearNotice $"($repo | path basename).hold"
                let message = $"($repo): sync (if $hold { 'held' } else { 'resumed' }) by ($actor)"
                ^${bin.logger} -t nixos-config -- $message
                print $message
            }
        }
        const HOLD_USAGE = "Usage: cfg hold | unhold [. | <path> | <host> | all | com | cur]...\n       cfg hold-list\n       cfg perms [--hosts (-h) <host|cur|com|path>...]"
        # No target: the repository of the current directory, this host's outside of them all.
        def "cfg hold" [...targets: string, --no-lock] {
            changeHold $targets true --no-lock=$no_lock
        }
        def "cfg unhold" [...targets: string, --no-lock] {
            changeHold $targets false --no-lock=$no_lock
        }
        # Usage: cfg hold-list — the held repositories. A command of its own, so that every word after
        # `cfg hold` stays a target and a repository may be named "list"
        def "cfg hold-list" [] {
            configRepos | where { |repo| repoHeld $repo } | each { |repo|
                let note = (holdNote $repo)
                { repository: ($repo | path basename), by: $note.by, since: $note.since }
            }
        }
''
