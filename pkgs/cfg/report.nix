{ vars, bin }:
''
        const REPORT_INDENT = { branch: "   ", section: "      ", item: "         ", detail: "            ", patch: "               " }
        const REPORT_COLOR = {
            reset: (ansi --escape '0m'), repo: (ansi --escape '1;37m'), branch: (ansi --escape '34m'), section: (ansi --escape '3;36m')
            red: (ansi --escape '31m'), redBold: (ansi --escape '1;31m'), green: (ansi --escape '92m'), greenBold: (ansi --escape '1;32m'), yellow: (ansi --escape '93m'), yellowBold: (ansi --escape '1;33m')
            cyan: (ansi --escape '36m'), magenta: (ansi --escape '35m'), magentaBold: (ansi --escape '1;35m'), blue: (ansi --escape '34m'), blueBright: (ansi --escape '94m'), white: (ansi --escape '37m'), whiteBold: (ansi --escape '1;37m')
            darkGray: (ansi --escape '90m'), darkYellow: (ansi --escape '33m'), darkGreen: (ansi --escape '32m')
        }
        # Colours: only the 16 of the terminal's own palette, so that a palette changes all of them and the
        # Linux console (TERM=linux: 16 colours of text, 8 of background, a font of 256 or 512 characters)
        # shows the same. Bright green and yellow are what is there now (added, a side of a conflict); the
        # dark ones and red are what is gone. Every coloured piece ends with a reset: the console keeps
        # "bright" after 93m when only 33m follows.
        def onConsole [] { ($env.TERM? | default "") == "linux" }
        def utf8Locale [] {
            [ ($env.LC_ALL? | default "") ($env.LC_CTYPE? | default "") ($env.LANG? | default "") ] | any { |locale|
                let value = ($locale | str lowercase)
                ($value | str contains "utf-8") or ($value | str contains "utf8")
            }
        }
        def unicodeOutput [] { (utf8Locale) and not (onConsole) }
        def glyph [uni: string, ascii: string] {
            if (unicodeOutput) { $uni } else { $ascii }
        }
        # a space that is shown: the middle dot is in every console font, so it never looks like a full stop
        def spaceDot [] { if (utf8Locale) { "·" } else { "." } }
        def changeMark [letter: string] {
            match $letter {
                "" => { text: " ", color: $REPORT_COLOR.yellow }
                "A" => { text: "+", color: $REPORT_COLOR.green }
                "N" => { text: " ", color: $REPORT_COLOR.green }  # a new commit: the usual case carries no mark
                "D" => { text: "-", color: $REPORT_COLOR.red }
                "M" => { text: "~", color: $REPORT_COLOR.yellow }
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
        # A file name as Git prints it in a patch or a list -> the name. Git puts a name with a tab, a line
        # break or a quote in it into quotes, with \t and the like, and a tab after a name with a space in a patch.
        def gitName [printed: string] {
            let name = ($printed | str replace --regex '\t$' "")
            if ($name | str starts-with '"') { try { $name | from json } catch { $name } } else { $name }
        }
        # --note: what follows the name, with its own spaces before it
        def printFileLine [indent: string, letter: string, path: string, date: string, --dark, --note: string] {
            let mark = (changeMark $letter)
            let color = if $dark { $REPORT_COLOR.darkGray } else { $mark.color }
            let dateText = if ($date | is-empty) { "" } else { $"  ($REPORT_COLOR.darkGray)($date)($REPORT_COLOR.reset)" }
            let noteText = if ($note | is-empty) { "" } else { $"($REPORT_COLOR.reset)($note)" }
            print $"($indent)($color)($mark.text)  (arrows (cleanDiagnostic ($path | str replace --all "\t" '\t' | str replace --all "\n" '\n')) $color)($noteText)($REPORT_COLOR.reset)($dateText)"
        }
        def printLocalFiles [files: list<record>] {
            for file in $files {
                printFileLine $REPORT_INDENT.item $file.letter $file.path $file.date --dark
            }
        }
        # Files whose lines are never shown: one glob per line in DIFF_IGNORE, a store file of the running
        # generation (the NixOS option programs.cfg.diffIgnore), read only when lines are about to be printed.
        # Lock files have their own Inputs block, secrets are ciphertext.
        const DIFF_IGNORE = "/run/current-system/sw/share/cfg/diff-ignore"
        def diffIgnored [] {
            if not ($DIFF_IGNORE | path exists) { return [ "flake.lock" ] }
            open --raw $DIFF_IGNORE | lines | each { |line| $line | str trim } | where { |line| $line != "" and not ($line | str starts-with "#") }
        }
        # Which changed lines a command prints under a file, --diff (-d) of cfg status and cfg commit; the commands
        # differ only in what they take when the flag is not given:
        #   no     only the names of the files
        #   short  what PATCH_LIMIT lets through
        #   full   every changed line
        const DIFF_MODES = [ no short full ]
        # other words for the same, for whoever forgot which three it was
        const DIFF_ALIASES = { none: no, off: no, long: full, all: full }
        def diffMode [given: any, default: string] {
            let mode = ($given | default $default)
            let mode = ($DIFF_ALIASES | get -o $mode | default $mode)
            if $mode not-in $DIFF_MODES { error make { msg: $"--diff ($mode): one of ($DIFF_MODES | str join ', ')" } }
            $mode
        }
        # How much of one file's changes "short" prints: a terminal and the journal are not for reading a whole
        # file. `places`: how many separate places of a file. `run`: removed or added lines standing in a row
        # (a new or a deleted file is one such run) are printed in full up to this many; of a longer run, the
        # first and the last half, "..." between. Whatever is cut ends with the command that shows all of it.
        # `files`: how many files of a commit get their lines when nobody asked for them (a commit without a
        # known signature).
        const PATCH_LIMIT = { places: 5, run: 8, files: 5 }
        # rows of one place -> the same rows with every long run of "-" or of "+" lines shortened
        def foldRuns [rows: list<record>] {
            let sign = { |row| $row.text | str substring 0..0 | if $in in [ "+" "-" ] { $in } else { "" } }
            let half = $PATCH_LIMIT.run // 2
            mut out = []
            mut run = []
            for row in ($rows | append { number: "end", text: "" }) {
                if ($run | is-not-empty) and ($row.number == "end" or (do $sign $row) != (do $sign $run.0)) {
                    $out = $out ++ (if ($run | length) > $PATCH_LIMIT.run and (do $sign $run.0) != "" {
                        ($run | take $half) ++ [ { number: "...", text: "" } ] ++ ($run | last $half)
                    } else { $run })
                    $run = []
                }
                $run = ($run | append $row)
            }
            $out
        }
        # The lines of a text, ending at the line feed only: `lines` would also eat the carriage return before
        # it, which is a character of the line (printed as "\CR").
        def textLines [text: string] {
            let rows = ($text | split row "\n")
            if ($rows | last) == "" { $rows | drop } else { $rows }
        }
        # Git's patch text -> the changed lines by file path, as { number, text } rows: `number` is the line's
        # number in the new file ("" for a removed line), `text` starts with +, - or a space. Git's
        # "@@ -a,b +c,d @@" headers (b old lines from line a became d new lines from line c) only feed the
        # numbering; a row with "..." for a number stands between two places. `everything`: the command that prints a file
        # in full, the path is added to it. --full: no limits.
        def patchRows [patch: string, everything: string, --full] {
            $patch | split row --regex '(?m)^diff --git ' | skip 1 | reduce --fold {} { |block, files|
                let lines = (textLines $block | skip 1)
                let start = ($lines | enumerate | where { |line| ($line.item | str starts-with "@@") or ($line.item | str starts-with "Binary files") } | get -o 0.index)
                # the file's name: the last of "--- a/name", "+++ b/name", "rename to name" that is not /dev/null
                let path = ($lines | take ($start | default 0) | parse --regex '^(?<kind>\+\+\+|---|rename to) (?<name>.*)$' | each { |line|
                    let name = (gitName $line.name)
                    if $line.kind == "rename to" { $name } else if $name == "/dev/null" { null } else { $name | str substring 2.. }
                } | compact | last 1 | get -o 0)
                if $path == null or $start == null { return $files }
                mut places = []
                mut rows = []
                mut number = 0
                for line in ($lines | skip $start) {
                    if ($line | str starts-with "@@") {
                        if ($rows | is-not-empty) { $places = ($places | append [ $rows ]) }
                        $rows = []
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
                if ($rows | is-not-empty) { $places = ($places | append [ $rows ]) }
                let hidden = if $full { 0 } else { [ 0 (($places | length) - $PATCH_LIMIT.places) ] | math max }
                let shown = ($places | take (($places | length) - $hidden) | enumerate | each { |place|
                    let rows = if $full { $place.item } else { foldRuns $place.item }
                    { over: (($place.item | length) - ($rows | where number != "..." | length)), rows: ((if $place.index > 0 { [ { number: "...", text: "" } ] } else { [] }) ++ $rows) }
                })
                let cut = $hidden > 0 or ($shown | any { |place| $place.over > 0 })
                $files | upsert $path (($shown | each { |place| $place.rows } | flatten)
                    ++ (if $hidden > 0 { [ { number: "", text: $"[($hidden) more places]" } ] } else { [] })
                    ++ (if $cut { [ { number: "", text: $"[all of it: ($everything) ($path)]" } ] } else { [] }))
            }
        }
        def diffExcluded [] {
            diffIgnored | each { |glob| $":\(exclude,glob\)**/($glob)" }
        }
        def commitPatch [repo: string, hash: string, --full] {
            let patch = (gitSafe $repo --no-pager show --format= --patch --no-color --no-ext-diff --no-textconv -M -C --root $hash -- . ...(diffExcluded) | complete | get stdout | readable $in)
            patchRows $patch $"git show ($hash | str substring 0..7) --" --full=$full
        }
        # the uncommitted changes under `specs` (paths inside the repository; none: all of it), new files included
        def worktreePatch [repo: string, specs: list<string>, --full] {
            let scope = (if ($specs | is-empty) { [ "." ] } else { $specs }) ++ (diffExcluded)
            let tracked = (gitSafe $repo --no-pager diff HEAD --patch --no-color --no-ext-diff --no-textconv -M -- ...$scope | complete | get stdout | readable $in)
            let added = (gitSafe $repo ls-files --others --exclude-standard -z -- ...$scope | complete | get stdout | split row (char nul) | where { |path| $path != "" } | each { |path|
                gitSafe $repo --no-pager diff --no-index --patch --no-color --no-ext-diff --no-textconv -- /dev/null $path | complete | get stdout | readable $in
            } | str join)
            patchRows ($tracked + $added) "cfg status -d full" --full=$full
        }
        # ---- How a line of a file is printed ----
        # Rules, the same in every report. The colour always says whose the text is: the colour of the row's
        # sign or of the column its number stands in, never another one.
        #   1. A line is coloured only where it differs from the line it replaced; a new or removed line, whole.
        #   2. Spaces and tabs inside such a difference:
        #        at its start or end           a dot (a tab: " -> ") on the background of the change. Nothing
        #                                      else is there to show them: "x;" -> "x;  # note"
        #        between changed characters    gray dots and gray " -> " without a background, however many
        #                                      spaces and tabs stand there in a row: the characters show the change
        #      Spaces of a wholly new or removed line stay spaces, they are not what changed; its tabs are
        #      " -> " on the background.
        #      The old line of a conflict is gray, and what was taken out of it is not: the same marks there.
        #   3. Spaces and tabs at the end of a line, if the line it replaced did not end with the same: dots and
        #      " -> " on the background of the line's colour; a single space is a space on that background.
        #   4. A character that must not reach the terminal or cannot be seen is printed as its code on
        #      magenta: \x1b (control), \u{200b} (no width), \u{a0} (poses as a space). A letter of another
        #      alphabet that looks Latin, inside a word with Latin letters, keeps its shape on the same magenta.
        # a tab where it matters: four columns, as wide as an indent
        const TAB_MARK = " -> "
        # What a mark is printed in: a dim background of 256 colours with gray text, and on the console, which
        # has neither, one of its 8 backgrounds with black text.
        const MARK_STYLE = {
            wide: { green: (ansi --escape '90;48;5;22m'), yellow: (ansi --escape '90;48;5;58m'), red: (ansi --escape '90;48;5;52m'), blue: (ansi --escape '90;48;5;18m'), special: (ansi --escape '38;5;219;48;5;53m') }
            console: { green: (ansi --escape '30;42m'), yellow: (ansi --escape '30;43m'), red: (ansi --escape '30;41m'), blue: (ansi --escape '30;44m'), special: (ansi --escape '30;45m') }
        }
        const TEXT_MARK = { gray: (ansi --escape '90m') }
        const LOOKALIKE = '[аеорсухіјѕԁԛԝАВЕКМНОРСТХІЈЅαονρΑΒΕΖΗΙΚΜΝΟΡΤΥΧ]'
        # color: the colour of a change (green, yellow, blue; anything else counts as red), or "special"
        def markStyle [color: string] {
            let name = if $color == "special" { "special" } else if $color in [ $REPORT_COLOR.green $REPORT_COLOR.darkGreen ] { "green" } else if $color in [ $REPORT_COLOR.yellow $REPORT_COLOR.darkYellow ] { "yellow" } else if $color == $REPORT_COLOR.blueBright { "blue" } else { "red" }
            $MARK_STYLE | get (if (onConsole) { "console" } else { "wide" }) | get $name
        }
        # a byte that is not UTF-8, as readable hands it over
        const BAD_BYTE_BASE = 0x10ff80
        const BAD_BYTE = '[\u{10ff80}-\u{10ffff}]'
        # the code a character is printed as (rule 4), null for an ordinary one
        const INVISIBLE = '[\u{80}-\u{a0}\u{ad}\u{34f}\u{61c}\u{115f}\u{1160}\u{1680}\u{180e}\u{2000}-\u{200f}\u{2028}-\u{202f}\u{205f}-\u{206f}\u{2800}\u{3000}\u{3164}\u{feff}\u{fff9}-\u{fffb}\u{e0000}-\u{e007f}]'
        def charCode [char: string] {
            # a carriage return has a name: it comes with files from Windows, one at the end of every line
            if $char == "\r" { return '\CR' }
            let hex = { |number: int| $number | format number | get lowerhex | str replace "0x" "" }
            let bytes = ($char | into binary | encode hex | split chars | chunks 2 | each { |pair| $pair | str join | into int --radix 16 })
            if $char =~ '[\x00-\x08\x0a-\x1f\x7f]' { return ('\x' + ($char | into binary | encode hex | str lowercase)) }
            if $char !~ $BAD_BYTE and $char !~ $INVISIBLE { return null }
            # UTF-8 back to the number of the character: the first byte without its length bits, then 6 bits of each
            let lead = (($bytes | first) mod ([ 0 128 32 16 8 ] | get ($bytes | length)))
            let number = ($bytes | skip 1 | reduce --fold $lead { |byte, sum| $sum * 64 + ($byte mod 64) })
            # a byte that is not UTF-8 (see readable)
            if $char =~ $BAD_BYTE { '\x' + (do $hex ($number - $BAD_BYTE_BASE + 128)) } else { '\u{' + (do $hex $number) + '}' }
        }
        # indexes of the letters that pose as Latin: a look-alike in a word that has Latin letters too
        def posingLetters [chars: list<string>] {
            mut found = []
            mut word = []
            for entry in ($chars | enumerate | append { index: -1, item: " " }) {
                if $entry.item =~ '^\p{L}$' { $word = ($word | append $entry); continue }
                if ($word | any { |letter| $letter.item =~ '^[A-Za-z]$' }) { $found = $found ++ ($word | where { |letter| $letter.item =~ $LOOKALIKE } | get index) }
                $word = []
            }
            $found
        }
        # where `a` differs from `b`, as { from, to } in a: what is left without the characters the two lines
        # share at the start and at the end
        def diffRange [a: list<string>, b: list<string>] {
            let most = ([ ($a | length) ($b | length) ] | math min)
            mut head = 0
            while $head < $most and ($a | get $head) == ($b | get $head) { $head += 1 }
            mut tail = 0
            while $tail < ($most - $head) and ($a | get (($a | length) - 1 - $tail)) == ($b | get (($b | length) - 1 - $tail)) { $tail += 1 }
            { from: $head, to: (($a | length) - $tail) }
        }
        # characters `from`..<`to` of a line in one colour. role: "same", outside a difference; "part", a
        # difference inside a line (rule 2); "line", a line that is new or removed as a whole
        # A tab is " -> " only in a difference: gray between changed characters, on the background of the
        # change at its edge and in a line that is new or removed as a whole. Elsewhere it is four spaces.
        # Spaces are shown only in a difference: a space next to another space or a tab is a dot; a single
        # space stays a space: nobody miscounts it.
        # At the edge of the difference (no changed character on one side of them) they stand on the background
        # of the change, or nobody would see them; between changed characters they are gray and have none.
        # Changed text is never gray, so a gray dot or " -> " is not read as code.
        # joined: { left, right }, whether the difference goes on in another colour on that side, so that the
        # end of the piece is not an edge.
        def paintPiece [chars: list<string>, from: int, to: int, color: string, role: string, posing: list<int>, joined: record] {
            let piece = ($chars | skip $from | take ($to - $from))
            let text = ($piece | str join)
            if $text == "" { return "" }
            let simple = if $role == "part" { $text =~ '^[\x21-\x7e]*$' } else { $text =~ '^[\x20-\x7e]*$' }
            if $simple { return (if $color == "" { $text } else { $"($color)($text)($REPORT_COLOR.reset)" }) }
            # the spaces and tabs the piece starts and ends with are its edges
            let lead = if $joined.left { 0 } else { $text | parse --regex '^(?<blank>[ \t]*)' | get 0.blank | str length }
            let rest = if $joined.right { $piece | length } else { $text | str replace --regex '[ \t]+$' "" | split chars | length }
            let blank = { |i: int| $i >= 0 and ($chars | get -o $i) in [ " " "\t" ] }
            $piece | enumerate | each { |char|
                let at = $from + $char.index
                let code = if $at in $posing { $char.item } else { charCode $char.item }
                let edge = $char.index < $lead or $char.index >= $rest
                let mark = if $role != "part" { null } else if $char.item == "\t" { $TAB_MARK } else if $char.item == " " { if (do $blank ($at - 1)) or (do $blank ($at + 1)) { spaceDot } else { " " } }
                # first a character shown as its code; then a marked space or tab, on the background at an edge and
                # gray inside; then a tab that is not marked; then the character itself
                if $code != null { $"(markStyle special)($code)($REPORT_COLOR.reset)"
                } else if $mark != null and $edge { $"(markStyle $color)($mark)($REPORT_COLOR.reset)"
                } else if $mark == " " { " "
                } else if $mark != null { $"($TEXT_MARK.gray)($mark)($REPORT_COLOR.reset)"
                } else if $char.item == "\t" and $role == "line" { $"(markStyle $color)($TAB_MARK)($REPORT_COLOR.reset)"
                } else if $char.item == "\t" { "    "
                } else if $color == "" { $char.item } else { $"($color)($char.item)($REPORT_COLOR.reset)" }
            } | str join
        }
        # A line of a file ready to print. spans: [ { from, to, color } ], the differences, in order and not
        # overlapping; the rest is printed in --base (default: the terminal's own colour).
        # --dots: rule 2, for a line compared with the one it replaced. --trail: rule 3, the colour of the line's change.
        def paintLine [text: string, spans: list<record>, --base: string = "", --dots, --trail: string] {
            let chars = ($text | split chars)
            let length = ($chars | length)
            let kept = if $trail != null { $text | str replace --regex '[ \t]+$' "" | split chars | length } else { $length }
            let posing = if $text =~ $LOOKALIKE { posingLetters $chars } else { [] }
            mut out = ""
            mut at = 0
            # a line changed from its first character to its last is a new line: rule 2 is for a part of a line
            let dots = $dots and (($spans | is-empty) or ($spans | each { |span| $span.to - $span.from } | math sum) < $kept)
            let alone = { left: false, right: false }
            for span in $spans {
                let from = ([ $span.from $kept ] | math min)
                let to = ([ $span.to $kept ] | math min)
                $out += (paintPiece $chars $at $from $base "same" $posing $alone)
                $out += (paintPiece $chars $from $to $span.color (if $dots { "part" } else { "line" }) $posing { left: ($from in $spans.to), right: ($to in $spans.from) })
                $at = $to
            }
            $out += (paintPiece $chars $at $kept $base "same" $posing $alone)
            # one space is a space on the background, as everywhere; more are dots
            let tail = ($chars | skip $kept | each { |char| if $char == "\t" { $TAB_MARK } else if $length - $kept == 1 { " " } else { spaceDot } } | str join)
            if $tail == "" { $out } else { $"($out)(markStyle $trail)($tail)($REPORT_COLOR.reset)" }
        }
        # row index -> the text of the row it replaces or is replaced by, among removed lines directly followed by added ones
        def replacedRows [rows: list<record>] {
            mut pairs = {}
            mut minus = []
            mut plus = []
            for entry in ($rows | enumerate | append { index: -1, item: { text: " " } }) {
                let text = $entry.item.text
                # "[No newline at end of file]" between a removed line and the added one does not part them
                if ($text | str starts-with "[") { continue }
                if ($text | str starts-with "-") and ($plus | is-empty) {
                    $minus = ($minus | append $entry.index)
                } else if ($text | str starts-with "+") and ($minus | is-not-empty) {
                    $plus = ($plus | append $entry.index)
                } else {
                    # as many added as removed: one for one. Else an added line pairs with the next removed one it is similar to
                    mut next = 0
                    for added in ($plus | enumerate) {
                        let new = ($rows | get $added.item | get text)
                        let found = if ($minus | length) == ($plus | length) { $added.index } else {
                            $minus | enumerate | skip $next | where { |old| similarLines ($rows | get $old.item | get text | str substring 1..) ($new | str substring 1..) } | get -o 0.index
                        }
                        if $found == null { continue }
                        $next = $found + 1
                        let old = ($minus | get $found)
                        $pairs = ($pairs | upsert ($old | into string) $new | upsert ($added.item | into string) ($rows | get $old | get text))
                    }
                    $minus = (if ($text | str starts-with "-") { [ $entry.index ] } else { [] })
                    $plus = []
                }
            }
            $pairs
        }
        # the characters of a line without the spaces and tabs at its end: those are never a part of a
        # difference, rule 3 shows them
        def lineChars [text: string] {
            $text | str replace --regex '[ \t]+$' "" | split chars
        }
        # those spaces and tabs
        def lineTail [text: string] {
            $text | parse --regex '(?<blank>[ \t]*)$' | get 0.blank
        }
        # Rows of patchRows: the line's number, then +, - or a space right before the text, so that the
        # indentation is seen as it is. `indent`: where the rows start; "..." between two places starts there
        # too and takes no part in the width of the numbers.
        def printHunkRows [rows: list<record>, indent: string] {
            let width = ($rows | where number != "..." | each { |row| $row.number | str length } | append 1 | math max)
            let pairs = (replacedRows $rows)
            for entry in ($rows | enumerate) {
                let text = $entry.item.text
                if $entry.item.number == "..." { print $"($indent)($REPORT_COLOR.darkGray)...($REPORT_COLOR.reset)"; continue }
                let number = $"($indent)($REPORT_COLOR.darkGray)($entry.item.number | fill --alignment right --width $width)($REPORT_COLOR.reset) "
                if ($text | str starts-with "[") { print $"($number)($REPORT_COLOR.darkGray)($text)($REPORT_COLOR.reset)"; continue }
                let sign = ($text | str substring 0..0)
                let body = ($text | str substring 1..)
                let color = if $sign == "+" { $REPORT_COLOR.green } else if $sign == "-" { $REPORT_COLOR.red } else { "" }
                let other = ($pairs | get -o ($entry.index | into string))
                let shown = if $color == "" {
                    paintLine $body []
                } else if $other == null {
                    paintLine $body [ { from: 0, to: (lineChars $body | length), color: $color } ] --trail $color
                } else {
                    # spaces at the end that the line had before as well are not a change
                    let before = ($other | str substring 1..)
                    paintLine $body [ (diffRange (lineChars $body) (lineChars $before) | insert color $color) ] --dots --trail (if (lineTail $body) == (lineTail $before) { null } else { $color })
                }
                print $"($number)($color)($sign)($REPORT_COLOR.reset)($shown)"
            }
        }
        const MARKER_SIZE = 40
        # What Git printed, as text. A byte that is not UTF-8 becomes a character of the last 128 of Unicode,
        # U+10FF80 + (byte - 0x80), which charCode prints as the byte: "\xe9". No font or text uses those.
        # The text is read with the encoding "x-user-defined", which reads every byte from 0x80 up as one
        # character, U+F780 + (byte - 0x80); whatever is good UTF-8 there is read again as UTF-8.
        # one character of UTF-8 as that encoding reads it, byte by byte (the table of RFC 3629: no longer
        # forms of a shorter one, no halves of UTF-16 pairs, nothing above U+10FFFF)
        const UTF8_SEQUENCE = ([
            '[\u{f7c2}-\u{f7df}][\u{f780}-\u{f7bf}]'                          # C2-DF 80-BF
            '\u{f7e0}[\u{f7a0}-\u{f7bf}][\u{f780}-\u{f7bf}]'                    # E0 A0-BF 80-BF
            '[\u{f7e1}-\u{f7ec}][\u{f780}-\u{f7bf}]{2}'                       # E1-EC 80-BF 80-BF
            '\u{f7ed}[\u{f780}-\u{f79f}][\u{f780}-\u{f7bf}]'                    # ED 80-9F 80-BF
            '[\u{f7ee}-\u{f7ef}][\u{f780}-\u{f7bf}]{2}'                       # EE-EF 80-BF 80-BF
            '\u{f7f0}[\u{f790}-\u{f7bf}][\u{f780}-\u{f7bf}]{2}'                 # F0 90-BF 80-BF 80-BF
            '[\u{f7f1}-\u{f7f3}][\u{f780}-\u{f7bf}]{3}'                       # F1-F3 80-BF 80-BF 80-BF
            '\u{f7f4}[\u{f780}-\u{f78f}][\u{f780}-\u{f7bf}]{2}'                 # F4 80-8F 80-BF 80-BF
        ] | str join "|")
        def readable [output: any] {
            if ($output | describe) != "binary" { return $output }
            let text = ($output | decode utf-8)
            if not ($text | str contains "\u{fffd}") { return $text }
            $output | decode x-user-defined | parse --regex ('(?s)(?<good>[^\u{f780}-\u{f7ff}]+|' + $UTF8_SEQUENCE + ')|(?<byte>.)') | each { |piece|
                if ($piece.byte | is-empty) { $piece.good | encode x-user-defined | decode utf-8 } else {
                    char --integer ($BAD_BYTE_BASE - 128 + ($piece.byte | encode x-user-defined | into int))
                }
            } | str join
        }
        # The number each row of a merged file has in the file of one side; null for a line between the
        # conflicts that this side does not have (the other side changed it, and Git merged that).
        # The side's lines of the merged text are compared with its real file: where Git's diff finds no
        # difference, the line is the same one, and its number is moved by what the differences before it add.
        def sideNumbers [repo: string, all: list<record>, side: string, real: string] {
            let folder = (mktemp --directory)
            $all | each { |row| if $row.kind == "plain" { [ $row.text ] } else { $row | get $side } } | flatten | str join "\n" | save ($folder | path join merged)
            textLines $real | str join "\n" | save ($folder | path join real)
            let diff = (gitSafe $repo diff --no-index --no-color -U0 ($folder | path join real) ($folder | path join merged) | complete | get stdout)
            rm --recursive $folder
            # "@@ -<line>,<lines> +<line>,<lines> @@": so many lines of the real file stand as so many of the
            # merged text, from that line on; ",1" is left out. No lines of the merged text: the line named is
            # the one before the place they would stand at.
            #   come: the lines of the merged text, gone: those of the real file, last: the last merged line of the difference
            let count = { |text: any| if ($text | is-empty) { 1 } else { $text | into int } }
            let hunks = ($diff | parse --regex '(?m)^@@ -\d+(?:,(?<gone>\d+))? \+(?<at>\d+)(?:,(?<come>\d+))? @@' | each { |hunk|
                let come = (do $count $hunk.come)
                { first: ($hunk.at | into int), last: (($hunk.at | into int) + ([ ($come - 1) 0 ] | math max)), gone: (do $count $hunk.gone), come: $come }
            })
            mut numbers = []
            mut place = 1  # the line of the merged text the row starts at
            for row in $all {
                let at = $place
                let foreign = $row.kind == "plain" and ($hunks | any { |hunk| $hunk.come > 0 and $at >= $hunk.first and $at <= $hunk.last })
                # every difference above the line moved it by the lines it added or took out
                let moved = ($hunks | where last < $at | each { |hunk| $hunk.come - $hunk.gone } | append 0 | math sum)
                $numbers = $numbers ++ [ (if $foreign { null } else { $at - $moved }) ]
                $place += (if $row.kind == "plain" { 1 } else { $row | get $side | length })
            }
            $numbers
        }
        # The rows of a conflict from the three versions of a file (ids of Git's objects): merged with markers
        # no line of a file looks like, so a line that looks like Git's marker stays a line.
        def conflictRows [repo: string, ids: record] {
            let text = { |id: string| readable (gitSafe $repo cat-file blob $id | complete | get stdout) }
            let merged = (readable (gitSafe $repo merge-file --object-id -p --diff3 $"--marker-size=($MARKER_SIZE)" $ids.remote $ids.before $ids.local | complete | get stdout))
            (conflictBlocks --size $MARKER_SIZE --files { repo: $repo, remote: (do $text $ids.remote), local: (do $text $ids.local) } $merged).rows
        }
        # one side deleted the file: the other side's file, whole, as one block; nothing for a file that is not text
        def oneSideRows [side: string, text: string] {
            let lines = if ($text | str contains (char nul)) { [] } else { textLines $text }
            if ($lines | is-empty) { [] } else { [ ({ kind: "block", numbers: { remote: 1, local: 1 }, before: [], remote: [], local: [] } | upsert $side $lines) ] }
        }
        # A file left in conflict in the repository (cfg status), as a file of mergeConflict. Git keeps the
        # three versions in the index: 1 before, 2 the commit the work stopped on, 3 the one being added to it.
        # After git merge or cherry-pick the second is local; in a rebase (cfg sync) and when the uncommitted
        # changes are put back after a sync it is remote's, and the third is the local work.
        def indexConflict [repo: string, path: string] {
            let exists = { |name: string| [ (gitDirectory $repo) $name ] | path join | path exists }
            let rebasing = (do $exists "rebase-merge") or (do $exists "rebase-apply")
            let oursLocal = (do $exists "MERGE_HEAD") or (not $rebasing and ((do $exists "CHERRY_PICK_HEAD") or (do $exists "REVERT_HEAD")))
            let stages = (gitSafe $repo ls-files --unmerged -z -- $":\(literal\)($path)" | complete | get stdout | split row (char nul) | where { |entry| $entry != "" }
                | each { |entry| $entry | split row (char tab) | first | split row " " | { id: $in.1, stage: $in.2 } })
            let id = { |stage: string| $stages | where stage == $stage | get -o 0.id }
            let ids = { before: (do $id "1"), remote: (do $id (if $oursLocal { "3" } else { "2" })), local: (do $id (if $oursLocal { "2" } else { "3" })) }
            let sides = ([ (if $ids.before != null { "1" }) (if $ids.remote != null { "2" }) (if $ids.local != null { "3" }) ] | compact)
            let full = ([ $repo $path ] | path join)
            let rows = if ($ids | values | all { |id| $id != null }) {
                conflictRows $repo $ids
            } else if $ids.remote != null and $ids.local != null {
                # both added the file: there is no old version to merge with, so the file with Git's markers is read
                if ($full | path type) == "file" { (conflictBlocks --merged=$oursLocal (readable (open --raw $full))).rows } else { [] }
            } else if $ids.remote != null or $ids.local != null {
                let side = if $ids.remote != null { "remote" } else { "local" }
                oneSideRows $side (readable (gitSafe $repo cat-file blob ($ids | get $side) | complete | get stdout))
            } else { [] }
            { path: $path, sides: $sides, rows: $rows, remoteName: "", localName: "", remotePath: "", localPath: "", remark: "" }
        }
        # A merged file with Git's conflict markers (diff3 style) -> { rows, remotePath, localPath }.
        # rows, in the order they are printed: { kind: "block", before, remote, local } with the lines of the
        # three versions, { kind: "plain", text } for the two unchanged lines around a block, { kind: "gap" }
        # for what is left out. A block and a plain row carry their line numbers in remote's and in the local file.
        # Git adds ":path" to a marker when the file is named differently on the two sides.
        # --size: how many characters a marker has; without it, as many as the first marker of the file (a
        # file may ask for its own number in .gitattributes). --merged: the file is left by `git merge`,
        # which puts the local version first; a rebase and merge-tree put remote's first.
        # --files: { repo, remote, local }, the text of the two files: the numbers are then those of the lines
        # in these files (sideNumbers), not in the merged text, which also holds what the other side changed.
        def conflictBlocks [text: string, --size: int, --merged, --files: record] {
            let size = ($size | default ($text | parse --regex '(?m)^(?<mark><{7,}) ' | get -o 0.mark | default "<<<<<<<" | str length))
            let mark = { |char: string| "" | fill --character $char --width $size }
            let starts = { open: $"(do $mark '<') ", before: (do $mark "|"), middle: (do $mark "="), close: $"(do $mark '>') " }
            let order = if $merged { [ local remote ] } else { [ remote local ] }
            mut all = []
            # the name each side has for the file, from the markers of the last block: the same in all of them
            mut paths = { remote: "", local: "" }
            mut side = ""
            mut numbers = { remote: 1, local: 1 }
            mut block = {}
            for line in (textLines $text) {
                # in a file with Windows line ends Git ends its markers the same way
                let marker = ($line | str trim --right --char "\r")
                if ($marker | str starts-with $starts.open) {
                    $block = { kind: "block", numbers: $numbers, before: [], remote: [], local: [] }
                    $side = $order.0
                    $paths = ($paths | upsert $order.0 ($marker | parse --regex '^<+ [^:]+:(?<path>.+)$' | get -o 0.path | default ""))
                } else if $side != "" and ($marker | str starts-with $starts.before) {
                    $side = "before"
                } else if $side != "" and $marker == $starts.middle {
                    $side = $order.1
                } else if $side != "" and ($marker | str starts-with $starts.close) {
                    $all = ($all | append $block)
                    $side = ""
                    $paths = ($paths | upsert $order.1 ($marker | parse --regex '^>+ [^:]+:(?<path>.+)$' | get -o 0.path | default ""))
                } else if $side == "" {
                    $all = ($all | append { kind: "plain", numbers: $numbers, text: $line })
                    $numbers = { remote: ($numbers.remote + 1), local: ($numbers.local + 1) }
                } else {
                    $block = ($block | upsert $side (($block | get $side) | append $line))
                    if $side != "before" { $numbers = ($numbers | upsert $side (($numbers | get $side) + 1)) }
                }
            }
            let all = if $files == null { $all } else {
                let remote = (sideNumbers $files.repo $all "remote" $files.remote)
                let local = (sideNumbers $files.repo $all "local" $files.local)
                $all | enumerate | each { |row| $row.item | merge { numbers: { remote: ($remote | get $row.index), local: ($local | get $row.index) } } }
            }
            let near = ($all | enumerate | where { |row| $row.item.kind == "block" } | each { |row| seq ($row.index - 2) ($row.index + 2) } | flatten)
            mut rows = []
            mut skipped = false
            for row in ($all | enumerate) {
                if $row.index in $near {
                    if $skipped and ($rows | is-not-empty) { $rows = ($rows | append { kind: "gap" }) }
                    $rows = ($rows | append $row.item)
                    $skipped = false
                } else { $skipped = true }
            }
            { rows: $rows, remotePath: $paths.remote, localPath: $paths.local }
        }
        # What stops `local` from being replayed on `remote`, from a merge made in memory (nothing in the
        # repository changes); null when they merge cleanly. --base: the commit both are compared with, when it
        # is not their common ancestor (one commit of a rebase: its parent).
        # A file is listed with the sides that have it (1 = before, 2 = remote, 3 = local) and with what Git
        # says of it; a file renamed differently on the two sides is one entry under its old name.
        def mergeConflict [repo: string, remote: string, local: string, --base: string] {
            let baseArgs = if $base == null { [] } else { [ $"--merge-base=($base)" ] }
            let merge = (gitSafe $repo -c merge.conflictStyle=diff3 merge-tree --write-tree -z ...$baseArgs $remote $local | complete)
            if $merge.exit_code != 1 { return null }
            let fields = ($merge.stdout | split row (char nul))
            let end = ($fields | enumerate | where { |field| $field.index > 0 and $field.item == "" } | get -o 0.index | default ($fields | length))
            let stages = ($fields | take $end | skip 1 | each { |entry|
                let parts = ($entry | split row (char tab))
                { path: ($parts | skip 1 | str join (char tab)), side: ($parts.0 | split row " " | get 2), id: ($parts.0 | split row " " | get 1) }
            })
            # after the files: <number of paths> <paths> <type> <sentence>, for every remark of Git
            mut remarks = []
            mut at = $end + 1
            while $at < ($fields | length) and ($fields | get $at) != "" {
                let count = ($fields | get $at | into int)
                $remarks = ($remarks | append { paths: ($fields | skip ($at + 1) | take $count), type: ($fields | get ($at + $count + 1)), text: ($fields | get ($at + $count + 2) | str trim) })
                $at += $count + 3
            }
            let remarks = ($remarks | where { |remark| $remark.type | str starts-with "CONFLICT" })
            let twice = ($remarks | where type == "CONFLICT (rename/rename)")
            let files = ($stages | get path | uniq | where { |path| $twice | all { |remark| $path not-in ($remark.paths | skip 1) } } | each { |path|
                let sides = ($stages | where path == $path | get side)
                let names = ($twice | where { |remark| $remark.paths.0 == $path } | get -o 0.paths)
                let entry = { path: $path, sides: $sides, remoteName: ($names | get -o 1 | default ""), localName: ($names | get -o 2 | default ""), remark: ($remarks | where { |remark| $path in $remark.paths } | get -o 0.text | default "") }
                if "2" in $sides and "3" in $sides {
                    let merged = (conflictBlocks (readable (gitSafe $repo cat-file blob $"($fields.0):($path)" | complete | get stdout)))
                    # The lines come from a merge of the three versions with markers no line of a file looks
                    # like; the file Git merged gives only the names. Without an old version: that file.
                    let ids = ([ "2" "1" "3" ] | each { |side| $stages | where path == $path and side == $side | get -o 0.id })
                    let rows = if ($ids | length) < 3 { $merged.rows } else { conflictRows $repo { remote: $ids.0, before: $ids.1, local: $ids.2 } }
                    $entry | merge $merged | merge { rows: $rows }
                } else {
                    # one side deleted the file: the other side's file, whole, as one block
                    let side = if "2" in $sides { "remote" } else { "local" }
                    let text = (gitSafe $repo cat-file blob $"(if $side == "remote" { $remote } else { $local }):($path)" | complete | get stdout)
                    $entry | merge { remotePath: "", localPath: "", rows: (oneSideRows $side (readable $text)) }
                }
            })
            { files: $files, remote: $remote, local: $local }
        }
        const CONFLICT_SIDES = [ [name color]; [before (ansi --escape '0m')] [remote (ansi --escape '93m')] [local (ansi --escape '92m')] ]
        # what each side did to a file, in a few words
        def conflictActions [file: record] {
            let actions = if $file.remoteName != "" {
                [ $"renamed -> ($file.remoteName)" $"renamed -> ($file.localName)" ]
            } else if $file.remotePath not-in [ "" $file.path ] {
                [ "edited" "renamed, edited" ]
            } else if $file.localPath not-in [ "" $file.path ] {
                [ "renamed, edited" "edited" ]
            } else {
                match ($file.sides | str join) {
                    "123" => [ "edited" (if ($file.rows | is-empty) { "edited, and Git cannot merge it" } else { "edited" }) ]
                    "23" => [ "added" "added" ]
                    "12" => [ "edited" "deleted" ]
                    "13" => [ "deleted" "edited" ]
                    # a file renamed differently by the two sides, in the repository: three names, a version each
                    "1" => [ "renamed" "renamed" ]
                    "2" => [ "this name" "another name" ]
                    "3" => [ "another name" "this name" ]
                    _ => []
                }
            }
            if ($actions | is-empty) { return ($file.remark | str replace --regex '^CONFLICT \([^)]*\): ' "") }
            $"($CONFLICT_SIDES.1.color)remote:($REPORT_COLOR.reset) ($actions.0)  ($CONFLICT_SIDES.2.color)local:($REPORT_COLOR.reset) ($actions.1)"
        }
        # What the two sides took out of a line of the old version, as spans for paintLine, in the dark
        # colours of what is gone: remote's part dark yellow, the local part dark green, what both took out red.
        # A range is { from, to } in the line; a side that left the line as it was has from == to.
        def removedSpans [length: int, remote: record, local: record] {
            [ 0 $length $remote.from $remote.to $local.from $local.to ] | uniq | sort | window 2 | each { |piece|
                let byRemote = $piece.0 >= $remote.from and $piece.1 <= $remote.to
                let byLocal = $piece.0 >= $local.from and $piece.1 <= $local.to
                let color = if $byRemote and $byLocal { $REPORT_COLOR.red } else if $byRemote { $REPORT_COLOR.darkYellow } else if $byLocal { $REPORT_COLOR.darkGreen } else { null }
                if $color == null { null } else { { from: $piece.0, to: $piece.1, color: $color } }
            } | compact
        }
        # whether a new line is the old one edited rather than another line: at least half of the longer of
        # the two is the same at their start and end
        def similarLines [old: string, new: string] {
            let a = (lineChars $old)
            let b = (lineChars $new)
            let differs = (diffRange $a $b)
            let shared = ($a | length) - ($differs.to - $differs.from)
            $a == $b or ($shared > 0 and $shared * 2 >= ([ ($a | length) ($b | length) ] | math max))
        }
        # What one side did to the old lines of a block: the old lines from `from` up to `to` became other
        # lines (found as in diffRange: whatever is equal at the start and at the end of the two versions is kept).
        #   at     for every old line of the range: { line: what it became (null: deleted), above: the lines
        #          added before it }
        #   below  the lines added after the last old line that has a pair
        # As many new lines as old ones: one for one, in order. Else each new line, in order, is the next old
        # line it is similar to (similarLines), or an added line if there is none.
        def sideChange [before: list<string>, side: list<string>] {
            let range = (diffRange $before $side)
            let old = ($before | skip $range.from | take ($range.to - $range.from))
            let lines = ($side | skip $range.from | take (($side | length) - (($before | length) - $range.to) - $range.from))
            if ($old | length) == ($lines | length) { return ($range | merge { at: ($lines | each { |line| { line: $line, above: [] } }), below: [] }) }
            mut pairs = {}
            mut added = []
            mut next = 0
            for line in $lines {
                let found = ($old | enumerate | skip $next | where { |entry| similarLines $entry.item $line } | get -o 0.index)
                if $found == null { $added = ($added | append $line); continue }
                $pairs = ($pairs | insert ($found | into string) { line: $line, above: $added })
                $added = []
                $next = $found + 1
            }
            let pairs = $pairs
            $range | merge { at: (0..<($old | length) | each { |i| $pairs | get -o ($i | into string) | default { line: null, above: [] } }), below: $added }
        }
        # The longest run of characters that is in both lists -> { a, b: where it starts in each, length },
        # null if they share no character. Every run of `a`, the longest first, is looked for in `b`: slow
        # for long lists, so the callers give it only what was changed in a line.
        def commonRun [a: list<string>, b: list<string>] {
            let text = ($b | str join)
            # the first run of `a` that long that `b` has too
            let shared = { |length: int|
                0..(($a | length) - $length) | each { |start| { start: $start, run: ($a | skip $start | take $length | str join) } } | where { |piece| $text | str contains $piece.run } | get -o 0
            }
            # if they share a run, they share every shorter one: the longest is found by halving
            mut least = 0
            mut most = ([ ($a | length) ($b | length) ] | math min)
            while $least < $most {
                let middle = ($least + $most + 1) // 2
                if (do $shared $middle) == null { $most = $middle - 1 } else { $least = $middle }
            }
            if $least == 0 { return null }
            let found = (do $shared $least)
            { a: $found.start, b: ($text | split row $found.run | first | split chars | length), length: $least }
        }
        const COMMON_RUN_LIMIT = 200
        # where a side's new line differs from the old one, for paintLine: in the side's colour. Blue is the
        # longest run of characters the other side's new line (null: it has none here) put in as well,
        # wherever it stands in what the two put in: "L-shared-R" and "X-shared-Y" share "-shared-".
        # Three characters at least, or it is chance; shorter only if it is all that one of the sides put in.
        def sideSpans [line: string, old: list<string>, other: any, color: string] {
            let mine = (lineChars $line)
            let changed = (diffRange $mine $old)
            let whole = [ ($changed | insert color $color) ]
            if $other == null { return $whole }
            let theirs = (lineChars $other)
            let their = (diffRange $theirs $old)
            let put = ($mine | skip $changed.from | take ($changed.to - $changed.from))
            let theirPut = ($theirs | skip $their.from | take ($their.to - $their.from))
            if ($put | length) > $COMMON_RUN_LIMIT or ($theirPut | length) > $COMMON_RUN_LIMIT { return $whole }
            # the two rows must name the same run when several are as long ("foo-bar" and "bar-foo"): both
            # look it up in the same order
            let first = ($put | str join) <= ($theirPut | str join)
            let run = if $first { commonRun $put $theirPut } else { commonRun $theirPut $put | if $in == null { null } else { { a: $in.b, length: $in.length } } }
            if $run == null or ($run.length < 3 and $run.length < ([ ($put | length) ($theirPut | length) ] | math min)) { return $whole }
            let from = $changed.from + $run.a
            [ { from: $changed.from, to: $from, color: $color } { from: $from, to: ($from + $run.length), color: $REPORT_COLOR.blueBright } { from: ($from + $run.length), to: $changed.to, color: $color } ] | where { |span| $span.to > $span.from }
        }
        # One block of a conflict -> what is printed for it, old line by old line, as units { kind, rows }
        # with rows of { remote, local: the number in that column or null, text }. For every old line that
        # somebody touched, up to three rows:
        #   no number       the old line, gray. What was taken out of it: dark yellow (by remote), dark green
        #                   (by local), red (by both); a line a side deleted is taken out whole
        #   remote's number remote's line now: uncoloured if remote left the old line as it was, else yellow
        #                   where it differs from the old line. No row if remote deleted the line
        #   local's number  the same for local, in green
        # In a side's row, blue is what the other side put in as well: both rows are still printed, each
        # under its own number. An old line nobody touched: one uncoloured row with both numbers.
        # A side that put another number of lines in place of a range (or added lines where there were
        # none) has them whole in its colour, after the last old line of the range (kind "remote"/"local").
        def blockUnits [row: record] {
            let sides = [ remote local ] | each { |name| sideChange $row.before ($row | get $name) | insert name $name | insert color ($CONFLICT_SIDES | where name == $name | get 0.color) }
            # the lines a side added before old line i (after the last one: i is the number of old lines)
            let added = { |side: record, i: int|
                (if $i >= $side.from and $i < $side.to { $side.at | get ($i - $side.from) | get above } else { [] }) ++ (if $i == $side.to { $side.below } else { [] })
            }
            # the row of a line that `names` have: their next numbers, which are then used up
            let take = { |next: record, names: list<string>, text: string|
                $names | reduce --fold { remote: null, local: null, text: $text } { |name, shown| $shown | upsert $name ($next | get $name) }
            }
            let used = { |next: record, names: list<string>| $names | reduce --fold $next { |name, numbers| $numbers | upsert $name (($numbers | get $name) + 1) } }
            mut next = $row.numbers
            mut units = []
            for i in 0..($row.before | length) {
                # the added lines, whole in the side's colour; blue if the other side added the same line here
                for side in ($sides | enumerate) {
                    let theirs = (do $added ($sides | get (1 - $side.index)) $i)
                    for line in (do $added $side.item $i | enumerate) {
                        let color = if ($theirs | get -o $line.index) == $line.item { $REPORT_COLOR.blueBright } else { $side.item.color }
                        let text = (paintLine $line.item [ { from: 0, to: ($line.item | split chars | length), color: $color } ] --dots --trail $color)
                        $units = ($units | append { kind: $side.item.name, rows: [ (do $take $next [ $side.item.name ] $text) ] })
                        $next = (do $used $next [ $side.item.name ])
                    }
                }
                if $i == ($row.before | length) { break }
                let old = ($row.before | get $i)
                let chars = (lineChars $old)
                let touching = ($sides | where { |side| $i >= $side.from and $i < $side.to })
                if ($touching | is-empty) {
                    $units = ($units | append { kind: "", rows: [ (do $take $next [ remote local ] (paintLine $old [])) ] })
                    $next = (do $used $next [ remote local ])
                    continue
                }
                # each side here: touched (changed or deleted this line), line (what it has in place of it;
                # null: nothing, or not one line for one), taken (what it took out of the old line)
                let here = ($sides | each { |side|
                    let touched = $side.name in $touching.name
                    let line = if $touched { $side.at | get ($i - $side.from) | get line } else { null }
                    let taken = if not $touched { { from: 0, to: 0 } } else if $line == null { { from: 0, to: ($chars | length) } } else { diffRange $chars (lineChars $line) }
                    # the side changed the spaces and tabs at the end of the old line, or took them out with the line
                    let untailed = $touched and ($line == null or (lineTail $line) != (lineTail $old))
                    $side | merge { touched: $touched, line: $line, taken: $taken, untailed: $untailed }
                })
                let tail = if $here.0.untailed and $here.1.untailed { $REPORT_COLOR.red } else if $here.0.untailed { $REPORT_COLOR.darkYellow } else if $here.1.untailed { $REPORT_COLOR.darkGreen } else { null }
                mut rows: list<any> = [ { remote: null, local: null, text: (paintLine $old (removedSpans ($chars | length) $here.0.taken $here.1.taken) --base $REPORT_COLOR.darkGray --dots --trail $tail) } ]
                for side in ($here | enumerate) {
                    let name = $side.item.name
                    if not $side.item.touched {
                        $rows = ($rows | append (do $take $next [ $name ] (paintLine $old [])))
                        $next = (do $used $next [ $name ])
                    } else if $side.item.line != null {
                        let other = ($here | get (1 - $side.index) | get line)
                        $rows = ($rows | append (do $take $next [ $name ] (paintLine $side.item.line (sideSpans $side.item.line $chars $other $side.item.color) --dots --trail (if $side.item.untailed { $side.item.color } else { null }))))
                        $next = (do $used $next [ $name ])
                    }
                }
                $units = ($units | append { kind: ($touching.name | str join "+"), rows: $rows })
            }
            $units
        }
        # how many units of one kind in a row are printed whole; of a longer run, half at its start and half
        # at its end, with "..." between. Lines nobody touched are never cut
        const BLOCK_LINES = 8
        def foldUnits [units: list<record>] {
            let half = $BLOCK_LINES // 2
            mut out = []
            mut run = []
            for unit in ($units | append { kind: "end", rows: [] }) {
                if ($run | is-not-empty) and $unit.kind != $run.0.kind {
                    $out = $out ++ (if ($run | length) > $BLOCK_LINES and $run.0.kind != "" { ($run | take $half) ++ [ { kind: "gap", rows: [] } ] ++ ($run | last $half) } else { $run })
                    $run = []
                }
                $run = ($run | append $unit)
            }
            $out
        }
        # Rows of conflictBlocks. Two columns of numbers before every line: remote's, then the local one, each
        # as wide as its own numbers and in the colour of its side; "-" where that version has no such line.
        # "..." stands at the start of the row, outside the columns. --full: nothing is shortened.
        def printConflictRows [rows: list<record>, indent: string, --full] {
            let numbered = ($rows | where kind != "gap")
            let widths = {
                remote: ($numbered | each { |row| ($row.numbers.remote | default 0) + ($row.remote? | default [] | length) } | append 1 | math max | into string | str length)
                local: ($numbered | each { |row| ($row.numbers.local | default 0) + ($row.local? | default [] | length) } | append 1 | math max | into string | str length)
            }
            # the two columns of one row; a side without a number there gets "-"
            let columns = { |remote: any, local: any|
                [ [ $remote $widths.remote $CONFLICT_SIDES.1.color ] [ $local $widths.local $CONFLICT_SIDES.2.color ] ] | each { |cell|
                    $"(if $cell.0 == null { $REPORT_COLOR.darkGray } else { $cell.2 })($cell.0 | default '-' | fill --alignment right --width $cell.1)($REPORT_COLOR.reset)"
                } | str join " "
            }
            let gap = $"($indent)($REPORT_COLOR.darkGray)...($REPORT_COLOR.reset)"
            for row in $rows {
                if $row.kind == "gap" { print $gap; continue }
                if $row.kind == "plain" { print $"($indent)(do $columns $row.numbers.remote $row.numbers.local)  (paintLine $row.text [])"; continue }
                let units = (blockUnits $row)
                for unit in (if $full { $units } else { foldUnits $units }) {
                    if $unit.kind == "gap" { print $gap; continue }
                    for line in $unit.rows { print $"($indent)(do $columns $line.remote $line.local)  ($line.text)" }
                }
            }
        }
        # conflict: the record of mergeConflict; remote and local name the commits shown as the two sides.
        # --kept: the files are left with Git's conflict markers for the user to resolve.
        def printConflict [repo: string, conflict: record, --kept] {
            print $"($REPORT_INDENT.section)($REPORT_COLOR.redBold)(glyph "✗" "x") conflict($REPORT_COLOR.reset)"
            for side in ($CONFLICT_SIDES | skip 1) {
                let commit = (historyCommits $repo [ ($conflict | get $side.name) ] | get 0)
                print $"($REPORT_INDENT.item)($side.color)($side.name | fill --width 6)($REPORT_COLOR.reset)  ($REPORT_COLOR.magenta)($commit.hash | str substring 0..7)($REPORT_COLOR.reset) (commitTitle (commitSigners $repo [ $commit.hash ] | get -o $commit.hash) $commit.subject $REPORT_COLOR.reset)"
            }
            for file in $conflict.files {
                # the same file under two names: the side that kept the old name is the one that did not rename
                let path = if $file.remotePath not-in [ "" $file.path ] { $"($file.remotePath) -> ($file.path)" } else if $file.localPath not-in [ "" $file.path ] { $"($file.localPath) -> ($file.path)" } else { $file.path }
                printFileLine $REPORT_INDENT.detail "U" $path "" --note $"  (conflictActions $file)"
                printConflictRows $file.rows $REPORT_INDENT.patch
            }
            if $kept {
                print $"($REPORT_INDENT.item)($REPORT_COLOR.yellowBold)left in the files for you: edit them, then git add <file> and git rebase --continue; cfg sync pushes the result($REPORT_COLOR.reset)"
                print $"($REPORT_INDENT.item)($REPORT_COLOR.darkGray)cfg status -d full shows what is left; git rebase --abort gives up($REPORT_COLOR.reset)"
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
        # --diff: the file's changed lines under its row, see DIFF_MODES
        def printCommitFiles [repo: string, hash: string, --mtime, --diff: string = "no"] {
            let rows = (gitSafe $repo diff-tree --no-commit-id -r --name-status -M -C --root $hash | complete | get stdout | lines)
            let stats = (gitSafe $repo diff-tree --no-commit-id -r --numstat -M -C --root $hash | complete | get stdout | lines)
            let all = if $diff == "no" { {} } else { commitPatch $repo $hash --full=($diff == "full") }
            let hunks = ($all | transpose path rows | take (if $diff == "full" { $all | columns | length } else { $PATCH_LIMIT.files }) | reduce --fold {} { |file, kept| $kept | insert $file.path $file.rows })
            let silent = ($all | columns | length) - ($hunks | columns | length)
            for entry in ($rows | enumerate) {
                let parts = ($entry.item | split row (char tab))
                let letter = ($parts | first | str substring 0..0)
                let newPath = (gitName ($parts | last))
                let path = if $letter in [ "R" "C" ] { $"(gitName ($parts | get 1)) -> ($newPath)" } else { $newPath }
                let stat = ($stats | get -o $entry.index | default "" | split row (char tab))
                let counts = if $letter == "T" or ($stat | length) < 2 or $stat.0 == "-" { "" } else {
                    $" ($REPORT_COLOR.white)\(($REPORT_COLOR.green)+($stat.0)($REPORT_COLOR.reset) ($REPORT_COLOR.red)-($stat.1)($REPORT_COLOR.reset)($REPORT_COLOR.white)\)($REPORT_COLOR.reset)"
                }
                # no mtime for files absent from the worktree (other branch), "?" only for deletions
                let date = if $mtime { (fileRecord $repo $letter $newPath).date } else { "" }
                let date = if $date == "?" and $letter != "D" { "" } else { $date }
                printFileLine $REPORT_INDENT.detail $letter $path $date --note $counts
                printHunkRows ($hunks | get -o $newPath | default []) $REPORT_INDENT.patch
            }
            if $silent > 0 { print $"($REPORT_INDENT.detail)($REPORT_COLOR.darkGray)[the lines of ($silent) more files: git -C ($repo) show ($hash | str substring 0..7)]($REPORT_COLOR.reset)" }
        }
        # with lock changes a commit gets two blocks, "Inputs:" then "Files:", both at the file indent
        def printCommitDetails [repo: string, hash: string, --mtime, --diff: string = "no"] {
            let changes = (commitFlakeInputs $repo $hash).changes
            if ($changes | is-not-empty) {
                print $"($REPORT_INDENT.detail)($REPORT_COLOR.section)Inputs:($REPORT_COLOR.reset)"
                printInputChanges $changes $REPORT_INDENT.detail
                print ""
                print $"($REPORT_INDENT.detail)($REPORT_COLOR.section)Files:($REPORT_COLOR.reset)"
            }
            printCommitFiles $repo $hash --mtime=$mtime --diff $diff
        }
        # A commit's message after who signed it: a known host in blue, UNSIGNED or UNKNOWN KEY in red. The name
        # comes from the signature. cfg also starts its messages with "HOST: " for the readers of GitHub: when that
        # is the signer, the name is not said twice and only its colon stays, in green; any other message is whole.
        # No signer while this host has no key to tell with.
        def commitTitle [signer: any, subject: string, color: string] {
            let subject = (cleanDiagnostic $subject)
            if $signer == null { return $"($color)($subject)($REPORT_COLOR.reset)" }
            if not $signer.known { return $"($REPORT_COLOR.redBold)($signer.name)($REPORT_COLOR.reset) ($color)($subject)($REPORT_COLOR.reset)" }
            let prefix = $"($signer.name): "
            let host = $"($REPORT_COLOR.blue)($signer.name)($REPORT_COLOR.reset)"
            if ($subject | str starts-with $prefix) {
                $"($host)($REPORT_COLOR.green):($REPORT_COLOR.reset) ($color)($subject | str substring ($prefix | str length)..)($REPORT_COLOR.reset)"
            } else {
                $"($host) ($color)($subject)($REPORT_COLOR.reset)"
            }
        }
        # A commit not signed by a known host always shows its lines.
        # --diff: asked for by the user; without it only a commit without a known signature shows its lines
        def printHistoryCommit [repo: string, letter: string, commit: record, --mtime, --diff: string] {
            let mark = (changeMark (if $letter == "A" { "N" } else { $letter }))
            let signer = (commitSigners $repo [ $commit.hash ] | get -o $commit.hash)
            print $"($REPORT_INDENT.item)($mark.color)($mark.text)  ($REPORT_COLOR.magenta)($commit.hash | str substring 0..7)($REPORT_COLOR.reset) (commitTitle $signer $commit.subject $mark.color)  ($REPORT_COLOR.darkGray)($commit.date)($REPORT_COLOR.reset)"
            let untrusted = $signer != null and not $signer.known
            printCommitDetails $repo $commit.hash --mtime=$mtime --diff ($diff | default (if $untrusted { "short" } else { "no" }))
        }
        # renamed (~) or only rehashed (no mark) commit, both yellow: historyDiff found the same tree under the new hash, so only the lock changes are listed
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
                    printRewrittenCommit $repo "M" $event
                } else if $event.kind == "rehashed" {
                    printRewrittenCommit $repo "" $event
                }
            }
        }
        # --diff: the lines of the commits too (cfg commit --diff shows what it commits and pushes)
        def printLocalDiff [repo: string, files: list<record>, commits: list<record>, --diff: string] {
            if ($files | is-empty) and ($commits | is-empty) { return }
            printSectionHeading "local"
            printLocalFiles $files
            for commit in $commits {
                printHistoryCommit $repo "A" $commit --mtime --diff $diff
            }
        }
        # A commit message, a file name or a line of Git's own output, safe to print: a control or invisible
        # character (an escape sequence that recolours or moves the cursor, a mark that reverses the line)
        # is shown as its code, \x1b or \u{202e}, and does nothing. Tab stays.
        def cleanDiagnostic [line: string] {
            if $line !~ '[\x00-\x08\x0a-\x1f\x7f]' and $line !~ $INVISIBLE and $line !~ $BAD_BYTE { return $line }
            $line | split chars | each { |char| charCode $char | default $char } | str join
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
            if $reason == "signature" { return }  # nothing was rewritten: the commits and their lines are the whole story
            let evidence = (revisionEvidence $repo $result.accepted $result.candidate)
            syncEvidence $repo $branch $"Rewrite from ($direction): ($reason)\n($evidence)" --quiet=$quiet --preview=$preview
        }
        def printCatastrophe [repo: string, diff: record, --asking] {
            let reason = match ($diff.reason? | default "") {
                "narHash" => "CATASTROPHE: narHash changed for the same rev"
                "signature" => ("NOT TRUSTED: not signed by a known host" + (if $asking { "" } else { "; cfg sync in a terminal asks to accept" }))
                _ => $"CATASTROPHE: ($diff.deleted | length) commits deleted"
            }
            print -e $"($REPORT_INDENT.item)($REPORT_COLOR.redBold)($reason)(if $asking { "" } else { ", branch skipped" })($REPORT_COLOR.reset)"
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
                    let unresolved = ((if $result.diff.reason? == "signature" { "NOT TRUSTED" } else { "CATASTROPHE" }) + " still unresolved (remote " + $short + "), branch skipped")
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
                    printLocalDiff $repo ($result.localFiles? | default []) ($result.pushed? | default []) --diff $result.pushedDiff?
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
                print $"($REPORT_INDENT.section)($REPORT_COLOR.redBold)both local and remote have new commits, switch to it to sync, branch skipped($REPORT_COLOR.reset)"
                return true
            }
            if $result.state == "conflict" {
                printBranchHeading $branch
                printConflict $repo $result.conflict --kept=($result.conflict.kept? | default false)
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
            printLocalDiff $repo $localFiles $pushed --diff $result.pushedDiff?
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
