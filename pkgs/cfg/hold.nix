{ bin }:
''
        const HOLD_DIR = "/var/lib/nixos-config/holds"
        def holdPath [repo: string] {
            [$HOLD_DIR ($repo | path basename)] | path join
        }
        def repoHeld [repo: string] {
            holdPath $repo | path exists
        }
        def warnHeld [repo: string] {
            print -e $"($REPORT_COLOR.yellowBold)($repo): repo on hold, not pushed($REPORT_COLOR.reset)"
        }
        def syncBeforeLocalChange [repo: string, --pause] {
            if (repoHeld $repo) {
                checkRepoState $repo | ignore
                return { online: false }
            }
            repoSync $repo --pause=$pause
        }
        # --host: a repository name as is, for the names the grammar reserves (list, status, all)
        def holdTargets [target: string, --host] {
            if $host { return [ (hostRepo $target) ] }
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
        def changeHold [target: string, hold: bool, --host, --no-lock] {
            let repos = (holdTargets $target --host=$host)
            let action = if $hold { "hold" } else { "unhold" }
            if not $no_lock {
                let selection = if $host { [ "--host" $target ] } else { [ $target ] }
                withRepoLocks wait $"cfg ($action)" $repos $action ...$selection --no-lock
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
        def holdList [] {
            configRepos | each { |repo|
                let marker = (holdPath $repo)
                let note = (if ($marker | path exists) { open --raw $marker | str trim | split row " " } else { [ "" "" ] })
                { repository: ($repo | path basename), held: ($marker | path exists), by: $note.0, since: ($note | get -o 1 | default "") }
            }
        }
        # Usage: cfg hold [list|status | . | <path> | <repo> | all | com | cur] [--host (-h) <repo>]
        # No target: the repository of the current directory. `list` and `status` are words of the command; a
        # repository with such a name goes through --host (the shell removes quotes, cfg never sees them).
        def "main hold" [target?: string, --host(-h): string, --no-lock] {
            if ($host | is-not-empty) {
                if $target != null { error make { msg: "cfg hold: give a target or --host, not both" } }
                changeHold $host true --host --no-lock=$no_lock
            } else if $target in [ "list" "status" ] {
                holdList
            } else {
                changeHold ($target | default ".") true --no-lock=$no_lock
            }
        }
        def "main unhold" [target?: string, --host(-h): string, --no-lock] {
            if ($host | is-not-empty) {
                if $target != null { error make { msg: "cfg unhold: give a target or --host, not both" } }
                changeHold $host false --host --no-lock=$no_lock
            } else {
                changeHold ($target | default ".") false --no-lock=$no_lock
            }
        }
''
