# TODO

One list for everything that is not done: tasks, reminders, postponed ideas, rejected ideas and the reasons
behind decisions already taken. Small TODOs tied to one line stay next to that line (`grep -rn TODO`); their
summary is in "In the code" below. Host-only items stay in this file too until hosts get their own lists.

Marks: `[ ]` to do, `[?]` needs a decision or a measurement first, `[~]` postponed on purpose, `[x]` rejected (kept so it is not proposed again).

## Now: before the laptop test

- [ ] Add each host's public key to `allowed_signers` (`VICTUS ssh-ed25519 AAAA...`, the content of `/root/.ssh/nixos-config.pub`). Until the file has a key, reports do not say who signed a commit.
- [ ] Laptop test of cfg (sudo, real rebuild, notifications, journal). The list of commands is in the plan PDF.
- [ ] After the rebuild: `sudo amd-s2idle test --force` and `cat /sys/module/pcie_aspm/parameters/policy`; closes the ASPM and `cpuid` TODOs in `sys/hardware`.
- [ ] Merge order: common, then the common input in the VICTUS lock, then VICTUS. Merge commits, no squash: the lock points at a common commit that must stay in main.
- [ ] Buy a FIDO2 key. The whole login/session block waits for it.

## cfg

- [ ] Manual `cfg sync` still walks the repositories one after another (it may print conflicts and must stay readable). The timer sync already does common first, then the rest at once.
- [ ] iets issue: pure evaluation refuses a local input outside the flake (`git+file:` locked by rev included), so every `nh os/home` call passes `--impure`. Draft: plan folder, `iets-issue.md`. Goal: drop `--impure`.
- [ ] Notifications were tested only against a fake `notify-send`; check on the laptop that they reach the notification center, and what happens with no graphical session.
- [~] `cfg commit`/`rename` on a held repository asking "press Enter to keep holding". Not done on purpose: a stray key press would lift the hold, and the hold reminders (after 1 h, then every 30 min) already cover a forgotten hold.
- [x] `cfg sync-off` / `sync-on`. Rejected: `systemctl stop cfg-sync.timer` / `systemctl start cfg-sync.timer` by hand. To stop one repository there is `cfg hold`.
- [x] Repository names for cfg in `vars`. Rejected: whatever is cloned under the config path is synchronized, access is decided by which repositories get the host's deploy key.
- [x] Rewriting cfg in Rust. Measured: about 14 ms and 30 MB per run (10% of a sync) for 2-3 times the code. Stays Nushell.
- [x] Protected branches on GitHub. Rejected: they break `cfg rename` (an intended history rewrite).

## Store integrity

Done: `nix-verify` (weekly by default, `storeVerify.calendar = "daily"` on a server) re-reads every path, wants a signature on each, lists files nix does not know; local builds are signed by the host key in `/var/lib/nix-signing`; it shares a lock with `nh-clean`.

