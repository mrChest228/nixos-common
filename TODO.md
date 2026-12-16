# TODO

One list for everything that is not done: tasks, reminders, postponed ideas, rejected ideas and the reasons
behind decisions already taken. Small TODOs tied to one line stay next to that line (`grep -rn TODO`); their
summary is in "In the code" below. Host-only items stay in this file too until hosts get their own lists.

Marks: `[ ]` to do, `[?]` needs a decision or a measurement first, `[~]` postponed on purpose, `[x]` rejected (kept so it is not proposed again).

## Now: before the laptop test

- [ ] New host key: `ssh-keygen -t ecdsa -b 384 -f /root/.ssh/nixos-config -N "" -C nixos-config@VICTUS`, then replace the deploy key of both repositories on GitHub (see Store integrity: SSH key algorithm).
- [ ] Laptop test of cfg (sudo, real rebuild, notifications, journal). The list of commands is in the plan PDF.
- [ ] After the rebuild: `sudo amd-s2idle test --force` and `cat /sys/module/pcie_aspm/parameters/policy`; closes the ASPM and `cpuid` TODOs in `sys/hardware`.
- [ ] Merge order: common, then the common input in the VICTUS lock, then VICTUS. Merge commits, no squash: the lock points at a common commit that must stay in main.
- [ ] Buy a FIDO2 key. The whole login/session block waits for it.

## cfg

- [?] `git` run by hand while a cfg command works on the repository. Git knows nothing of `cfg.lock`; cfg cannot keep git's `index.lock` for itself, its own git calls would be refused too. Proposal: a `git` wrapper for the interactive shell that, inside a config repository, looks up the holder of `cfg.lock` in `/proc/locks` (readable by everyone, has the PID), waits 5 times 3 s naming it and then refuses. The other way round is done: cfg waits for git's `index.lock` 5 times 3 s and names the process.
- [?] Commits made with plain git are unsigned, so every other host refuses them as a catastrophe until a person confirms. Option: `cfg sync` re-creates local unsigned commits with the host signature before pushing.
- [ ] Other hosts' public keys go to `/root/.ssh/nixos-config-signers` by hand (`NAME ecdsa-sha2-nistp384 AAAA...`), never to a repository: both repositories are public. Make it declarative once secrets (sops-nix/agenix) exist.
- [~] Fetch before taking the lock. Done so far: the timer asks origin with `ls-remote` without a lock and locks only the repositories that have something to do. The fetch itself still runs under the lock, because it writes into the repository.
- [ ] Manual `cfg sync` still walks the repositories one after another (it may print conflicts and must stay readable). The timer sync already does common first, then the rest at once.
- [ ] iets issue: pure evaluation refuses a local input outside the flake (`git+file:` locked by rev included), so every `nh os/home` call passes `--impure`. Draft: `docs/iets-issue.md`. Goal: drop `--impure`.
- [ ] Notifications were tested only against a fake `notify-send`; check on the laptop that they reach the notification center, and what happens with no graphical session.
- [~] `cfg commit`/`rename` on a held repository asking "press Enter to keep holding". Not done on purpose: a stray key press would lift the hold, and the hold reminders (after 1 h, then every 30 min) already cover a forgotten hold.
- [x] `cfg hold list`, `cfg hold --host list`. Replaced by the separate command `cfg hold-list`; the rule for every such clash: a listing gets its own hyphenated command, the words after a command stay free for names.
- [x] `cfg sync-off` / `sync-on`. Rejected: `systemctl stop cfg-sync.timer` / `systemctl start cfg-sync.timer` by hand. To stop one repository there is `cfg hold`.
- [x] Repository names for cfg in `vars`. Rejected: whatever is cloned under the config path is synchronized, access is decided by which repositories get the host's deploy key.
- [x] Rewriting cfg in Rust. Measured: about 14 ms and 30 MB per run (10% of a sync) for 2-3 times the code. Stays Nushell.
- [x] Protected branches on GitHub. Rejected: they break `cfg rename` (an intended history rewrite).

## Store integrity

Done: `nix-verify` (weekly by default; daily on a server, see Server) re-reads every path, wants a signature on each, lists files nix does not know; local builds are signed by the host key in `/var/lib/nix-signing`; it shares a lock with `nh-clean`.

