# cfg

Commits, syncs and inspects the config repositories: `common` and one per host, all under `/etc/nixos`.
Every commit is signed with the host key and pushed, unless the repository is on hold.

## Which repository

| Written | Means |
|---|---|
| nothing | the repository the current directory is in; outside of any: this host's. `cfg sync`: every repository; `cfg commit`: `common` goes with it unless `-s` |
| `--hosts NAMES`, `-h NAMES` | the repositories of these names: every word up to the next flag. `--hosts com VICTUS` |
| `-h cur`, `-h com` | this host's, `common` |
| `-h PATH` | the repository that path is in (`.`, `~/work/nixos-common/sys`) |
| `--all`, `-a` | every repository |

## Paths

A relative path starts in the current directory, or in every repository of `--hosts` or `--all` when one is given.
A message and paths without a flag go before `--hosts`: `cfg commit fix fonts --hosts com VICTUS`.

| Written | Means |
|---|---|
| `sys/nix.nix` | that file |
| `config`, `config/`, `config/*` | the directory with everything in it, all three the same |
| `'*.nix'`, `'sys/*.nix'` | the files of that directory by mask; `*` does not go into directories, `**` does |

## Changed lines: `--diff`, `-d`

The same flag in every command; only what is taken without it differs.

| Value | Prints |
|---|---|
| `no`, `none`, `off` | the names of the files |
| `short` | at most 5 places per file; more than 8 removed or added lines in a row (a new or deleted file too): the first 4, `...`, the last 4 |
| `full`, `long`, `all` | every changed line |

| Command | Without the flag |
|---|---|
| `cfg status` | `no` |
| `cfg status -N` | `short` |
| `cfg commit` | `no`: the commit is made without a question, so the lines would come too late; look before with `cfg status -d short` or after with `cfg status -0` |

Files of `programs.cfg.diffIgnore` (lock files, secrets) never show lines.

## Commands

### `cfg status [paths...]`

What is changed and not committed. Before it, without paths: `↓ remote`, the commits the last sync or timer
fetched that are not applied here, and `↑ local`, the commits made here that the fetched branch does not
have, all of them. What is changed and not committed comes after them, in the same report. Reads only: no lock, no network, so remote is as fresh as the last fetch.

| Flag | |
|---|---|
| `-N` | a commit instead: `-0` is the last one, `-1` the one before it, as in `cfg rename`. Shows its lock changes and files, and nothing else: no remote, no uncommitted changes |
| `--branches NAMES`, `-b NAMES` | with `-N`: of these branches, without checking them out |
| `--hosts`, `--all`, `--diff` | see above |

```
cfg status                      # names of the changed files
cfg status -d short             # with lines, shortened
cfg status sys hm/niri.nix -d full
cfg status -a                   # every repository
cfg status -0                   # the last commit
cfg status -2 -b server -d full # two before the last of branch server, every line
```

### `cfg commit [message] [-p <paths...>]`

Syncs, commits, signs, pushes. No message: `HOST: Commit 2026-12-22 21:43:05 +03:00`; `rebuild`, `reconf` and
`update` commit what is changed the same way, as `HOST: Rebuild <date>`, `HOST: Reconf <date>`, `HOST: Update <date>`. Nothing changed: no commit, the push still runs.

| Flag | |
|---|---|
| `--paths ...`, `-p ...` | commit only these files, directories and masks: every word up to the next flag or the end. A name that starts with `-`: after `--` or as `./-name` |
| `--no-add`, `-n` | commit only what `git add` already staged. With `-p` it is a check: an error if something is staged outside the paths or not staged under them |
| `--single`, `-s` | only the selected repository, not `common` with it |
| `--all`, `-a` | `common` and every host's repository |
| `--hosts`, `--diff` | see above |

- The message is every word outside `-p`, joined with spaces (quotes are not needed); it is never read as a path. Paths go after
  `-p`. `-p` without a message: the automatic name.
- `cfg commit -p /etc/nixos/VICTUS` commits everything changed in that repository, when run inside it or with
  `--hosts VICTUS`; a path in a repository the command does not commit is an error. Every host: `--all`.
- Nothing to commit and the last commit has no known signature: cfg shows that commit and, in a terminal, asks
  whether to sign the history under it (an empty commit `HOST: accepted <hash>`). A signed last commit: nothing happens.

```
cfg commit "niri: blur"
cfg commit "niri: blur" -p hm/niri.nix
cfg commit "nix files" -p '*.nix' sys/
cfg commit -p sys/fonts.nix                  # HOST: Commit <date>
cfg commit "nix: gc" -h com -p sys/nix.nix   # from any directory
cfg commit -n "only what is staged"
cfg commit "fonts" -d short                  # with the lines of what was committed
```

### `cfg rename <message> [-N]`

