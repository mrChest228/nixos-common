# NOTES

Working notes: research and closed decisions behind `TODO.md`. Nothing here is a task.

## cfg: decided and closed

- A `git` wrapper that waits for cfg. Rejected. Git by hand is not serialized with cfg: a fetch never blocks it (fetch takes no `index.lock`), and the timer takes no lock at all when there is nothing to do. Only while cfg rewrites the worktree (rebase) plain git may answer "index.lock exists" and stop at once. The other way round cfg waits for git's `index.lock` 5 times 3 s and names the process.
- `nix-verify --sigs-needed 1` and the local signing key. Removed: see Store integrity.
- `cfg hold list`, `cfg hold --host list`. Replaced by the separate command `cfg hold-list`; the rule for every such clash: a listing gets its own hyphenated command, the words after a command stay free for names.
- `cfg sync-off` / `sync-on`. Rejected: `systemctl stop cfg-sync.timer` / `systemctl start cfg-sync.timer` by hand. To stop one repository there is `cfg hold`.
- Repository names for cfg in `vars`. Rejected: whatever is cloned under the config path is synchronized, access is decided by which repositories get the host's deploy key.
- Rewriting cfg in Rust. Measured: about 14 ms and 30 MB per run (10% of a sync) for 2-3 times the code. Stays Nushell.
- Protected branches on GitHub. Rejected: they break `cfg rename` (an intended history rewrite).

## Conflict view, colours, palette

- Conflict view, what others do (looked at 2026-12): git prints the three versions whole (`zdiff3`); delta 0.23 turns them into two diffs, "ancestor -> HEAD" and "ancestor -> remote", one under the other; jj 0.48 shows one side whole and the other as a diff from the base; mergiraf 0.20 merges by syntax (knows Nix) but left "remote 1-8, local 5-12" one whole conflict, as git does; `gh` has no conflict view. Nobody interleaves line by line with a number column per side, so cfg keeps its own. To try on the laptop: mergiraf as the merge driver for `*.nix` (fewer conflicts to show at all); `jj`-like "one side + diff of the other" for blocks longer than a screen. lazygit, opencode: not looked at.
- WezTerm "New Year pastel" palette: proposed in chat, not in the config. The four backgrounds cfg takes from the 256 colours (22, 58, 52, 18, 53) are redefined there; re-pick when the palette is final.

## Secrets (deferred)

- Deferred, not now: secrets, compared by post-quantum encryption (no encryption without it); nothing is enabled yet. All three encrypt with age, whose post-quantum recipient is `age1pq1...` (hybrid ML-KEM-768 + X25519, `age-keygen -pq`, age 1.3; nixpkgs has 1.3.2). An SSH host key as recipient is never post-quantum, so each needs its own age key file on the host.
    - sops-nix: sops takes `age1pq1` since 3.12 (nixpkgs: 3.13.3, sops-nix is built with the same). Tried here: encrypts and decrypts. Trap: sops accepts a classical recipient next to a post-quantum one, each gets its own copy of the data key, and the file is then as weak as the classical one; age itself refuses such a mix. Several values per file, templates, the oldest and most used.
    - [nix-secrets](https://github.com/unnamed-systems/nix-secrets) (the "nix-secret" I remembered): Rust, age crate 0.13 with `age::pq`, `nix-secrets keygen --pq`; refuses the mix like age. NixOS, Home Manager, nix-darwin, Hjem; templates and generators. Young (since 2026-07, about 200 stars): read the code before trusting it. Not tried.
    - agenix: calls the `age` program, so it depends on which one: age 1.3.2 can, rage in nixpkgs (0.12.1) cannot. One file per secret. Which program its module calls by default: to check.
    - To decide: sops-nix (mature, but the mix must be forbidden by review of `.sops.yaml`) or nix-secrets (strict, young). In both, what is decrypted lands in `/run` at activation and never in the store.

## History: why it is the way it is

- **One repository per host, common exports only `path`.** A single flake would pile up inputs with a different name for every host. Separate repositories give each host its own lock, history, rollback and failure boundary.
- **Power key in niri, not logind.** While a session runs the compositor owns the key (`XF86PowerOff` -> hibernate in the niri config); logind's `HandlePowerKey` stays only for the ttys, where no compositor runs. Two handlers for one key must not both fire.
- **Cage + WezTerm vs kmscon.** Not alternatives. kmscon replaces the kernel text console (a getty with fonts and scrollback); Cage is a one-window Wayland compositor, used for a rescue graphical session with a real terminal emulator.
- **sops-nix vs agenix.** Both decrypt at activation with the host's SSH key. agenix: one file per secret, age only, simpler. sops-nix: several values per file, key groups, templates, more moving parts. Undecided; goes with the hashed password and FIDO2.
- **iets classic, no Determinate.** Evaluation by iets, builds by the usual nix-daemon. Its pure mode is the reason for `--impure` (see cfg).
- **Local common.** The host's `common` input is the sibling directory, never `github:`: rebuilds and updates must work offline.
- **Host key `/root/.ssh/nixos-config`.** One key per host: it reaches the remotes (added as a deploy key only to the repositories this host may touch) and signs the commits cfg makes. cfg also sets the repository's own git config so that git run by hand signs with the same key. A commit is expected to be signed by the host its message starts with (`VICTUS: ...`). Arriving from origin unsigned or signed by an unlisted key (an edit on GitHub, a phone), or signed by a known host under another name, it is taken and flagged with red `!!!` and its lines. Only a commit that carries a known host's name without a known host's signature is a catastrophe: nothing is taken until a person confirms. The public halves are not published either (decision: give nobody material for "this key proves it was me" tricks): each host knows its own key, the others' are listed in `/root/.ssh/nixos-config-signers`. A signature proves the host, not the person.
- **Hold vs lock.** Hold is a decision of the user ("do not sync this repository"), survives reboots, is skipped silently by the timer. The lock (`.git/cfg.lock`, not git's `index.lock`) only means "another cfg command is working here right now"; a command run by hand waits 5 times 3 s, the timer does not wait. `--no-lock` skips the lock, never the hold.
- **Dirty repository.** The timer leaves it alone while files change, and 10 minutes after the last change syncs with `rebase --autostash` (the index is kept). A manual `cfg sync` does not wait.
