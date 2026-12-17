# TODO

One list for everything that is not done: tasks, reminders, postponed ideas, rejected ideas and the reasons
behind decisions already taken. Small TODOs tied to one line stay next to that line (`grep -rn TODO`); their
summary is in "In the code" below. Host-only items stay in this file too until hosts get their own lists.

Marks: `[ ]` to do, `[?]` needs a decision or a measurement first, `[~]` postponed on purpose, `[x]` rejected (kept so it is not proposed again).

## Now: before the laptop test

- [ ] Replace the host key with ECDSA P-384: `ssh-keygen -t ecdsa -b 384 -f /root/.ssh/nixos-config -N "" -C nixos-config@VICTUS`, then replace the deploy key of both repositories on GitHub (see Store integrity: SSH key algorithm). cfg itself does not care about the key type and gives no advice.
- [ ] Laptop test of cfg (sudo, real rebuild, notifications, journal). The list of commands is in the plan PDF.
- [ ] After the rebuild: `sudo amd-s2idle test --force` and `cat /sys/module/pcie_aspm/parameters/policy`; closes the ASPM and `cpuid` TODOs in `sys/hardware`.
- [ ] Merge order: common, then the common input in the VICTUS lock, then VICTUS. Merge commits, no squash: the lock points at a common commit that must stay in main.
- [ ] Buy a FIDO2 key. The whole login/session block waits for it.

## cfg

- [x] A `git` wrapper that waits for cfg. Rejected. Git by hand is not serialized with cfg: a fetch never blocks it (fetch takes no `index.lock`), and the timer takes no lock at all when there is nothing to do. Only while cfg rewrites the worktree (rebase) plain git may answer "index.lock exists" and stop at once. The other way round cfg waits for git's `index.lock` 5 times 3 s and names the process.
- [ ] `update` updates every input (`nix flake update`). Wanted: only the chosen ones (`nix flake update nixpkgs home-manager ...`), listed in an option next to `programs.cfg.update.enable` (`programs.cfg.update.inputs`), so that inputs pinned on purpose (kernel, drivers) move only by hand.
- [ ] Known hosts for signatures: when the config is encrypted (sops-nix/agenix), list the other hosts' public keys declaratively in `/root/.ssh/nixos-config-signers`, one `NAME ecdsa-sha2-nistp384 AAAA...` per line (example: `docs/nixos-config-signers.example`). Until then only this host is known, and what another machine pushed is fetched but not taken until `cfg sync` in a terminal accepts it.
- [ ] Commits without a known signature (GitHub web, a phone). Now: fetched and kept, shown with their lines, not taken; the service says so once; `cfg sync` in a terminal shows them and takes them after the user's password; a later commit of a known host on top takes them without a question. Open: an approval that does not need a terminal on every machine (for the server: approve once on the laptop with a signed empty commit, `cfg approve`), and a notice on the laptop that names the commit.
- [ ] Upload each host's public signing key to GitHub as a *signing key* (Settings, SSH and GPG keys). Gives the green "Verified" mark there and nothing else; cfg does not use it. The private key never leaves `/root/.ssh`.
- [ ] The `HOST: ` prefix of commit messages. cfg shows the host by signature and hides the equal prefix. The prefix stays for GitHub and IDEs, which show "Verified" only for keys uploaded to the account as signing keys and never show a name of ours. Drop it once that stops mattering.
- [x] `nix-verify --sigs-needed 1` and the local signing key. Removed: see Store integrity.
- [~] Fetch before taking the lock. Done so far: the timer asks origin with `ls-remote` without a lock and locks only the repositories that have something to do. The fetch itself still runs under the lock, because it writes into the repository.
- [ ] Manual `cfg sync` still walks the repositories one after another (it may print conflicts and must stay readable). The timer sync already does common first, then the rest at once.
- [ ] iets issue: pure evaluation refuses a local input outside the flake (`git+file:` locked by rev included), so every `nh os/home` call passes `--impure`. Draft: `docs/iets-issue.md`. Goal: drop `--impure`.
- [ ] Notifications were tested only against a fake `notify-send`; check on the laptop that they reach the notification center, and what happens with no graphical session.
- [~] `cfg commit`/`rename` on a held repository asking "press Enter to keep holding". Not done on purpose: a stray key press would lift the hold, and the hold reminder (once, after an hour of hold with no file changed for an hour) already covers a forgotten hold.
- [x] `cfg hold list`, `cfg hold --host list`. Replaced by the separate command `cfg hold-list`; the rule for every such clash: a listing gets its own hyphenated command, the words after a command stay free for names.
- [x] `cfg sync-off` / `sync-on`. Rejected: `systemctl stop cfg-sync.timer` / `systemctl start cfg-sync.timer` by hand. To stop one repository there is `cfg hold`.
- [x] Repository names for cfg in `vars`. Rejected: whatever is cloned under the config path is synchronized, access is decided by which repositories get the host's deploy key.
- [x] Rewriting cfg in Rust. Measured: about 14 ms and 30 MB per run (10% of a sync) for 2-3 times the code. Stays Nushell.
- [x] Protected branches on GitHub. Rejected: they break `cfg rename` (an intended history rewrite).

