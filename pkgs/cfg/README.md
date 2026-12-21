# cfg

Commits, syncs and inspects the config repositories: `common` and one per host, all under `/etc/nixos`.
Every commit is signed with the host key and pushed, unless the repository is on hold.

## Which repository

| Written | Means |
|---|---|
| nothing | the repository the current directory is in; outside of any: this host's. `cfg sync`: every repository; `cfg commit`: `common` goes with it unless `-s` |
| `--host NAME`, `-h NAME` | the repository of that name |
| `-h cur`, `-h com` | this host's, `common` |
| `-h PATH` | the repository that path is in (`.`, `~/work/nixos-common/sys`) |
| `--all`, `-a` | every repository |

## Paths

A relative path starts in the current directory, or in the repository of `--host` when it is given.

| Written | Means |
|---|---|
| `sys/nix.nix` | that file |
| `config`, `config/`, `config/*` | the directory with everything in it, all three the same |
| `'*.nix'`, `'sys/*.nix'` | the files of that directory by mask; `*` does not go into directories, `**` does |

## Changed lines: `--diff`, `-d`

The same flag in every command; only what is taken without it differs.

| Value | Prints |
|---|---|
| `no` | the names of the files |
| `short` | at most 5 places per file; more than 8 removed or added lines in a row (a new or deleted file too): the first 4, `...`, the last 4 |
| `full` | every changed line |

| Command | Without the flag |
|---|---|
| `cfg status` | `no` |
| `cfg status -N` | `short` |
| `cfg commit` | `no`: the commit is made without a question, so the lines would come too late; look before with `cfg status -d short` or after with `cfg status -0` |

Files of `programs.cfg.diffIgnore` (lock files, secrets) never show lines.

## Commands

### `cfg status [paths...]`

What is changed and not committed. Reads only: no lock, no network.

| Flag | |
|---|---|
| `-N` | a commit instead: `-0` is the last one, `-1` the one before it, as in `cfg rename`. Shows its lock changes and files |
| `--branch X`, `-b X` | with `-N`: of branch X, without checking it out |
| `--host`, `--all`, `--diff` | see above |

```
cfg status                      # names of the changed files
cfg status -d short             # with lines, shortened
cfg status sys hm/niri.nix -d full
cfg status -a                   # every repository
cfg status -0                   # the last commit
cfg status -2 -b server -d full # two before the last of branch server, every line
```

### `cfg commit [message]`, `cfg commit -m <message> <paths...>`

Syncs, commits, signs, pushes. No message: `HOST: Commit <date>`. Nothing changed: no commit, the push still runs.

| Flag | |
|---|---|
| `--message X`, `-m X` | the message; needed whenever paths follow |
| `--no-add`, `-n` | commit only what `git add` already staged |
| `--single`, `-s` | only the selected repository, not `common` with it |
| `--all`, `-a` | `common` and every host's repository |
| `--host`, `--diff` | see above |

- One word without `-m` is the message. If that word is a file, a directory or a mask here, cfg stops and asks for `-m`:
  `cfg commit sys` would otherwise commit everything under the name "sys".
- Nothing to commit and the last commit has no known signature: cfg shows that commit and, in a terminal, asks
  whether to sign the history under it (an empty commit `HOST: accepted <hash>`). A signed last commit: nothing happens.

```
cfg commit "niri: blur"
cfg commit -m "niri: blur" hm/niri.nix
cfg commit -m "nix files" '*.nix' sys/
cfg commit -h com -m "nix: gc" sys/nix.nix   # from any directory
cfg commit -n "only what is staged"
cfg commit "fonts" -d short                  # with the lines of what was committed
```

### `cfg rename <message> [-N]`

Renames a commit and pushes. Asks before it does.

| Flag | |
|---|---|
| `-N` | which commit: none or `-0` is the last one, `-1` the one before it |
| `--single`, `-s` | only the selected repository |
| `--host` | see above |

```
cfg rename "niri: blur"
cfg rename "niri: blur" -1
```

### `cfg sync`

Fetch, rebase, push. The only command that may take a rewritten history or commits without a known signature
(after a question in a terminal; SSH with a terminal counts), and the only one that leaves a conflict in the files.

| Flag | |
|---|---|
| `--branch X`, `-b X` | that branch wherever it exists, without checking it out |
| `--all`, `-a` | every local branch |
| `--quiet`, `-q` | what the timer runs: all branches, no questions |
| `--host` | see above |

```
cfg sync
cfg sync -h cur
cfg sync -b server
```

### `cfg hold [target]`, `cfg unhold [target]`, `cfg hold-list`

A held repository is neither fetched nor pushed; commits and renames still work and stay local.
The hold survives a reboot. Target: nothing or `.` (the repository I am in), a path, a name, `cur`, `com`, `all`.

```
cfg hold
cfg hold all
cfg hold-list
cfg unhold com
```

### `cfg perms`

Repairs owners and modes of the config repositories.

## Signatures

- A commit signed by a known host covers everything under it in its own branch, and only there.
- What arrives without a known signature is fetched and kept aside; `cfg sync` in a terminal shows it and asks.
- The name of the host shown in a report comes from the signature, never from the message.

## How a line is shown

- A changed line is coloured only where it differs from the line it replaced; a new or removed line, whole.
- Inside such a difference a space is a gray `·`, never in the colour of a side; a tab is a gray ` -> `, four columns, on the colour of the change.
- Spaces and tabs at the end of a changed line: `·` and ` -> ` on red.
- Control and invisible characters are printed as their code on magenta (`\x1b`, `\u{200b}`) and do nothing to
  the terminal; a letter of another alphabet posing as Latin inside a Latin word gets the same background.
- A conflict has two columns of numbers: remote's (yellow) and the local one (green), `-` where that side has
  no such line; the space between the columns is never coloured. A block is shown old line by old line:
  - nobody touched it: once, with both numbers;
  - one side touched it: the old line with the other side's number, then the new line of the side that did;
  - both touched it: the old line with `-` in both columns, then remote's line, then the local one;
  - in the old line, what remote took out is yellow, what local took out is green, what both did is red;
  - a deleted line is the old line alone, whole in the colour of the side that deleted it.
- More than 8 lines of one kind in a row: the first 4, `...`, the last 4. `...` stands outside the columns.