- [?] A root-level intruder can read the signing key and rewrite nix's database, so nothing checked on the machine itself proves anything against root. What can: Secure Boot with own keys (lanzaboote) plus a TPM that releases the disk key only for the measured boot chain (protects the powered-off machine); a list of store hashes kept off the machine and compared from a live USB; remote attestation (TPM quote checked by another machine). IMA/fs-verity for `/nix/store`: no ready NixOS module is known, needs research. Decide how far to go after FIDO2.
- [ ] vulnix: periodic scan of the current system for known CVEs. It does not detect tampering; that is nix-verify.
- [ ] Off-host backup of the config repositories that this host cannot rewrite. Agreed so far: the backup side pulls (never is pushed to) with a read-only deploy key and keeps dated snapshots (`git bundle --all`), so a history rewrite here (sometimes wanted: a secret pushed by mistake) never destroys older snapshots there. Open: where it runs (GitHub Actions on a schedule in a separate account/repository, the future server, or a friend's machine) and how long snapshots live.
- [?] "A human is at the keyboard" proof for commits: a FIDO2-backed SSH key (`ed25519-sk`) needs a touch per signature. Fits manual commits, not the timer. After FIDO2.
- [~] SSH key algorithm. Ed25519 is not obsolete: it is what OpenSSH recommends, and no stronger signature key type is available in it yet. What is new is post-quantum key exchange (on by default in current OpenSSH), which protects the session, not the key. Revisit when OpenSSH ships post-quantum signature keys. A separate topic is the passphrase on the private key file: the host key has none because the timer must use it unattended.

## System

- [ ] DNS: several independent sources. Today unbound forwards to Cloudflare, Quad9 and Control D and already moves to another one on a timeout or an error; but "no such name" from one of them is final, and with all three unreachable nothing resolves. Options: `forward-first: yes` (fall back to asking the root servers directly, unencrypted); a second forwarder set by another transport (DoH through dnscrypt-proxy); an issue/PR to unbound for retrying a negative answer elsewhere. Do not leave as is.
- [ ] Compiler cache. `programs.ccache.packageNames` rebuilds only the listed nixpkgs packages with ccache; there is no switch for "everything": a wrapped compiler changes every derivation, so nothing would come from the binary cache. Nix already caches whole builds. For work outside nix builds (cargo, cmake in a dev shell): sccache (Rust, C/C++, CUDA; the name remembered as "kcache" was not found) through `RUSTC_WRAPPER` and `CMAKE_<LANG>_COMPILER_LAUNCHER`. It evicts by size, not by age: add a tmpfiles rule removing entries unused for 30 days, like the trash.
- [ ] journald: 1G in total is set. A size limit per service does not exist in journald; for a service that floods, give it `LogNamespace=` with its own `SystemMaxUse=256M`. 4G on the server host.
- [ ] Mounting any filesystem: ZFS, NTFS, exFAT, btrfs, XFS, F2FS, APFS/HFS+ and other rare ones (`boot.supportedFilesystems` plus user-space tools).
- [~] bcachefs tmpdir: waits for upstream bcachefs (expected January); bcachefs is installed as DKMS now. Idea: big builds and archives use a disk `TMPDIR` on a subvolume outside snapshots instead of the tmpfs `/tmp` (20% of RAM).
- [~] GUI archiver (File Roller, Engrampa, Ark): much later.
- [~] GCC vs Clang as the default toolchain, free-threaded Python in a dev shell: later.
- [ ] systemd units of user-level daemons take their package from the pinned package revision; drivers and other low-level parts follow the system nixpkgs.
- [~] Server host: `restartIfChanged = false` for stateful services, bcachefs subvolumes, hosts entries for the local network without the Internet.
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
- **Host key `/root/.ssh/nixos-config`.** One key per host: it reaches the remotes (added as a deploy key only to the repositories this host may touch) and signs the commits cfg makes. Its public half is safe to publish: it only lets others verify signatures and lets a server recognize the key; it cannot be turned into the private half. A signature proves the host, not the person.
- **Hold vs lock.** Hold is a decision of the user ("do not sync this repository"), survives reboots, is skipped silently by the timer. The lock (`.git/cfg.lock`, not git's `index.lock`) only means "another cfg command is working here right now"; others wait up to 9 s. `--no-lock` skips the lock, never the hold.
- **Dirty repository.** The timer leaves it alone while files change, and 10 minutes after the last change syncs with `rebase --autostash` (the index is kept). A manual `cfg sync` does not wait.

## In the code

`grep -rn TODO` in common: coolercontrol to system packages (`hm/packages+fonts.nix`), `zstd_workers` (`sys/bootloader.nix`), `cpuid` and ASPM after the amd-s2idle test (`sys/hardware`), MangoHud, measuring Control D (`sys/network.nix`), nbfc profiles (`sys/options/services/nbfc-linux.nix`), power key to the niri config (`sys/hibernation.nix`). In VICTUS: hashed password, bcachefs subvolumes for the server, smartmontools.