## Store integrity

Done: `nix-verify` (weekly by default; daily on a server, see Server) re-reads every path and compares it with the hash in nix's database, lists files nix does not know; it shares a lock with `nh-clean`. It asks for no signatures.

- [ ] Signing builds, for the home build server. Plan: packages are built on a server at home and the finished paths are copied to the other machines (`nix copy`, or the server as a substituter). How nix tells the paths apart: a path built here is marked `ultimate` in the database and needs no signature; a path from a cache is taken only with a signature of a key in `trusted-public-keys`; a path copied by a trusted user or root is taken without any.
    - Without signatures: the laptop must take the server's paths on trust (`--no-check-sigs`, or the server's user in `trusted-users`). Whoever sits between the two machines, owns the server's account on the laptop or the server itself can hand over any binary under any package name, and it runs as root after the next rebuild.
    - With a server key (`nix.settings.secret-key-files` on the server, its public half in `trusted-public-keys` of the others): a path changed on the way or pushed by anyone without the key is refused. The laptop needs no trusted user for it.
    - What a signature does not cover: a server that is itself broken into signs whatever it is told to (keep the key off the build users, root only; rotate by key name `home-1`, `home-2`); a bad source built honestly; root on the receiving machine, who can add the path around every check.
    - A key on every machine for its own builds (tried, removed): proves nothing about them, since root reads the key and anything built through the daemon is signed with it. Worth it only on the machine others download from.
    - `nix store verify --sigs-needed 1` becomes useful again then: it lists paths that came from neither a trusted cache nor the home server.

- [?] A root-level intruder can read the signing key and rewrite nix's database, so nothing checked on the machine itself proves anything against root. What can: Secure Boot with own keys (lanzaboote) plus a TPM that releases the disk key only for the measured boot chain (protects the powered-off machine); a list of store hashes kept off the machine and compared from a live USB; remote attestation (TPM quote checked by another machine). IMA/fs-verity for `/nix/store`: no ready NixOS module is known, needs research. Decide how far to go after FIDO2.
- [ ] vulnix: periodic scan of the current system for known CVEs. It does not detect tampering; that is nix-verify.
- [~] Off-host backup of the config repositories that this host cannot rewrite. Agreed: the backup side pulls (never is pushed to) with a read-only deploy key and keeps one copy per night for the last month, so a history rewrite here (sometimes wanted: a secret pushed by mistake) never destroys older copies there. Where: Codeberg, GitHub (Actions on a schedule in a separate repository) or a friend's server. Later: store the copies without repeating the common parts (one bare repository with dated refs deduplicates by itself; `git bundle` files do not).
- [?] "A human is at the keyboard" proof for commits: a FIDO2-backed SSH key (`ed25519-sk`) needs a touch per signature. Fits manual commits, not the timer. After FIDO2.
- [ ] SSH key algorithm. News of 2026-12-06 (opennet 66841): Anthropic and OpenAI reported weaknesses in classical algorithms; by unconfirmed accounts 256-bit curves (P-256, Curve25519) drop from 128 to about 85 bits. OpenSSH's source now makes `ssh-keygen` default to ECDSA P-384 and adds hybrid ML-DSA signatures. Now: host keys as `ecdsa -b 384` (see Now). When nixpkgs ships an OpenSSH with `ssh-mldsa87-p384` and GitHub accepts it: move to that. Nix's own signatures (cache.nixos.org, the local store key) are Ed25519 with no alternative yet: watch upstream. A separate topic is the passphrase on the private key file: the host key has none because the timer must use it unattended.

## System