- [?] A root-level intruder can read the signing key and rewrite nix's database, so nothing checked on the machine itself proves anything against root. What can: Secure Boot with own keys (lanzaboote) plus a TPM that releases the disk key only for the measured boot chain (protects the powered-off machine); a list of store hashes kept off the machine and compared from a live USB; remote attestation (TPM quote checked by another machine). IMA/fs-verity for `/nix/store`: no ready NixOS module is known, needs research. Decide how far to go after FIDO2.
- [ ] vulnix: periodic scan of the current system for known CVEs. It does not detect tampering; that is nix-verify.
- [~] Off-host backup of the config repositories that this host cannot rewrite. Agreed: the backup side pulls (never is pushed to) with a read-only deploy key and keeps one copy per night for the last month, so a history rewrite here (sometimes wanted: a secret pushed by mistake) never destroys older copies there. Where: Codeberg, GitHub (Actions on a schedule in a separate repository) or a friend's server. Later: store the copies without repeating the common parts (one bare repository with dated refs deduplicates by itself; `git bundle` files do not).
- [?] "A human is at the keyboard" proof for commits: a FIDO2-backed SSH key (`ed25519-sk`) needs a touch per signature. Fits manual commits, not the timer. After FIDO2.
- [ ] SSH key algorithm. News of 2026-12-06 (opennet 66841): Anthropic and OpenAI reported weaknesses in classical algorithms; by unconfirmed accounts 256-bit curves (P-256, Curve25519) drop from 128 to about 85 bits. OpenSSH's source now makes `ssh-keygen` default to ECDSA P-384 and adds hybrid ML-DSA signatures. Now: host keys as `ecdsa -b 384` (cfg does not care about the type). When nixpkgs ships an OpenSSH with `ssh-mldsa87-p384` and GitHub accepts it: move to that. Nix's own signatures (cache.nixos.org, the local store key) are Ed25519 with no alternative yet: watch upstream. A separate topic is the passphrase on the private key file: the host key has none because the timer must use it unattended.

## System

- [ ] DNS: several independent sources. Today unbound forwards to Cloudflare, Quad9 and Control D and already moves to another one on a timeout or an error; but "no such name" from one of them is final, and with all three unreachable nothing resolves. Decided: never fall back to unencrypted queries (no `forward-first`). Options left: a second forwarder set by another transport (DoH through dnscrypt-proxy); an issue/PR to unbound for retrying a negative answer elsewhere. Do not leave as is.
- [ ] Offline DNS table for when every encrypted resolver is blocked: a weekly job resolves the sites I use most (from unbound's own statistics) plus a world top list and stores name -> addresses locally; switching to the table must need no rebuild, ideally happen by itself (unbound `local-data` loaded through `unbound-control`, or a small daemon unbound forwards to). Nothing ready is known: a daemon and a package of its own. Limits to keep in mind: CDN addresses change within hours and depend on location.
- [ ] Compiler cache. `programs.ccache.packageNames` rebuilds only the listed nixpkgs packages with ccache; there is no switch for "everything": a wrapped compiler changes every derivation, so nothing would come from the binary cache. Nix caches whole builds only: a kernel with one option changed is another derivation and compiles from zero (seen: two kernels, half an hour each). For the kernel and other packages built locally anyway, list them in `packageNames`. sccache inside nix builds: no NixOS module exists; needs a wrapper like ccacheWrapper plus a cache directory let into the sandbox; try it for Rust packages. For work outside nix builds (cargo, cmake in a dev shell): sccache (Rust, C/C++, CUDA; the name remembered as "kcache" was not found) through `RUSTC_WRAPPER` and `CMAKE_<LANG>_COMPILER_LAUNCHER`. It evicts by size, not by age: add a tmpfiles rule removing entries unused for 30 days, like the trash.
- [ ] journald, important: 256M per service. 1G in total is set; journald has no size limit per service. Ways: `LogNamespace=` with its own `SystemMaxUse=256M` (a separate journald instance per namespace, read with `journalctl --namespace`), given by a module to every unit of ours and to the known flooders; or a timer that finds the units above 256M and reports them. Find out whether a default namespace for all units is workable. 4G on the server host.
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
- **Host key `/root/.ssh/nixos-config`.** One key per host: it reaches the remotes (added as a deploy key only to the repositories this host may touch) and signs the commits cfg makes. A commit arriving from origin unsigned or signed by an unlisted key is a catastrophe: nothing is taken until a person confirms. The public halves are not published either (decision: give nobody material for "this key proves it was me" tricks): each host knows its own key, the others' are listed in `/root/.ssh/nixos-config-signers`. A signature proves the host, not the person.
- **Hold vs lock.** Hold is a decision of the user ("do not sync this repository"), survives reboots, is skipped silently by the timer. The lock (`.git/cfg.lock`, not git's `index.lock`) only means "another cfg command is working here right now"; a command run by hand waits 5 times 3 s, the timer does not wait. `--no-lock` skips the lock, never the hold.
- **Dirty repository.** The timer leaves it alone while files change, and 10 minutes after the last change syncs with `rebase --autostash` (the index is kept). A manual `cfg sync` does not wait.

## In the code

`grep -rn TODO` in common: coolercontrol to system packages (`hm/packages+fonts.nix`), `zstd_workers` (`sys/bootloader.nix`), `cpuid` and ASPM after the amd-s2idle test (`sys/hardware`), MangoHud, measuring Control D (`sys/network.nix`), nbfc profiles (`sys/options/services/nbfc-linux.nix`), power key to the niri config (`sys/hibernation.nix`). In VICTUS: hashed password, bcachefs subvolumes for the server, smartmontools.
