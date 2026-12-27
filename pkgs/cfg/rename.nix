{ vars }:
''
        # The message is every word without a flag. -N: the commit N before the last one; without it the last.
        # One repository at a time: common follows when it has the commit of the same name, unless --single.
        const RENAME_USAGE = "Usage: cfg rename <message> [-N] [--hosts (-h) <host|cur|com|path>] [--single (-s)]"
        def rewriteCommitHistory [repo: string, target: string, message: string] {
            let head = (gitOut $repo rev-parse HEAD)
            if (gitSafe $repo merge-base --is-ancestor $target $head | complete | get exit_code) != 0 { error make { msg: $"($repo): rename target is not an ancestor of HEAD" } }
            let targetParents = (gitOut $repo rev-list --parents -n 1 $target | split row " ")
            if ($targetParents | length) > 2 { error make { msg: $"($repo): cannot rename a merge commit" } }
            let merges = (gitSafe $repo rev-list --merges $"($target)..($head)" | complete | get stdout | lines)
            if ($merges | is-not-empty) { error make { msg: $"($repo): cannot rename across merge commits" } }
            let parentResult = (gitSafe $repo rev-parse -q --verify $"($target)^" | complete)
            let parent = if $parentResult.exit_code == 0 { $parentResult.stdout | str trim } else { "" }
            let targetMessage = ($message + "\n")
            mut newHead = (historyCommit $repo $target $parent $targetMessage)
            let later = (gitSafe $repo rev-list --reverse $"($target)..($head)" | complete | get stdout | lines)
            for old in $later {
                $newHead = (historyCommit $repo $old $newHead)
            }
            gitSafe $repo update-ref HEAD $newHead $head
            $newHead
        }
        def --wrapped "cfg rename" [...args: string] {
            let given = (readArguments --back $args {} { single: [ "--single" "-s" ], no_lock: [ "--no-lock" ] } { hosts: [ "--hosts" "-h" ] })
            if ($given.words | is-empty) { error make { msg: $RENAME_USAGE } }
            let message = ($given.words | str join " ")
            let distance = ($given.back | default 0)
            let single = ($given.single? | default false)
            let targets = (hostsRepos $given.hosts? | default [ (currentRepo --single=$single) ])
            if ($targets | length) > 1 { error make { msg: "rename works in one repository at a time: --hosts takes one name here" } }
            let target = ($targets | first)
            let common = "${vars.configPath}/common"
            # --single: common is neither locked, synced nor renamed, unless it is the one named
            let repos = if $single { [ $target ] } else { configRepos }
            if not ($given.no_lock? | default false) {
                withRepoLocks wait "cfg rename" $repos rename --no-lock ...$args
            }
            checkNoForeign
            let newMsg = (buildMessage $message)

            # sync first, so the last commit and the lease are fresh
            syncBeforeLocalChange $target | ignore
            if $target != $common and not $single { syncBeforeLocalChange $common | ignore }

            let targetRevision = if $distance == 0 {
                gitOut $target rev-parse HEAD
            } else {
                let result = (gitSafe $target rev-parse -q --verify $"HEAD~($distance)" | complete)
                if $result.exit_code != 0 { error make { msg: $"($target): no commit -($distance): it is outside the history" } }
                $result.stdout | str trim
            }
            let old = (gitOut $target log -1 --format=%s $targetRevision)
            if $old == $newMsg {
                print "Same name"
                return
            }
            let commonRevision = if $distance == 0 {
                gitOut $common rev-parse HEAD
            } else {
                let result = (gitSafe $common rev-parse -q --verify $"HEAD~($distance)" | complete)
                if $result.exit_code == 0 { $result.stdout | str trim } else { null }
            }
            let commonOld = if $commonRevision == null {
                ""
            } else {
                gitOut $common log -1 --format=%s $commonRevision
            }
            let withCommon = $target == $common or (not $single and $commonOld == $old)

            if not (is-terminal --stdin) { error make { msg: "rename asks before it rewrites a commit: run it in a terminal" } }
            # which commit: -N is easy to get wrong
            print $"($targetRevision | str substring 0..7)  (cleanDiagnostic $old)\n      ->  (cleanDiagnostic $newMsg)"
            if $withCommon and $target != $common { print $"Will be renamed in ($target | path basename) + common" } else { print $"Will be renamed only in ($target | path basename)" }
            if not (askYes "Rename?") { return }

            mut targetRelocked = false
            if $withCommon {
                let oldCommonRev = (gitOut $common rev-parse HEAD)  # common's hash before the rewrite
                if $distance == 0 {
                    # amend needs --allow-empty: the last commit may carry no changes
                    silent { gitSafe $common commit --amend --allow-empty -m $newMsg }
                } else {
                    rewriteCommitHistory $common $commonRevision $newMsg
                }
                # a rejected push stops the rename instead of retrying with half-renamed repos
                if (repoHeld $common) { warnHeld $common } else { repoPush $common --no-retry }
                if not $single {
                    for repo in (hostRepos) {
                        # repos still locked on the old common rev get their lock bumped
                        if (lockedRev $repo) == $oldCommonRev {
                            if (repoHeld $repo) { checkRepoState $repo | ignore }
                            updateCommonLock $repo
                            # target's new lock goes into its amend below; other repos get their own commit
                            if $repo != $target { commitAndPush $repo $"${vars.host}: Common flake has been updated" --specs [ "flake.lock" ] | ignore } else { $targetRelocked = true }
                        }
                    }
                }
            }
            if $target != $common {
                if $distance == 0 {
                    # only an uncommitted lock change gets staged into the amend
                    if not ((gitSafe $target status --porcelain -- flake.lock | complete | get stdout) | is-empty) { gitSafe $target add flake.lock }
                    # same --allow-empty reason as above
                    silent { gitSafe $target commit --amend --allow-empty -m $newMsg }
                } else {
                    rewriteCommitHistory $target $targetRevision $newMsg
                    if $targetRelocked and not ((gitSafe $target status --porcelain -- flake.lock | complete | get stdout) | is-empty) {
                        gitSafe $target add flake.lock
                        silent { gitSafe $target commit --only -m $"${vars.host}: Common flake has been updated" -- flake.lock }
                    }
                }
                if (repoHeld $target) { warnHeld $target } else { repoPush $target --no-retry }
            }
            repairRepoPerms $repos
        }
''
