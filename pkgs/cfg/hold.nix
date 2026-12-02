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
        def changeHold [target: string, hold: bool, --no-lock] {
            let repos = (holdTargets $target)
            let action = if $hold { "hold" } else { "unhold" }
            if not $no_lock { withRepoLocks wait $"cfg ($action)" $repos $action $target --no-lock }
            if not (confirmHuman $"($action) sync for ($target)?") { exit 1 }
            ^${bin.mkdir} -p -m 0700 -- $HOLD_DIR
            let actor = ($env.SUDO_USER? | default "root")
            for repo in $repos {
                let marker = (holdPath $repo)
                if $hold {
                    $"($actor) (date now | format date '%Y-%m-%dT%H:%M:%S%:z')" | save --force $marker
                } else if ($marker | path exists) { rm $marker }
                let message = $"($repo): sync (if $hold { 'held' } else { 'resumed' }) by ($actor)"
                ^${bin.logger} -t nixos-config -- $message
                print $message
            }
        }
        def "main hold" [target?: string, --no-lock] {
            if $target == null {
                configRepos | each { |repo|
                    let marker = (holdPath $repo)
                    { repository: ($repo | path basename), held: ($marker | path exists), since: (if ($marker | path exists) { open --raw $marker } else { "" }) }
                }
            } else { changeHold $target true --no-lock=$no_lock }
        }
        def "main unhold" [target: string, --no-lock] {
            changeHold $target false --no-lock=$no_lock
        }
''
