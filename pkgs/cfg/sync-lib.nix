{ vars, bin }:
''
        # the last commit downloaded for each branch, taken into the branch or not
        const FETCHED_REFS = "refs/cfg/fetched/"
        # Remote has no such branch, but this repository remembers it there (origin/<branch>): it was deleted on
        # remote. Nothing is lost: the branch is here, and so is origin/<branch>, the copy of what remote had.
        # -> the commit of that copy while the local branch has not taken it: the caller takes it like any
        #    commit from remote, and comes here again when it pushes;
        #    null once the branch may be pushed as a new one: a human said so in a terminal, and origin/<branch>
        #    is forgotten. Without a human an error: the push of this branch stops, the service writes it to
        #    the journal. A branch that never was on remote: null at once.
        def branchDeletedOnRemote [repo: string, branch: string] {
            let known = $"refs/remotes/origin/($branch)"
            if (gitSafe $repo rev-parse -q --verify $known | complete | get exit_code) != 0 { return null }
            if (gitSafe $repo merge-base --is-ancestor $known $"refs/heads/($branch)" | complete | get exit_code) != 0 { return (gitOut $repo rev-parse $known) }
            let stop = $"($repo)/($branch): the branch was deleted on remote; it is kept here"
            if not (is-terminal --stdin) { error make { msg: $"($stop); cfg sync in a terminal asks to push it back" } }
            printRepoHeading $repo
            printBranchHeading $branch
            print $"($REPORT_INDENT.section)($REPORT_COLOR.redBold)the branch was deleted on remote; it is kept here with all its commits($REPORT_COLOR.reset)"
            # "no" decides nothing: the branch stays here and the question comes back with the next cfg sync
            if not (askYes "Push the branch back?" --no) { error make { msg: $"($stop), not pushed back. To delete it here too: git -C ($repo) branch -D ($branch)" } }
            gitSafe $repo update-ref -d $known
            null
        }
        def fetchCandidate [repo: string, branch: string] {
            let result = (gitSafe $repo fetch --refmap= origin $"+refs/heads/($branch):refs/remotes/origin/candidate" | complete)
            if $result.exit_code == 0 {
                let candidate = (gitOut $repo rev-parse origin/candidate)
                # kept per branch for cfg status: what is downloaded stays visible when it is not taken
                gitSafe $repo update-ref $"($FETCHED_REFS)($branch)" $candidate
                { online: true, state: "fetched", candidate: $candidate }
            } else if (isNetworkError $result.stderr) {
                { online: false, state: "offline", stderr: $result.stderr }
            } else if ($result.stderr | str contains "couldn't find remote ref") {
                let kept = (branchDeletedOnRemote $repo $branch)
                if $kept == null { { online: true, state: "missing" } } else { { online: true, state: "fetched", candidate: $kept } }
            } else {
                error make { msg: $"($repo): fetch failed\n($result.stderr)" }
            }
        }
        def pushCandidate [repo: string, branch: string, source: string, accepted: string] {
            let lease = $"--force-with-lease=refs/heads/($branch):($accepted)"
            let result = (gitSafe $repo push $lease origin $"($source):refs/heads/($branch)" | complete)
            if $result.exit_code == 0 {
                # remote is now what was pushed: cfg status must not list it as local
                gitSafe $repo update-ref $"($FETCHED_REFS)($branch)" (gitOut $repo rev-parse $source)
                { online: true, state: "pushed" }
            } else if (isNetworkError $result.stderr) {
                print ($REPORT_COLOR.redBold + $repo + ": not pushed (offline), will be pushed later" + $REPORT_COLOR.reset)
                { online: false, state: "offline", stderr: $result.stderr }
            } else {
                { online: true, state: "rejected", stderr: $result.stderr }
            }
        }
        def branchResult [branch: string, online: bool, state: string] {
            { online: $online, state: $state, branch: $branch }
        }
        def branchReport [sync: record, pushed: record, branch: string, localFiles: list<record>, commits: list<record>] {
            let state = if $sync.state? == "rewritten" { "rewritten" } else if $pushed.state == "offline" { "local-ahead" } else { $pushed.state }
            { online: $pushed.online, state: $state, branch: $branch, stderr: $pushed.stderr?, diff: $sync.diff?, localFiles: $localFiles, pushed: (if $pushed.state in [ "pushed" "offline" ] { $commits } else { [] }) }
        }
        def catastropheResult [direction: string, branch: string, diff: record, accepted: string, candidate: string, localFiles?: any] {
            let result = { online: true, state: "catastrophe", direction: $direction, branch: $branch, diff: $diff, accepted: $accepted, candidate: $candidate }
            if $localFiles == null { $result } else { $result | upsert localFiles $localFiles }
        }
        # runs action per branch, collecting results; offline stops the repo (quietly for the service, which retries anyway)
        def runRepoBranches [repo: string, branches: list<string>, action: closure, --quiet] {
            mut ok = true
            mut results = []
            for branch in $branches {
                let result = (try {
                    do $action $repo $branch
                } catch { |e|
                    let detail = ($e.msg? | default $"($e)")
                    if $quiet { reportProblem $"($repo)/($branch)" (cleanDiagnostic ($detail | lines | first)) --quiet } else {
                        printRepoHeading $repo
                        printBranchHeading $branch
                    }
                    syncEvidence $repo $branch $detail --quiet=$quiet
                    null
                })
                if $result == null {
                    $ok = false
                } else if not $result.online {
                    syncEvidence $repo $branch $"Offline, sync skipped\n($result.stderr? | default "")" --quiet=$quiet
                    if not $quiet {
                        print $"($REPORT_COLOR.redBold)($repo)/($branch): offline, sync skipped($REPORT_COLOR.reset)"
                        $ok = false
                    }
                    break
                } else if $result.state in [ "catastrophe" "conflict" ] {
                    if $quiet and $result.state == "conflict" { reportProblem $"($repo)/($branch)" $"conflict in ($result.conflict.files | get path | str join ', ')" --quiet }
                    $ok = false
                } else {
                    clearCatastropheMarker $repo $branch
                }
                if $result != null and $result.online { $results = ($results | append { branch: $branch, result: $result }) }
            }
            { ok: $ok, results: $results }
        }
        def pushHistoryState [repo: string, accepted: string, candidate: string, onRewrite: any] {
            let diff = if $accepted == "" { null } else { historyDiff $repo $accepted $candidate }
            let invalid = ($diff != null) and not $diff.kept
            let rewritten = $invalid and $onRewrite != null and (do $onRewrite $accepted $candidate)
            { diff: $diff, catastrophe: ($invalid and not $rewritten) }
        }
        def repoBranches [repo: string] {
            gitOut $repo for-each-ref '--format=%(refname:short)' refs/heads/ | lines
        }
        def repoHasPendingRefs [repo: string] {
            let refs = (gitOut $repo for-each-ref '--format=%(refname) %(objectname)' refs/heads/ refs/remotes/origin/ | lines | split column " " ref oid)
            $refs | where { |r| $r.ref | str starts-with "refs/heads/" } | any { |local|
                let tracking = ($local.ref | str replace "refs/heads/" "refs/remotes/origin/")
                ($refs | where ref == $tracking | get -o 0.oid) != $local.oid
            }
        }
        def updateRemoteBranchRef [repo: string, branch: string, rev: string] {
            let ref = $"refs/remotes/origin/($branch)"
            let current = (gitSafe $repo rev-parse -q --verify $ref | complete)
            if $current.exit_code == 0 {
                let old = ($current.stdout | str trim)
                if $old != $rev { gitSafe $repo update-ref $ref $rev $old }
            } else {
                gitSafe $repo update-ref $ref $rev
            }
        }
        def isNetworkError [stderr: string] {
            [ "Could not resolve" "Temporary failure in name resolution" "Network is unreachable"
              "No route to host" "Connection timed out" "Connection refused" ]
            | any { |pat| $stderr | str contains $pat }
        }
        def currentTips [repo: string, branch: string] {
            let result = (gitSafe $repo rev-parse --revs-only HEAD $"refs/remotes/origin/($branch)" | complete)
            let refs = ($result.stdout | lines)
            if $result.exit_code != 0 or ($refs | is-empty) {
                error make { msg: $"($repo): cannot resolve HEAD\n($result.stderr)" }
            }
            { local: $refs.0, remote: ($refs | get -o 1 | default "") }
        }
        def renameReplayBase [repo: string, accepted: string, candidate: string, localDiff: record] {
            let renamed = ($localDiff.events | where { |event| $event.oldHash? == $accepted } | first | default null)
            if $renamed == null { return null }
            # Recreate the linear upstream suffix on the renamed prefix, keeping all of its trees.
            let upstream = (historyRange $repo $"($accepted)..($candidate)")
            mut previous = $accepted
            mut onto = $renamed.newHash
            for commit in $upstream {
                if $commit.parents != $previous {
                    error make { msg: $"($repo): remote is not a linear continuation of ($accepted); local rename retained, resolve manually" }
                }
                $onto = (historyCommit $repo $commit.hash $onto)
                $previous = $commit.hash
            }
            if $previous != $candidate {
                error make { msg: $"($repo): could not replay remote ($candidate); local rename retained" }
            }
            { upstream: $renamed.newHash, onto: $onto }
        }
        # files changed both by the uncommitted work here and by what arrives: the stash made around a rebase
        # could not be put back over them without a conflict
        def dirtyOverlap [repo: string, candidate: string] {
            let dirty = (gitSafe $repo --no-optional-locks status --porcelain=v1 --no-renames -z | complete | get stdout | split row (char nul) | where { |entry| $entry != "" } | each { |entry| $entry | str substring 3.. })
            if ($dirty | is-empty) { return [] }
            let arriving = (gitSafe $repo diff --name-only --no-renames -z $"HEAD...($candidate)" | complete | get stdout | split row (char nul))
            $dirty | where { |path| $path in $arriving }
        }
        # --resolve (a manual cfg sync): a conflict is left in the worktree to be resolved by hand. Without it
        # (the service, commit, rename) a conflict is only reported and the repository stays as it was.
        def applyRepoSync [repo: string, gitDir: string, branch: string, accepted: any, candidate: string, diff: any, --rewritten, --resolve] {
            let local = (gitOut $repo rev-parse HEAD)
            let overlap = (dirtyOverlap $repo $candidate)
            if ($overlap | is-not-empty) and not $resolve {
                error make { msg: $"($repo): remote changed files that have uncommitted changes here \(($overlap | str join ', ')\); nothing taken. Commit them, or run cfg sync to merge by hand" }
            }
            let rename = if $accepted != null and $accepted != $candidate and $local != $accepted and (gitSafe $repo merge-base --is-ancestor $accepted $local | complete | get exit_code) == 1 {
                renameReplayBase $repo $accepted $candidate (historyDiff $repo $accepted $local)
            } else { null }
            let tracking = $"refs/remotes/origin/($branch)"
            if $rename == null { gitSafe $repo update-ref $tracking $candidate }
            # files changed only by mtime make --autostash bail out; refresh the index stat info first (nonzero when real changes exist)
            try { gitSafe $repo update-index -q --really-refresh } catch { }
            let stashCount = (gitSafe $repo stash list | complete | get stdout | lines | length)  # baseline for the autostash check below
            # Replay only commits after accepted history; removed commits stay removed.
            let rebase = if $rename != null {
                gitSafe $repo -c stash.index=true -c merge.conflictStyle=diff3 rebase --autostash --quiet --onto $rename.onto $rename.upstream | complete
            } else if $accepted != null {
                gitSafe $repo -c stash.index=true -c merge.conflictStyle=diff3 rebase --autostash --quiet --onto $candidate $accepted | complete
            } else {
                gitSafe $repo -c stash.index=true -c merge.conflictStyle=diff3 rebase --autostash --quiet $candidate | complete
            }
            if $rebase.exit_code != 0 {
                let stopped = (gitOut $repo rev-parse -q --verify REBASE_HEAD)
                let unmerged = (gitOut $repo diff --name-only --diff-filter=U)
                let reached = (gitOut $repo rev-parse HEAD)  # what the stopped commit was being put on
                let patch = (gitSafe $repo --no-pager diff --no-color --no-ext-diff --no-textconv --cc --diff-filter=U -- | complete | diagnosticOutput $in)
                let conflict = if $stopped == "" { null } else { mergeConflict $repo $reached $stopped --base $"($stopped)^" }
                if $resolve and $rename == null and $conflict != null { conflictError $repo ($conflict | upsert remote $candidate | upsert kept true) }
                let abort = if ([$gitDir "rebase-merge"] | path join | path exists) or ([$gitDir "rebase-apply"] | path join | path exists) {
                    let result = (gitSafe $repo rebase --abort | complete)
                    if $result.exit_code == 0 { "Rebase aborted; local branch retained" } else { $"Rebase abort failed; inspect manually: ($result.stderr)" }
                } else { "No rebase to abort" }
                if $conflict != null and ($abort | str starts-with "Rebase aborted") { conflictError $repo ($conflict | upsert remote $candidate) }
                let evidence = (revisionEvidence $repo $candidate $local)
                error make { msg: $"($repo): rebase failed\n($abort); REBASE_HEAD=($stopped)\n($rebase.stdout)($rebase.stderr)\nUnmerged paths:\n($unmerged)\nConflict patch before abort:\n($patch)\n($evidence)" }
            }
            if $rename != null { gitSafe $repo update-ref $tracking $candidate $accepted }
            # --autostash keeps the stash entry (and drops the changes from the worktree) when it can't re-apply cleanly
            let stashes = (gitOut $repo stash list '--format=%gd %H %cI %s')
            if (($stashes | lines | length) > $stashCount) or ($rebase.stderr | str contains "safe in the stash") {
                error make { msg: $"($repo): the uncommitted changes do not fit on what arrived \(($overlap | str join ', ')\). Git left its conflict markers in those files and a full copy in the stash: edit the files, git add them, then git stash drop. cfg status --diff shows what is left" }
            }
            { online: true, state: (if $rewritten { "rewritten" } else { "updated" }), branch: $branch, diff: $diff, candidate: $candidate }
        }
        # true when the repo fetched less than `span` ago (FETCH_HEAD mtime); rate limit for commit and the service
        def fetchedWithin [gitDir: string, span: duration] {
            let fetchHead = [$gitDir "FETCH_HEAD"] | path join
            ($fetchHead | path exists) and (((date now) - (ls -D $fetchHead | get 0 | get modified)) < $span)
        }
        # Fetch the candidate and return rewrites for the caller to handle.
        def repoSync [repo: string, --pause, --resolve] {
            let gitDir = (checkRepoState $repo)
            let branch = (repoBranch $repo)
            # fetched a moment ago and nothing fetched is missing here (after a conflict or a refusal something is): no new sync
            if $pause and (fetchedWithin $gitDir 3min) and ([ $"origin/($branch)" origin/candidate ] | all { |ref| (gitSafe $repo merge-base --is-ancestor $ref HEAD | complete | get exit_code) == 0 }) { return { online: true } }
            # --refmap keeps the fetched candidate separate from configured origin refspecs.
            let fetch = (fetchCandidate $repo $branch)
            if not $fetch.online { return $fetch }
            if $fetch.state == "missing" {  # branch made here, not on origin yet; repoPush creates it
                return { online: true, state: "origin-missing" }
            }
            let candidate = $fetch.candidate
            let acceptedResult = (gitSafe $repo rev-parse -q --verify $"origin/($branch)" | complete)
            let accepted = if $acceptedResult.exit_code == 0 { $acceptedResult.stdout | str trim } else { null }
            if $candidate == $accepted {
                let local = (gitOut $repo rev-parse HEAD)
                # Rebasing a message-only rename onto its original commit drops the rename.
                if $local == $candidate or (historyDiff $repo $candidate $local).kept {
                    return { online: true, state: "up-to-date" }
                }
            }
            let diff = if $accepted == null { null } else { historyDiff $repo $accepted $candidate --incoming }
            if $accepted != null and not $diff.kept { return ((catastropheResult "remote" $branch $diff $accepted $candidate (worktreeFiles $repo)) | upsert gitDir $gitDir) }
            applyRepoSync $repo $gitDir $branch $accepted $candidate $diff --resolve=$resolve
        }
        # Push with a lease; sync and retry once after a rejection.
        def repoPush [repo: string, --no-retry, --report, --on-rewrite: closure, --tips: record, --expected-branch: string] {
            let branch = (repoBranch $repo)
            if $expected_branch != null and $branch != $expected_branch { error make { msg: $"($repo): checked-out branch changed during sync" } }
            let refs = if $tips == null { currentTips $repo $branch } else { $tips }
            let local = $refs.local
            let remote = $refs.remote
            if $local == $remote { return (if $report { (branchResult $branch true "up-to-date") } else { true }) }
            let pushState = (pushHistoryState $repo $remote $local $on_rewrite)
            let diff = $pushState.diff
            if $pushState.catastrophe {
                if $report { return (catastropheResult "local" $branch $diff $remote $local (worktreeFiles $repo)) }
                error make { msg: $"($repo): ($branch): local branch changed or dropped commits that are on remote, not pushed" }
            }
            if not $report { gitSafe $repo --no-pager log -1 --oneline '--format=%C(magenta)%h%C(auto)%d %s' }
            let start = (date now)
            mut pushed = (pushCandidate $repo $branch $local $remote)
            if $pushed.state == "offline" { return (if $report { $pushed | upsert branch $branch } else { false }) }
            if $pushed.state == "rejected" {
                if $no_retry { pushRejected $repo $branch $remote $local $pushed.stderr }
                # remote moved between our fetch and push: sync again and retry once. Commits accepted here
                # need no "accepted" commit (syncCurrentBranch): what is pushed on top of them is signed by this host
                let fetched = (repoSync $repo)
                let sync = if $fetched.state? == "catastrophe" and $on_rewrite != null and (confirmRewrite $repo $branch $fetched.accepted $fetched.candidate) {
                    applyRepoSync $repo $fetched.gitDir $branch $fetched.accepted $fetched.candidate $fetched.diff --rewritten
                } else {
                    $fetched
                }
                if $sync.state? == "catastrophe" {
                    if $report { return $sync }
                    error make { msg: $"($repo): history on remote was rewritten, local copy kept" }
                }
                if (repoBranch $repo) != $branch { error make { msg: $"($repo): checked-out branch changed during sync" } }
                let refs = (currentTips $repo $branch)
                let local = $refs.local
                let remote = $refs.remote
                let pushState = (pushHistoryState $repo $remote $local $on_rewrite)
                let diff = $pushState.diff
                if $pushState.catastrophe {
                    if $report { return (catastropheResult "local" $branch $diff $remote $local (worktreeFiles $repo)) }
                    error make { msg: $"($repo): ($branch): local branch changed or dropped commits that are on remote, not pushed" }
                }
                $pushed = (pushCandidate $repo $branch $local $remote)
                if $pushed.state == "offline" { return (if $report { $pushed | upsert branch $branch } else { false }) }
                if $pushed.state == "rejected" { pushRejected $repo $branch $remote $local $pushed.stderr }
            }
            if not $report { print $"($REPORT_COLOR.greenBold)Successful push in ((date now) - $start)($REPORT_COLOR.reset)" }
            if $report { { online: true, state: "pushed", branch: $branch } } else { true }
        }
        def pushRejected [repo: string, branch: string, remote: string, local: string, stderr: string] {
            error make { msg: $"($repo)/($branch): push rejected\n($stderr)\n(revisionEvidence $repo $remote $local)" }
        }
        # syncs one local branch without checking it out
        def repoSyncBranch [repo: string, branch: string, --on-rewrite: closure, --on-local-rewrite: closure] {
            checkRepoState $repo
            let local = (gitOut $repo rev-parse $"refs/heads/($branch)")
            let acceptedResult = (gitSafe $repo rev-parse -q --verify $"refs/remotes/origin/($branch)" | complete)
            let accepted = if $acceptedResult.exit_code == 0 { $acceptedResult.stdout | str trim } else { null }
            let fetch = (fetchCandidate $repo $branch)
            if not $fetch.online { return ($fetch | upsert branch $branch) }
            if $fetch.state == "missing" {
                    let pushed = (pushCandidate $repo $branch $"refs/heads/($branch)" "")
                    if $pushed.state == "offline" { return ($pushed | upsert branch $branch) }
                    if $pushed.state != "pushed" { pushRejected $repo $branch "" $local $pushed.stderr }
                    updateRemoteBranchRef $repo $branch $local
                    return { online: true, state: "pushed", branch: $branch, pushed: (commitsToPush $repo "" $local) }
                }
            let candidate = $fetch.candidate
            let base = if $accepted == null { $candidate } else { $accepted }
            if $local == $base {
                let diff = (historyDiff $repo $base $candidate --incoming)
                mut rewriteAccepted = false
                # Commits without a known signature accepted here stay the last ones of the branch: unlike
                # syncCurrentBranch, no "accepted" commit is put on top (the branch is not checked out), so
                # every other host asks its own human once. See TODO, signatures and branches.
                if not $diff.kept {
                    if $on_rewrite == null or not (do $on_rewrite $base $candidate) { return (catastropheResult "remote" $branch $diff $base $candidate) }
                    $rewriteAccepted = true
                }
                if $local != $candidate { gitSafe $repo update-ref $"refs/heads/($branch)" $candidate $local }
                updateRemoteBranchRef $repo $branch $candidate
                return { online: true, state: (if $rewriteAccepted { "rewritten" } else if $local == $candidate { "up-to-date" } else { "updated" }), branch: $branch, diff: $diff, accepted: $base, candidate: $candidate }
            }
            if $candidate == $base {
                let diff = (historyDiff $repo $base $local)
                if not $diff.kept {
                    if $on_local_rewrite != null and (do $on_local_rewrite $base $local) {
                        let pushed = (pushCandidate $repo $branch $"refs/heads/($branch)" $base)
                        if $pushed.state == "offline" { return ($pushed | upsert branch $branch) }
                        if $pushed.state != "pushed" { pushRejected $repo $branch $base $local $pushed.stderr }
                        updateRemoteBranchRef $repo $branch $local
                        return { online: true, state: "pushed", branch: $branch, diff: $diff, accepted: $base, candidate: $local, pushed: (commitsToPush $repo $base $local) }
                    }
                    return { online: true, state: "catastrophe", direction: "local", branch: $branch, diff: $diff, accepted: $base, candidate: $local }
                }
                let pushed = (pushCandidate $repo $branch $"refs/heads/($branch)" $base)
                if $pushed.state == "offline" { return ($pushed | upsert branch $branch) }
                if $pushed.state != "pushed" { pushRejected $repo $branch $base $local $pushed.stderr }
                updateRemoteBranchRef $repo $branch $local
                return { online: true, state: "pushed", branch: $branch, diff: null, accepted: $base, candidate: $local, pushed: (commitsToPush $repo $base $local) }
            }
            let remoteDiff = (historyDiff $repo $base $candidate --incoming)
            let localDiff = (historyDiff $repo $base $local)
            if not $remoteDiff.kept { if $on_rewrite == null or not (do $on_rewrite $base $candidate) { return (catastropheResult "remote" $branch $remoteDiff $base $candidate) } }
            # both moved and the local branch dropped what remote has: nothing to ask (on_local_rewrite), a push
            # would also drop what remote got meanwhile
            if not $localDiff.kept { return (catastropheResult "local" $branch $localDiff $base $local) }
            let rename = (renameReplayBase $repo $base $candidate $localDiff)
            let onto = $rename.onto? | default $candidate
            let upstream = $rename.upstream? | default $base
            let replay = if $rename != null and $upstream == $local {
                { exit_code: 0, stdout: $"update refs/heads/($branch) ($onto) ($local)(char nl)" }
            } else {
                gitSafe $repo replay --onto $onto $"($upstream)..refs/heads/($branch)" --ref-action=print | complete
            }
            if $replay.exit_code != 0 {
                # the branch is not checked out: the conflicts are read from a merge of the two tips made in memory
                let conflict = (mergeConflict $repo $candidate $local)
                if $conflict == null { error make { msg: $"($repo): replay failed\n($replay.stdout)($replay.stderr)\n(revisionEvidence $repo $candidate $local)" } }
                return { online: true, state: "conflict", branch: $branch, conflict: $conflict }
            }
            # git replay never signs: its commits are recreated one by one with the host signature before the ref moves
            let updates = ($replay.stdout | lines | where { |line| $line != "" } | each { |line|
                let fields = ($line | split row " ")
                mut tip = $onto
                for commit in (gitSafe $repo rev-list --reverse $"($onto)..($fields.2)" | complete | get stdout | lines) {
                    $tip = (historyCommit $repo $commit $tip)
                }
                $"update ($fields.1) ($tip) ($fields.3)"
            })
            if ($updates | is-not-empty) { ($updates | str join (char nl)) + (char nl) | gitSafe $repo update-ref --stdin }
            updateRemoteBranchRef $repo $branch $candidate
            let replayed = (gitOut $repo rev-parse $"refs/heads/($branch)")
            if $replayed != $candidate {
                let pushed = (pushCandidate $repo $branch $"refs/heads/($branch)" $candidate)
                if $pushed.state == "offline" { return { online: false, state: "offline", branch: $branch, stderr: $pushed.stderr, diff: $remoteDiff, pushed: (commitsToPush $repo $candidate $replayed) } }
                if $pushed.state != "pushed" { pushRejected $repo $branch $candidate $replayed $pushed.stderr }
                updateRemoteBranchRef $repo $branch $replayed
                return { online: true, state: "pushed", branch: $branch, diff: $remoteDiff, accepted: $base, candidate: $replayed, pushed: (commitsToPush $repo $candidate $replayed) }
            }
            { online: true, state: "updated", branch: $branch, diff: $remoteDiff, accepted: $base, candidate: $candidate }
        }
''