- [ ] DNS: several independent sources. Today unbound forwards to Cloudflare, Quad9 and Control D and already moves to another one on a timeout or an error; but "no such name" from one of them is final, and with all three unreachable nothing resolves. Decided: never fall back to unencrypted queries (no `forward-first`). Options left: a second forwarder set by another transport (DoH through dnscrypt-proxy); an issue/PR to unbound for retrying a negative answer elsewhere. Do not leave as is.
- [ ] Offline DNS table for when every encrypted resolver is blocked: a weekly job resolves, first of all, the sites I use myself (taken from unbound's own query statistics, plus a hand-written list), and then a world top list, and stores name -> addresses locally; switching to the table must need no rebuild, ideally happen by itself (unbound `local-data` loaded through `unbound-control`, or a small daemon unbound forwards to). Nothing ready is known: a daemon and a package of its own. Limits to keep in mind: CDN addresses change within hours and depend on location.
- [ ] Compiler cache. `programs.ccache.packageNames` rebuilds only the listed nixpkgs packages with ccache; there is no switch for "everything": a wrapped compiler changes every derivation, so nothing would come from the binary cache. Nix caches whole builds only: a kernel with one option changed is another derivation and compiles from zero (seen: two kernels, half an hour each). For the kernel and other packages built locally anyway, list them in `packageNames`. sccache inside nix builds, for every package built locally and not a chosen few: no NixOS module exists, people do it by hand: a cache directory let into the sandbox (`nix.settings.extra-sandbox-paths`) and the compiler wrapped through an overlay on stdenv / `RUSTC_WRAPPER`. To solve: wrapping stdenv changes every derivation hash, so nothing comes from cache.nixos.org any more; find a way to wrap only what is built here anyway. Must be done. For work outside nix builds (cargo, cmake in a dev shell): sccache (Rust, C/C++, CUDA; the name remembered as "kcache" was not found) through `RUSTC_WRAPPER` and `CMAKE_<LANG>_COMPILER_LAUNCHER`. It evicts by size, not by age: add a tmpfiles rule removing entries unused for 30 days, like the trash.
- [~] journald, important, later: 256M per service. 1G in total is set; journald has no size limit per service. Ways: `LogNamespace=` with its own `SystemMaxUse=256M` (a separate journald instance per namespace, read with `journalctl --namespace`), given by a module to every unit of ours and to the known flooders; or a timer that finds the units above 256M and reports them. Find out whether a default namespace for all units is workable. 4G on the server host.
- [ ] Mounting any filesystem: ZFS, NTFS, exFAT, btrfs, XFS, F2FS, APFS/HFS+ and other rare ones (`boot.supportedFilesystems` plus user-space tools).
- [~] bcachefs tmpdir: waits for upstream bcachefs (expected January); bcachefs is installed as DKMS now. Idea: big builds and archives use a disk `TMPDIR` on a subvolume outside snapshots instead of the tmpfs `/tmp` (20% of RAM).
- [~] GUI archiver (File Roller, Engrampa, Ark): much later.
- [~] GCC vs Clang as the default toolchain, free-threaded Python in a dev shell: later.
- [ ] systemd units of user-level daemons take their package from the pinned package revision; drivers and other low-level parts follow the system nixpkgs.
- [~] Server host (no repository yet; move this to its own list then): `storeVerify.calendar = "daily"`; journal 4G; `restartIfChanged = false` for stateful services, bcachefs subvolumes, hosts entries for the local network without the Internet.
- [ ] Hashed password file for the user (with secrets, see Sessions).

## Sessions and login (frozen until common and VICTUS are merged, and FIDO2 is bought)

- [~] Wayland manager per user in `vars`: together with this block.
- [~] greetd as the frame, niri as the main session, Cage + WezTerm as the rescue graphical session.
- [~] Do not reopen `NOPASSWD: ALL` before FIDO2.
- [?] Secrets: sops-nix or agenix; no decision yet (see History).

## Installer (separate repository `nixos-installer`, later)

- [~] One USB stick for everything, replacing SystemRescue and Kali.
- [~] Wayland only, light and usable with a mouse by anyone: compare LXQt (Wayland session) with Xfce; not KDE, not niri.
- [~] GParted, every filesystem (see System), tools to repair NixOS and the machine, the Kali tool set.
- [~] Boot other ISOs from it (Ventoy-like) and be able to change the files of its own system: needs a design (a writable partition next to the image, or the stick installed as a normal NixOS instead of an ISO).
- Build: `nix build --impure .#nixosConfigurations.installer.config.system.build.isoImage`.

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

## In the code

`grep -rn TODO` in common: coolercontrol to system packages (`hm/packages+fonts.nix`), `zstd_workers` (`sys/bootloader.nix`), `cpuid` and ASPM after the amd-s2idle test (`sys/hardware`), MangoHud, measuring Control D (`sys/network.nix`), nbfc profiles (`sys/options/services/nbfc-linux.nix`), power key to the niri config (`sys/hibernation.nix`). In VICTUS: hashed password, bcachefs subvolumes for the server, smartmontools.
