{ vars, bin }:
''
        const REPORT_INDENT = { branch: "   ", section: "      ", item: "         ", detail: "            ", patch: "               " }
        const REPORT_COLOR = { reset: (ansi --escape '0m'), repo: (ansi --escape '1;37m'), branch: (ansi --escape '34m'), section: (ansi --escape '3;36m'), red: (ansi --escape '31m'), redBold: (ansi --escape '1;31m'), green: (ansi --escape '32m'), greenBold: (ansi --escape '1;32m'), yellow: (ansi --escape '33m'), yellowBold: (ansi --escape '1;33m'), cyan: (ansi --escape '36m'), magenta: (ansi --escape '35m'), magentaBold: (ansi --escape '1;35m'), blue: (ansi --escape '34m'), white: (ansi --escape '37m'), whiteBold: (ansi --escape '1;37m'), yellowBright: (ansi --escape '93m'), darkGray: (ansi --escape '90m') }
        def unicodeOutput [] {
            let term = ($env.TERM? | default "")
            let locales = [ ($env.LC_ALL? | default "") ($env.LC_CTYPE? | default "") ($env.LANG? | default "") ]
            ($term != "linux") and ($locales | any { |locale|
                let value = ($locale | str lowercase)
                ($value | str contains "utf-8") or ($value | str contains "utf8")
            })
        }
        def glyph [uni: string, ascii: string] {
            if (unicodeOutput) { $uni } else { $ascii }
        }
        def changeMark [letter: string] {
            match $letter {
                "" => { text: " ", color: $REPORT_COLOR.yellowBright }
                "A" => { text: "+", color: $REPORT_COLOR.green }
                "D" => { text: "-", color: $REPORT_COLOR.red }
                "M" => { text: "~", color: $REPORT_COLOR.yellowBright }
                "R" => { text: ">", color: $REPORT_COLOR.cyan }
                "C" => { text: "=", color: $REPORT_COLOR.magenta }
                "T" => { text: "T", color: $REPORT_COLOR.blue }
                "U" => { text: "!", color: $REPORT_COLOR.red }
                "?" => { text: ".", color: $REPORT_COLOR.darkGray }
                _ => { text: $letter, color: $REPORT_COLOR.blue }
            }
        }
        # every "->" is white (bold in bold rows); the row colour is reopened after it
        def arrows [text: string, color: string, --bold] {
            let white = if $bold { $REPORT_COLOR.whiteBold } else { $REPORT_COLOR.white }
            $text | str replace --all " -> " $" ($white)->($REPORT_COLOR.reset)($color) "
        }
        def printBranchHeading [branch: string] {
            print $"($REPORT_INDENT.branch)($REPORT_COLOR.branch)($branch):($REPORT_COLOR.reset)"
        }
        def printRepoHeading [repo: string] {
            print $"($REPORT_COLOR.repo)($repo | path basename)($REPORT_COLOR.reset)"
        }
        def printSectionHeading [direction: string] {
            let arrow = if $direction == "remote" { glyph "↓" "v" } else { glyph "↑" "^" }
            print $"($REPORT_INDENT.section)($REPORT_COLOR.section)($arrow) ($direction)($REPORT_COLOR.reset)"
        }
        def printFileLine [indent: string, letter: string, path: string, date: string, --dark] {
            let mark = (changeMark $letter)
            let color = if $dark { $REPORT_COLOR.darkGray } else { $mark.color }
            let dateText = if ($date | is-empty) { "" } else { $"  ($REPORT_COLOR.darkGray)($date)($REPORT_COLOR.reset)" }
            print $"($indent)($color)($mark.text)  (arrows $path $color)($REPORT_COLOR.reset)($dateText)"
        }
        def printLocalFiles [files: list<record>] {
            for file in $files {
                printFileLine $REPORT_INDENT.item $file.letter $file.path $file.date --dark
            }
        }
        # Files whose lines are never shown: one glob per line in DIFF_IGNORE, a store file of the running
        # generation (the NixOS option cfg.diffIgnore), read only when lines are about to be printed.
        # Lock files have their own Inputs block, secrets are ciphertext.
        const DIFF_IGNORE = "/run/current-system/sw/share/cfg/diff-ignore"
        def diffIgnored [] {
            if not ($DIFF_IGNORE | path exists) { return [ "flake.lock" ] }
            open --raw $DIFF_IGNORE | lines | each { |line| $line | str trim } | where { |line| $line != "" and not ($line | str starts-with "#") }
        }
        # The changed lines of a commit by file path, as { number, text } rows: `number` is the line's number in
        # the new file ("" for a removed line), `text` starts with +, - or a space. Git's "@@ -a,b +c,d @@" hunk
        # headers (b old lines from line a became d new lines from line c) only feed the numbering; a row of
        # "..." stands between hunks. A file's block is cut after 60 rows.
        def commitHunks [repo: string, hash: string] {
            let excluded = (diffIgnored | each { |glob| $":\(exclude,glob\)**/($glob)" })
            let patch = (gitSafe $repo -c core.quotePath=false --no-pager show --format= --patch --no-color --no-ext-diff --no-textconv -M -C --root $hash -- . ...$excluded | complete | get stdout)
            $patch | split row --regex '(?m)^diff --git ' | skip 1 | reduce --fold {} { |block, files|
                let lines = ($block | lines | skip 1)
                let path = ($lines | where { |line| $line =~ '^(\+\+\+ b/|--- a/|rename to )' } | last 1 | each { |line| $line | str replace --regex '^(\+\+\+ b/|--- a/|rename to )' "" } | get -o 0)
                let start = ($lines | enumerate | where { |line| ($line.item | str starts-with "@@") or ($line.item | str starts-with "Binary files") } | get -o 0.index)
                if $path == null or $start == null { return $files }
                mut rows = []
                mut number = 0
                for line in ($lines | skip $start) {
                    if ($line | str starts-with "@@") {
                        if ($rows | is-not-empty) { $rows = ($rows | append { number: "", text: "..." }) }
                        $number = ($line | parse --regex '^@@ -\S+ \+(?<start>\d+)' | get 0.start | into int)
                    } else if ($line | str starts-with "-") {
                        $rows = ($rows | append { number: "", text: $line })
                    } else if ($line | str starts-with "\\") or ($line | str starts-with "Binary files") {
                        $rows = ($rows | append { number: "", text: $"[($line | str replace --regex '^\\ ' "")]" })
                    } else {
                        $rows = ($rows | append { number: ($number | into string), text: $line })
                        $number += 1
                    }
                }
                let rows = if ($rows | length) > 60 { $rows | take 60 | append { number: "", text: $"[(($rows | length) - 60) more lines: git show ($hash | str substring 0..7)]" } } else { $rows }
                $files | upsert $path $rows
            }
        }
        # how many characters two lines share at the start and at the end
        def sharedEnds [left: string, right: string] {
            let a = ($left | split chars)
            let b = ($right | split chars)
            let most = ([ ($a | length) ($b | length) ] | math min)
            mut head = 0
            while $head < $most and ($a | get $head) == ($b | get $head) { $head += 1 }
            mut tail = 0
            while $tail < ($most - $head) and ($a | get (($a | length) - 1 - $tail)) == ($b | get (($b | length) - 1 - $tail)) { $tail += 1 }
            { head: $head, tail: $tail }
        }
        # `text` with only the part that differs from `other` in `color`
        def markDifference [text: string, other: string, color: string] {
            let ends = (sharedEnds $text $other)
            let chars = ($text | split chars)
            let middle = (($chars | length) - $ends.head - $ends.tail)
            $"($chars | take $ends.head | str join)($color)($chars | skip $ends.head | take $middle | str join)($REPORT_COLOR.reset)($chars | skip ($ends.head + $middle) | str join)"
        }
        # row index -> the text of the row it replaces or is replaced by: n removed lines directly followed by n added ones
        def replacedRows [rows: list<record>] {
            mut pairs = {}
            mut minus = []
            mut plus = []
            for entry in ($rows | enumerate | append { index: -1, item: { text: " " } }) {
                let text = $entry.item.text
                if ($text | str starts-with "-") and ($plus | is-empty) {
                    $minus = ($minus | append $entry.index)
                } else if ($text | str starts-with "+") and ($minus | is-not-empty) {
                    $plus = ($plus | append $entry.index)
                } else {
                    if ($minus | is-not-empty) and ($minus | length) == ($plus | length) {
                        for i in 0..<($minus | length) {
                            $pairs = ($pairs | upsert ($minus | get $i | into string) ($rows | get ($plus | get $i) | get text) | upsert ($plus | get $i | into string) ($rows | get ($minus | get $i) | get text))
                        }
                    }
                    $minus = (if ($text | str starts-with "-") { [ $entry.index ] } else { [] })
                    $plus = []
                }
            }
            $pairs
        }
        # a changed line is coloured only where it differs from the line it replaces; a new or removed line, whole
        def printHunkRows [rows: list<record>] {
            let width = ($rows | each { |row| $row.number | str length } | append 1 | math max)
            let pairs = (replacedRows $rows)
            for entry in ($rows | enumerate) {
                let text = (cleanDiagnostic $entry.item.text)
                let color = if ($text | str starts-with "+") { $REPORT_COLOR.green } else if ($text | str starts-with "-") { $REPORT_COLOR.red } else if ($text | str starts-with "[") or $text == "..." { $REPORT_COLOR.darkGray } else { $REPORT_COLOR.reset }
                let other = ($pairs | get -o ($entry.index | into string))
                let shown = if $other == null { $"($color)($text)($REPORT_COLOR.reset)" } else {
                    $"($color)($text | str substring 0..0)($REPORT_COLOR.reset)(markDifference ($text | str substring 1..) (cleanDiagnostic $other | str substring 1..) $color)"
                }
                print $"($REPORT_INDENT.patch)($REPORT_COLOR.darkGray)($entry.item.number | fill --alignment right --width $width)($REPORT_COLOR.reset) ($shown)"
            }
        }
        # The conflicts of a file whose text carries Git's markers (diff3 style): for each, the line where it
        # starts in origin's version and the lines of the three versions: origin's, the common ancestor's, local
        def conflictBlocks [text: string] {
            mut blocks = []
            mut side = ""
            mut number = 1
            mut block = {}
            for line in ($text | lines) {
                if ($line | str starts-with "<<<<<<< ") {
                    $block = { line: $number, remote: [], before: [], local: [] }
                    $side = "remote"
                } else if $side != "" and ($line | str starts-with "||||||| ") {
                    $side = "before"
                } else if $side != "" and $line == "=======" {
                    $side = "local"
                } else if $side != "" and ($line | str starts-with ">>>>>>> ") {
                    $blocks = ($blocks | append $block)
                    $side = ""
                } else if $side == "" {
                    $number += 1
                } else {
                    $block = ($block | upsert $side (($block | get $side) | append $line))
                    if $side == "remote" { $number += 1 }
                }
            }
            $blocks
        }
        # conflict: { files: [ { path, blocks } ], remote: <commit>, local: <commit> }
        def printConflict [repo: string, conflict: record] {
            print $"($REPORT_INDENT.section)($REPORT_COLOR.redBold)(glyph "✗" "x") conflict: origin and local changed the same lines, nothing was changed here($REPORT_COLOR.reset)"
            for side in [ [name color]; [remote $REPORT_COLOR.cyan] [local $REPORT_COLOR.green] ] {
                let commit = (historyCommits $repo [ ($conflict | get $side.name) ] | get 0)
                print $"($REPORT_INDENT.item)($side.color)($side.name | fill --width 6)($REPORT_COLOR.reset)  ($REPORT_COLOR.magenta)($commit.hash | str substring 0..7)($REPORT_COLOR.reset) ($commit.subject)  ($REPORT_COLOR.darkGray)($commit.date)($REPORT_COLOR.reset)"
            }
            for file in $conflict.files {
                printFileLine $REPORT_INDENT.detail "U" $file.path ""
                let width = ($file.blocks | each { |block| $block.line | into string | str length } | append 1 | math max)
                for block in ($file.blocks | enumerate) {
                    if $block.index > 0 { print $"($REPORT_INDENT.patch)($REPORT_COLOR.darkGray)...($REPORT_COLOR.reset)" }
                    for side in [ [name color]; [remote $REPORT_COLOR.cyan] [before $REPORT_COLOR.darkGray] [local $REPORT_COLOR.green] ] {
                        let lines = ($block.item | get $side.name)
                        let same = $side.name != "before" and ($lines | length) == ($block.item.before | length)
                        for line in ($lines | enumerate) {
                            let number = if $side.name == "remote" { $block.item.line + $line.index | into string } else { "" }
                            let text = (cleanDiagnostic $line.item)
                            let shown = if $side.name == "before" { $"($side.color)($text)($REPORT_COLOR.reset)" } else if $same { markDifference $text (cleanDiagnostic ($block.item.before | get $line.index)) $side.color } else { $"($side.color)($text)($REPORT_COLOR.reset)" }
                            print $"($REPORT_INDENT.patch)($REPORT_COLOR.darkGray)($number | fill --alignment right --width $width)($REPORT_COLOR.reset) ($side.color)($side.name | fill --width 6)($REPORT_COLOR.reset) ($shown)"
                        }
                        if ($lines | is-empty) { print $"($REPORT_INDENT.patch)($REPORT_COLOR.darkGray)("" | fill --width $width)($REPORT_COLOR.reset) ($side.color)($side.name | fill --width 6)($REPORT_COLOR.reset) ($REPORT_COLOR.darkGray)[no lines]($REPORT_COLOR.reset)" }
                    }
                }
            }
        }
        # a conflict travels through `error make` as its last line, so that every caller may show it in the same way
        const CONFLICT_TAG = "cfg-conflict "
        def conflictError [repo: string, conflict: record] {
            error make { msg: $"($repo): conflict in ($conflict.files | get path | str join ', ')\n($CONFLICT_TAG)($conflict | to json --raw)" }
        }
        def conflictOf [message: string] {
            let last = ($message | lines | last 1 | get -o 0 | default "")
            if ($last | str starts-with $CONFLICT_TAG) { $last | str substring ($CONFLICT_TAG | str length).. | from json } else { null }
        }
        # one row per file: status from --name-status, +added/-deleted lines from --numstat (same order; "-" for binary);
        # --mtime adds the worktree modification time (local commits only, fetched files carry the pull time);
        # --patch puts the file's changed lines under its row
        def printCommitFiles [repo: string, hash: string, --mtime, --patch] {
            let rows = (gitSafe $repo diff-tree --no-commit-id -r --name-status -M -C --root $hash | complete | get stdout | lines)
            let stats = (gitSafe $repo diff-tree --no-commit-id -r --numstat -M -C --root $hash | complete | get stdout | lines)
            let hunks = if $patch { commitHunks $repo $hash } else { {} }
            for entry in ($rows | enumerate) {
                let parts = ($entry.item | split row (char tab))
                let letter = ($parts | first | str substring 0..0)
                let newPath = ($parts | last)
                let path = if $letter in [ "R" "C" ] { $"($parts | get 1) -> ($newPath)" } else { $newPath }
                let stat = ($stats | get -o $entry.index | default "" | split row (char tab))
                let counts = if $letter == "T" or ($stat | length) < 2 or $stat.0 == "-" { "" } else {
                    $" ($REPORT_COLOR.white)\(($REPORT_COLOR.green)+($stat.0)($REPORT_COLOR.white) ($REPORT_COLOR.red)-($stat.1)($REPORT_COLOR.white)\)($REPORT_COLOR.reset)"
                }
                # no mtime for files absent from the worktree (other branch), "?" only for deletions
                let date = if $mtime { (fileRecord $repo $letter $newPath).date } else { "" }
                let date = if $date == "?" and $letter != "D" { "" } else { $date }
                printFileLine $REPORT_INDENT.detail $letter $"($path)($counts)" $date
                printHunkRows ($hunks | get -o $newPath | default [])
            }
        }
        # with lock changes a commit gets two blocks, "Inputs:" then "Files:", both at the file indent
        def printCommitDetails [repo: string, hash: string, --mtime, --patch] {
            let changes = (commitFlakeInputs $repo $hash).changes
            if ($changes | is-not-empty) {
                print $"($REPORT_INDENT.detail)($REPORT_COLOR.section)Inputs:($REPORT_COLOR.reset)"
                printInputChanges $changes $REPORT_INDENT.detail
                print ""
                print $"($REPORT_INDENT.detail)($REPORT_COLOR.section)Files:($REPORT_COLOR.reset)"
            }
            printCommitFiles $repo $hash --mtime=$mtime --patch=$patch
        }
        def printHistoryCommit [repo: string, letter: string, commit: record, --mtime, --patch] {
            let mark = (changeMark $letter)
            let hash = ($commit.hash | str substring 0..7)
            # a good signature is the normal case and is not mentioned; it says which host key made the commit,
            # not which person sat at that host
            # A doubtful one (see commitSignatures) stands between red "!!!" and shows its lines; its message turns
            # red too only when it claims a known host without that host's signature.
            let fault = (commitSignatures $repo [ $commit.hash ] | get -o $commit.hash)
            if $fault == null {
                print $"($REPORT_INDENT.item)($mark.color)($mark.text)  ($REPORT_COLOR.magenta)($hash)($REPORT_COLOR.reset) ($mark.color)($commit.subject)($REPORT_COLOR.reset)  ($REPORT_COLOR.darkGray)($commit.date)($REPORT_COLOR.reset)"
            } else {
                let color = if $fault.level == "forged" { $REPORT_COLOR.redBold } else { $mark.color }
                print $"($REPORT_INDENT.item)($mark.color)($mark.text)  ($REPORT_COLOR.magenta)($hash)($REPORT_COLOR.reset) ($REPORT_COLOR.redBold)!!!($REPORT_COLOR.reset) ($color)($commit.subject)($REPORT_COLOR.reset) ($REPORT_COLOR.redBold)!!!  ($fault.note | str uppercase)($REPORT_COLOR.reset)  ($REPORT_COLOR.darkGray)($commit.date)($REPORT_COLOR.reset)"
            }
            printCommitDetails $repo $commit.hash --mtime=$mtime --patch=($patch or $fault != null)
        }
        # renamed (R) or only rehashed (no mark, yellow) commit; the tree is unchanged, so only the lock changes are listed
        def printRewrittenCommit [repo: string, letter: string, event: record] {
            let mark = (changeMark $letter)
            let oldHash = ($event.oldHash | str substring 0..7)
            let newHash = ($event.newHash | str substring 0..7)
            print $"($REPORT_INDENT.item)($mark.color)($mark.text)  ($REPORT_COLOR.magenta)($oldHash)($REPORT_COLOR.reset) ($mark.color)($event.oldSubject)(arrows " -> " $mark.color)($REPORT_COLOR.magenta)($newHash)($REPORT_COLOR.reset) ($mark.color)($event.newSubject)($REPORT_COLOR.reset)  ($REPORT_COLOR.darkGray)($event.date)($REPORT_COLOR.reset)"
            printInputChanges (commitFlakeInputs $repo $event.newHash).changes $REPORT_INDENT.detail
        }
        def printRemoteDiff [repo: string, diff: record] {
            let events = ($diff.events? | default [])
            if ($events | is-empty) { return }
            printSectionHeading "remote"
            for event in $events {
                if $event.kind == "added" {
                    printHistoryCommit $repo "A" $event.commit
                } else if $event.kind == "renamed" {
                    printRewrittenCommit $repo "R" $event
                } else if $event.kind == "rehashed" {
                    printRewrittenCommit $repo "" $event
                }
            }
        }
        # patched: the commit this very command made; only it is shown with its changed lines
        def printLocalDiff [repo: string, files: list<record>, commits: list<record>, patched?: string] {
            if ($files | is-empty) and ($commits | is-empty) { return }
            printSectionHeading "local"
            printLocalFiles $files
            for commit in $commits {
                printHistoryCommit $repo "A" $commit --mtime --patch=($commit.hash == $patched)
            }
        }
        def cleanDiagnostic [line: string] {
            $line | ansi strip | str replace --all --regex '[\x00-\x08\x0b-\x1f\x7f-\x9f]' ""
        }
        def printPatchLine [line: string, indent?: string] {
            let color = if ($line | str starts-with "diff ") or ($line | str starts-with "--- ") or ($line | str starts-with "+++ ") { $REPORT_COLOR.whiteBold
            } else if ($line | str starts-with "@@") { $REPORT_COLOR.cyan
            } else if ($line | str starts-with "+") { $REPORT_COLOR.green
            } else if ($line | str starts-with "-") { $REPORT_COLOR.red
            } else if ($line | str starts-with "[") { $REPORT_COLOR.darkGray
            } else { $REPORT_COLOR.reset }
            print $"($indent | default $REPORT_INDENT.detail)($color)($line)($REPORT_COLOR.reset)"
        }
        def syncEvidence [repo: string, branch: string, text: string, --quiet, --preview] {
            if ($text | is-empty) { return }
            let limit = 240
            let lines = ($text | lines)
            let evidence = ($lines | take $limit | each { |line|
                let clean = (cleanDiagnostic $line)
                if ($clean | str length) > 900 { $"($clean | str substring 0..<900) [line truncated]" } else { $clean }
            })
            let evidence = if ($lines | length) > $limit { $evidence | append "[report truncated]" } else { $evidence }
            if not $preview {
                let source = ($env.SUDO_USER? | default "root")
                let logged = ($evidence | each { |line| $"($repo)/($branch) [by ($source)] ($line)" } | str join "\n" | ^${bin.logger} --size 4096 -t nixos-config | complete)
                if $logged.exit_code != 0 { print -e $"($repo)/($branch): could not write sync diagnostics to the journal" }
            }
            if not $quiet {
                for line in $evidence { printPatchLine $line }
            }
        }
        def diagnosticOutput [result: record] {
            if $result.exit_code == 0 { $result.stdout } else { $"Git diagnostic failed, exit ($result.exit_code): ($result.stderr)" }
        }
        def evidencePaths [] {
            [ ":(glob)**/*.nix" ":(glob)**/flake.lock" ":(glob)**/sudo*" ]
        }
        def revisionEvidence [repo: string, accepted: string, candidate: string] {
            if $candidate == "" { return $"accepted=($accepted); candidate unavailable" }
            let range = if $accepted == "" { $candidate } else { $"($accepted)...($candidate)" }
            let history = (gitSafe $repo --no-pager log --no-color --max-count=20 --left-right --stat --no-ext-diff --no-textconv '--format=%m %H %s%n  Author: %an <%ae> %aI%n  Committer: %cn <%ce> %cI' $range -- | complete | diagnosticOutput $in)
            let endpoints = if $accepted == "" {
                gitSafe $repo --no-pager show --format= --no-color --no-ext-diff --no-textconv --patch $candidate -- ...(evidencePaths) | complete | diagnosticOutput $in
            } else {
                gitSafe $repo --no-pager diff --no-color --no-ext-diff --no-textconv --patch $accepted $candidate -- ...(evidencePaths) | complete | diagnosticOutput $in
            }
            let history = ($history | lines | take 110 | str join "\n")
            $"accepted=($accepted); candidate=($candidate)\nCommits on either side, up to 20, stats up to 110 lines:\n($history)\nEndpoint patch for Nix, lock and sudo files:\n($endpoints)"
        }
        def rewriteEvidence [repo: string, branch: string, result: record, --quiet, --preview] {
            let direction = $result.direction
            let reason = $result.diff.reason? | default "history"
            let evidence = (revisionEvidence $repo $result.accepted $result.candidate)
            syncEvidence $repo $branch $"Rewrite from ($direction): ($reason)\n($evidence)" --quiet=$quiet --preview=$preview
        }
        def printCatastrophe [repo: string, diff: record] {
            let reason = match ($diff.reason? | default "") {
                "narHash" => "narHash changed for the same rev"
                "signature" => "a commit named after a known host is not signed by one"
                _ => $"($diff.deleted | length) commits deleted"
            }
            print -e $"($REPORT_INDENT.item)($REPORT_COLOR.redBold)CATASTROPHE: ($reason), branch skipped($REPORT_COLOR.reset)"
            for commit in $diff.deleted {
                printHistoryCommit $repo "D" $commit
            }
            for commit in $diff.added {
                printHistoryCommit $repo "A" $commit
            }
        }
        def catastropheMarkerPathAt [root: string, repo: string, branch: string] {
            let repoName = ($repo | path basename)
            let safeBranch = ($branch | str replace --all "/" "_")
            [$root $"($repoName)-($safeBranch)"] | path join
        }
        def catastropheMarkerPath [repo: string, branch: string] {
            catastropheMarkerPathAt "/run/nixos-config-reported" $repo $branch
        }
        def printQuietCatastropheAt [repo: string, branch: string, result: record, root: string] {
            let marker = (catastropheMarkerPathAt $root $repo $branch)
            printBranchHeading $branch
            if ($marker | path exists) {
                let previous = (open --raw $marker | str trim)
                if $previous == $result.candidate {
                    let short = (gitOut $repo rev-parse --short $result.candidate)
                    let unresolved = ("CATASTROPHE still unresolved (origin " + $short + "), branch skipped")
                    print -e ($REPORT_INDENT.section + $REPORT_COLOR.redBold + $unresolved + $REPORT_COLOR.reset)
                    return
                }
            }
            printSectionHeading "remote"
            printCatastrophe $repo $result.diff
            rewriteEvidence $repo $branch $result --quiet
            printLocalDiff $repo ($result.localFiles? | default []) []
            mkdir ($marker | path dirname)
            $result.candidate | save --force $marker
        }
        def printQuietCatastrophe [repo: string, branch: string, result: record] {
            printQuietCatastropheAt $repo $branch $result "/run/nixos-config-reported"
        }
        def clearCatastropheMarker [repo: string, branch: string] {
            let marker = (catastropheMarkerPath $repo $branch)
            if ($marker | path exists) { rm $marker }
        }
        def branchHasReport [result: record] {
            if $result.state in [ "catastrophe" "both-moved" "conflict" ] { return true }
            let diff = $result.diff? | default null
            let localFiles = $result.localFiles? | default []
            let pushed = $result.pushed? | default []
            let remoteEvents = if $diff == null { [] } else { $diff.events? | default [] }
            let rewritten = if $result.state == "rewritten" {
                if $diff == null { false } else { ($diff.deleted | is-not-empty) or ($diff.added | is-not-empty) }
            } else { false }
            ($result.state in [ "catastrophe" "both-moved" "conflict" ]) or ($localFiles | is-not-empty) or ($pushed | is-not-empty) or ($remoteEvents | is-not-empty) or $rewritten
        }
        def printBranchResult [repo: string, branch: string, result: record, --quiet] {
            if $result.state == "catastrophe" {
                printBranchHeading $branch
                let direction = $result.direction? | default "remote"
                if $direction == "remote" {
                    printSectionHeading "remote"
                    printCatastrophe $repo $result.diff
                    printLocalDiff $repo ($result.localFiles? | default []) []
                } else {
                    let remoteDiff = $result.remoteDiff? | default null
                    if $remoteDiff != null and not $remoteDiff.kept {
                        printSectionHeading "remote"
                        for commit in $remoteDiff.deleted { printHistoryCommit $repo "D" $commit }
                        for commit in $remoteDiff.added { printHistoryCommit $repo "A" $commit }
                    } else {
                        printRemoteDiff $repo ($remoteDiff | default { events: [] })
                    }
                    printLocalDiff $repo ($result.localFiles? | default []) []
                    if ($result.localFiles? | default [] | is-empty) { printSectionHeading "local" }
                    printCatastrophe $repo $result.diff
                }
                rewriteEvidence $repo $branch $result --quiet=$quiet
                return true
            }
            if $result.state == "both-moved" {
                printBranchHeading $branch
                print $"($REPORT_INDENT.section)($REPORT_COLOR.redBold)both local and origin have new commits, switch to it to sync, branch skipped($REPORT_COLOR.reset)"
                return true
            }
            if $result.state == "conflict" {
                printBranchHeading $branch
                printConflict $repo $result.conflict
                return true
            }
            let diff = $result.diff?
            let localFiles = $result.localFiles? | default []
            let pushed = $result.pushed? | default []
            let remoteChanged = if $result.state != "local-ahead" and $diff != null {
                (($diff.events? | default []) | is-not-empty)
            } else { false }
            let rewritten = if $result.state == "rewritten" {
                if $diff == null { false } else { ($diff.deleted | is-not-empty) or ($diff.added | is-not-empty) }
            } else { false }
            if not $remoteChanged and not $rewritten and ($localFiles | is-empty) and ($pushed | is-empty) { return false }
            printBranchHeading $branch
            if $result.state == "rewritten" {
                printSectionHeading "remote"
                for commit in $diff.deleted { printHistoryCommit $repo "D" $commit }
                for commit in $diff.added { printHistoryCommit $repo "A" $commit }
            } else if $remoteChanged {
                printRemoteDiff $repo ($diff | default { events: [] })
            }
            printLocalDiff $repo $localFiles $pushed $result.patched?
            true
        }
        def printRepoResults [repo: string, results: list<record>, --quiet] {
            let visible = ($results | where { |entry| branchHasReport $entry.result })
            if ($visible | is-empty) { return false }
            printRepoHeading $repo
            for entry in $visible {
                if $quiet and $entry.result.state == "catastrophe" and ($entry.result.direction? | default "remote") == "remote" { printQuietCatastrophe $repo $entry.branch $entry.result } else { printBranchResult $repo $entry.branch $entry.result --quiet=$quiet }
            }
            true
        }
        def printEverythingUpToDate [] {
            print $"($REPORT_COLOR.darkGray)everything up to date($REPORT_COLOR.reset)"
        }
''
