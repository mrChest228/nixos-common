{ vars, bin }:
''
        def commitRecords [records: list<record>] {
            $records | each { |entry| { hash: $entry.hash, subject: $entry.subject, date: $entry.date } }
        }
        def historyRange [repo: string, range: string] {
            let result = (gitSafe $repo log --reverse --first-parent '--format=%H%x1f%T%x1f%s%x1f%ad%x1f%P' '--date=format:%Y-%m-%d %H:%M:%S' $range | complete)
            if $result.exit_code != 0 { error make { msg: $"($repo): history read failed\n($result.stderr)" } }
            $result.stdout | lines | each { |line|
                let fields = ($line | split row "\u{1f}")
                { hash: ($fields | get 0), tree: ($fields | get 1), subject: ($fields | get 2), date: ($fields | get 3), parents: ($fields | get 4) }
            }
        }
        # the same tree, author and (unless replaced) message on another parent, signed by this host: a signature
        # of the old commit covered the old parent and message and cannot be carried over
        def historyCommit [repo: string, old: string, parent: string, replacement?: string] {
            let raw = (gitSafe $repo cat-file commit $old | complete)
            if $raw.exit_code != 0 { error make { msg: $"($repo): cannot read commit ($old)\n($raw.stderr)" } }
            let separator = ($raw.stdout | str index-of "\n\n")
            let message = if $replacement == null { $raw.stdout | str substring ($separator + 2).. } else { $replacement }
            let tree = (gitOut $repo rev-parse $"($old)^{tree}")
            let author = { name: (gitOut $repo log -1 --format=%an $old), email: (gitOut $repo log -1 --format=%ae $old), date: (gitOut $repo log -1 --format=%aI $old) }
            let result = (with-env {
                GIT_AUTHOR_NAME: $author.name
                GIT_AUTHOR_EMAIL: $author.email
                GIT_AUTHOR_DATE: $author.date
            } {
                let parents = if $parent == "" { [] } else { [ "-p" $parent ] }
                $message | gitSafe $repo commit-tree -S $tree ...$parents -F - | complete
            })
            if $result.exit_code != 0 { error make { msg: $"($repo): commit-tree failed\n($result.stderr)" } }
            $result.stdout | str trim
        }
        # hash -> { level, note } for the commits whose signature does not match the "HOST: " their message starts
        # with; a commit signed by the host it names is not listed. Empty while this host has no key.
        #   warn:   signed by a known host under another name; or unsigned / signed by an unlisted key and not
        #           claiming a known host (an edit from GitHub, a phone, a machine without cfg)
        #   forged: unsigned or signed by an unlisted key, yet named after a known host
        def commitSignatures [repo: string, hashes: list<string>] {
            if ($hashes | is-empty) or not (signersKnown) { return {} }
            let hosts = (knownHosts)
            gitSafe $repo log --no-walk=unsorted '--format=%H%x1f%G?%x1f%GS%x1f%s' ...$hashes | complete | get stdout | lines | reduce --fold {} { |line, faults|
                let fields = ($line | split row "\u{1f}")
                let named = ($fields.3 | parse --regex '^(?<host>[^:\s]+): ' | get -o 0.host | default "")
                if $fields.1 == "G" {
                    if $named == $fields.2 { $faults } else { $faults | upsert $fields.0 { level: "warn", note: $"signed by ($fields.2)" } }
                } else {
                    $faults | upsert $fields.0 { level: (if $named in $hosts { "forged" } else { "warn" }), note: (if $fields.1 == "N" { "unsigned" } else { "unknown key" }) }
                }
            }
        }
        def historyCommits [repo: string, hashes: list<string>] {
            if ($hashes | is-empty) { return [] }
            let result = (gitSafe $repo log --no-walk=unsorted '--format=%H%x1f%s%x1f%ad' '--date=format:%Y-%m-%d %H:%M:%S' ...$hashes | complete)
            if $result.exit_code != 0 { error make { msg: $"($repo): history read failed\n($result.stderr)" } }
            let records = ($result.stdout | lines | each { |line|
                let fields = ($line | split row "\u{1f}")
                { hash: ($fields | get 0), subject: ($fields | get 1), date: ($fields | get 2) }
            })
            $hashes | each { |hash| $records | where hash == $hash | first }
        }
        def commitsToPush [repo: string, remote: string, local: string] {
            if $remote == $local { return [] }
            if $remote == "" {
                historyCommits $repo (gitSafe $repo rev-list --reverse --first-parent $local | complete | get stdout | lines)
            } else {
                let diff = (historyDiff $repo $remote $local)
                $diff.events | each { |event|
                    if $event.kind == "added" { $event.commit } else { { hash: $event.newHash, subject: $event.newSubject, date: $event.date } }
                }
            }
        }
        # checks first-parent trees, allowing message-only renames but no deleted or changed commits
        # --incoming: the candidate came from origin, a commit there named after a known host must be signed by one
        def historyDiff [repo: string, accepted: string, candidate: string, --incoming] {
            if $accepted == $candidate { return (historyResult $repo true [] [] []) }
            if (gitSafe $repo merge-base --is-ancestor $accepted $candidate | complete | get exit_code) == 0 {
                let added = (commitRecords (historyRange $repo $"($accepted)..($candidate)"))
                return (historyResult $repo true [] $added ($added | each { |commit| { kind: "added", commit: $commit } }) --incoming=$incoming)
            }

            let mergeBase = (gitSafe $repo merge-base $accepted $candidate | complete)
            let base = if $mergeBase.exit_code == 0 { $mergeBase.stdout | str trim } else { null }
            let aRange = if $base == null { $accepted } else { $"($base)..($accepted)" }
            let bRange = if $base == null { $candidate } else { $"($base)..($candidate)" }
            let aRecords = (historyRange $repo $aRange)
            let bRecords = (historyRange $repo $bRange)
            let aMerges = ($aRecords | where { |entry| (($entry.parents | split row " ") | length) > 1 })
            let bMerges = ($bRecords | where { |entry| (($entry.parents | split row " ") | length) > 1 })
            let pairedCount = ([$aRecords $bRecords] | each { |records| $records | length } | math min)
            mut mismatch = -1
            mut rewriteEvents = []
            for entry in ($aRecords | enumerate | take $pairedCount) {
                let old = $entry.item
                let new = ($bRecords | get $entry.index)
                if $old.tree != $new.tree {
                    $mismatch = $entry.index
                    break
                }
                if $old.hash != $new.hash {
                    let event = { kind: (if $old.subject != $new.subject { "renamed" } else { "rehashed" }), oldHash: $old.hash, newHash: $new.hash, oldSubject: $old.subject, newSubject: $new.subject, date: $new.date }
                    $rewriteEvents = ($rewriteEvents | append $event)
                }
            }
            if $mismatch < 0 and ($bRecords | length) < ($aRecords | length) { $mismatch = $pairedCount }
            let kept = $mismatch < 0 and ($aMerges | is-empty) and ($bMerges | is-empty)
            let start = if $mismatch < 0 { 0 } else { $mismatch }
            let deleted = if $kept { [] } else { commitRecords ($aRecords | skip $start) }
            let added = if $kept { commitRecords ($bRecords | skip ($aRecords | length)) } else { commitRecords ($bRecords | skip $start) }
            let events = if $kept {
                $rewriteEvents ++ ($added | each { |commit| { kind: "added", commit: $commit } })
            } else {
                []
            }
            historyResult $repo $kept $deleted $added $events --incoming=$incoming
        }
        # a lock entry with the same rev but another narHash can't come from an honest update: treated like deleted history
        def lockTampered [repo: string, commits: list<record>] {
            $commits | any { |commit| (commitFlakeInputs $repo $commit.hash).changes | any { |change| $change.kind == "narHash" } }
        }
        def historyResult [repo: string, kept: bool, deleted: list<record>, added: list<record>, events: list<record>, --incoming] {
            if $kept and (lockTampered $repo $added) { return { kept: false, reason: "narHash", deleted: [], added: $added, events: [] } }
            # renamed and rehashed commits are new objects too
            let arrived = ($added | get hash) ++ ($events | where kind != "added" | get newHash)
            if $kept and $incoming and (commitSignatures $repo $arrived | values | any { |fault| $fault.level == "forged" }) { return { kept: false, reason: "signature", deleted: [], added: $added, events: [] } }
            { kept: $kept, reason: (if $kept { "" } else { "history" }), deleted: $deleted, added: $added, events: $events }
        }
        # Confirm before accepting a rewritten history.
        def confirmRewrite [repo: string, branch: string, accepted: string, candidate: string] {
            if not (is-terminal --stdin) { return false }
            let diff = (historyDiff $repo $accepted $candidate --incoming)
            printRepoHeading $repo
            printBranchHeading $branch
            printSectionHeading "remote"
            printCatastrophe $repo $diff
            rewriteEvidence $repo $branch { direction: "remote", diff: $diff, accepted: $accepted, candidate: $candidate } --preview
            confirmHuman "take origin's history?"
        }
        def confirmLocalRewrite [repo: string, branch: string, accepted: string, candidate: string] {
            if not (is-terminal --stdin) { return false }
            let diff = (historyDiff $repo $accepted $candidate)
            printRepoHeading $repo
            printBranchHeading $branch
            printSectionHeading "local"
            printCatastrophe $repo $diff
            rewriteEvidence $repo $branch { direction: "local", diff: $diff, accepted: $accepted, candidate: $candidate } --preview
            confirmHuman "push local history?"
        }
''