Renames a commit and pushes. Asks before it does.

| Flag | |
|---|---|
| `-N` | which commit: none or `-0` is the last one, `-1` the one before it |
| `--single`, `-s` | only the selected repository |
| `--hosts` | see above |

```
cfg rename "niri: blur"
cfg rename "niri: blur" -1
```

### `cfg sync`

Fetch, rebase, push. The only command that may take a rewritten history or commits without a known signature
(after a question in a terminal; SSH with a terminal counts), and the only one that leaves a conflict in the files.

| Flag | |
|---|---|
| `--branches NAMES`, `-b NAMES` | these branches wherever they exist, without checking them out: `-b main server` |
| `--all`, `-a` | every local branch |
| `--quiet`, `-q` | what the timer runs: all branches, no questions |
| `--hosts` | see above |

```
cfg sync
cfg sync -h cur
cfg sync -b server
cfg sync --hosts com VICTUS --branches main server # only these repositories and branches
```

### `cfg hold [targets]`, `cfg unhold [targets]`, `cfg hold-list`

A held repository is neither fetched nor pushed; commits and renames still work and stay local.
The hold survives a reboot. Targets, one or several: nothing or `.` (the repository I am in), a path, a name, `cur`, `com`, `all`.

```
cfg hold
cfg hold all
cfg hold-list
cfg unhold com
```

### `cfg perms`

Repairs owners and modes of the config repositories; `--hosts`: only of those.

## Signatures

- A commit signed by a known host covers everything under it in its own branch, and only there.
- What arrives without a known signature is fetched and kept aside; `cfg sync` in a terminal shows it and asks.
- The name of the host shown in a report comes from the signature, never from the message.

## How a line is shown

- A changed line is coloured only where it differs from the line it replaced; a new or removed line, whole.
- Bright green and bright yellow: what is there now (added here, a side of a conflict). Red and the dark
  colours: what is gone. A marked piece has the colour of the line's sign or number column, never another.
- Spaces and tabs are shown only inside a difference, the same in every row. A tab is ` -> `, four columns.
  A space next to another space or a tab is `·`; a single space stays a space. Between changed characters
  they are gray without a background; at the edge of a difference, and at the end of a line that did not
  end with them before, they stand on the background of the change. Changed text is never gray, so a gray `·` or ` -> ` is not code.
  A wholly new or removed line keeps its spaces; its tabs are ` -> ` on the background.
- Control and invisible characters are printed as their code on magenta (`\x1b`, `\u{200b}`, `\u{2066}`) and do nothing to
  the terminal; a letter of another alphabet posing as Latin inside a Latin word gets the same background.
- The kernel console (`TERM=linux`): the same 16 colours, backgrounds from the 8 dark ones with black text,
  `v ^ x` instead of `↓ ↑ ✗`. `·` stays: it is in the console fonts and is not a full stop.
- A conflict has two columns of numbers: remote's (yellow) and the local one (green), `-` where that side has
  no such line; the space between the columns is never coloured. A number is that of the line in the side's
  own file. A line nobody touched: one uncoloured row with both numbers; a line between the conflicts that
  only one side changed (Git merged it) has that side's number alone. A line somebody touched: up to three rows, the old line first:
  - no number: the old line, gray. What was taken out of it is dark yellow (by remote), dark green (by
    local), red (by both); a line a side deleted is taken out whole;
  - remote's number: remote's line now. Uncoloured: remote left the old line as it was. Yellow where it
    differs from the old line. No row: remote deleted the line;
  - the local number: the same for local, in green.
  Blue in a side's row is what the other side put in as well: the longest run of characters that is in what
  both put into the line, wherever it stands there (three in a row at least; shorter only if it is all one
  side put in). The two rows are printed even when their text is the same.
  Added lines with no old line to stand under: whole in the side's colour, before the old line they were put
  in front of; blue only if the other side added the same line at the same place and in the same order.
  A side that put another number of lines in place of some: a new line stands under the old one it is
  similar to (half of it the same at the start and end), the rest are added lines.
- A changed line of a diff shows only what differs when it stands in place of an old one: one for one when
  as many lines were added as removed, else by the same similarity.
- A conflict left by `git merge` and one left by a rebase of `cfg sync` are shown with the same sides.
  After `git cherry-pick` local is what is here; after `git stash pop` remote is the last commit.
  `cfg commit` refuses a file with a conflict in it.
  Bytes that are not UTF-8 are printed by their code, `\xe9`; a carriage return is `\CR`. A tab or a line break in a file name: `\t`, `\n`.
- The kernel console has no bright backgrounds, and its dark yellow is brown by default: remote's marked
  spaces look orange there until the console palette is changed (`console.colors`).
- More than 8 lines of one kind in a row: the first 4, `...`, the last 4. `...` stands outside the columns.
