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
- [ ] File the iets issue (first item of the list in README.md).

## cfg

- [x] A `git` wrapper that waits for cfg. Rejected. Git by hand is not serialized with cfg: a fetch never blocks it (fetch takes no `index.lock`), and the timer takes no lock at all when there is nothing to do. Only while cfg rewrites the worktree (rebase) plain git may answer "index.lock exists" and stop at once. The other way round cfg waits for git's `index.lock` 5 times 3 s and names the process.
- [ ] `update` updates every input (`nix flake update`). Wanted: only the chosen ones (`nix flake update nixpkgs home-manager ...`), listed in an option next to `programs.cfg.update.enable` (`programs.cfg.update.inputs`), so that inputs pinned on purpose (kernel, drivers) move only by hand.
- [ ] Known hosts for signatures: when the config is encrypted (sops-nix/agenix), list the other hosts' public keys declaratively in `/root/.ssh/nixos-config-signers`, one `NAME ecdsa-sha2-nistp384 AAAA...` per line (example: `nixos-config-signers.example`). Until then only this host is known, and what another machine pushed is fetched but not taken until `cfg sync` in a terminal accepts it.
- [ ] Commits without a known signature (GitHub web, a phone). Now: fetched and kept, shown with their lines, not taken; the service says so once; `cfg sync` in a terminal shows them and takes them after the user's password; a later commit of a known host on top takes them without a question. Open: an approval that does not need a terminal on every machine (for the server: approve once on the laptop with a signed empty commit, `cfg approve`), and a notice on the laptop that names the commit.
- [~] Signatures over a history with branches. Agreed: a signature covers what is under it in its own branch only; the code already does that, the scenarios below still have no fixtures. Now: what arrives on a branch is taken when its last commit is signed by a known host; that signature covers everything under it on that branch. Proposed: keep exactly that, per branch. A signed commit on branch B that grew from an unsigned commit X of branch A makes X accepted as a part of B only; A itself still ends in an unsigned commit and waits for a question. Reason: a signature says "I looked at what is under me", not "take every branch that passes through here". Merge commits (two parents): cfg rebases and makes none; one arriving from outside is covered like any other commit when a signed commit stands above it.
- [?] `cfg commit` without the key (FIDO2 left at home, typing a password in public). Now the host key lies on the disk and signs every commit with no question, so there is no such case yet. With FIDO2: the commit is made unsigned rather than refused (work must not be lost), pushed as a backup, and other hosts keep it aside as any unsigned commit until a signed one stands above it. A long run of unsigned commits is itself the sign of a break-in. Decide then.
- [ ] "[the lines of N more files: git show HASH]" still names git: `cfg status -N` shows a commit by its place in the branch, not by hash, and a commit that was fetched and not taken is in no branch. Either `cfg status <hash>` or leave git.
- [?] Diff: cut the indentation that all printed lines of a file share (4 spaces in every line of a hunk), when no line differs in it, so that nested code does not drift to the right in the terminal. Against: the line no longer looks as in the file, and a copied line loses its indent. Not done, to decide.
- [?] `cfg status -1` is the last commit and `cfg rename -1` is the one before the last (`-0` is the last there). Make them count the same way?
- [ ] Test not written: the same commit rehashed on remote and renamed here (`cfg rename`) before a sync. See what the report says and how it is resolved; add a fixture.
- [ ] Upload each host's public signing key to GitHub as a *signing key* (Settings, SSH and GPG keys). Gives the green "Verified" mark there and nothing else; cfg does not use it. The private key never leaves `/root/.ssh`.
- [ ] The `HOST: ` prefix of commit messages. cfg shows the host by signature and hides the equal prefix. The prefix stays for GitHub and IDEs, which show "Verified" only for keys uploaded to the account as signing keys and never show a name of ours. Drop it once that stops mattering.
- [x] `nix-verify --sigs-needed 1` and the local signing key. Removed: see Store integrity.
- [~] Fetch before taking the lock. Done so far: the timer asks origin with `ls-remote` without a lock and locks only the repositories that have something to do. The fetch itself still runs under the lock, because it writes into the repository.
- [ ] Manual `cfg sync` still walks the repositories one after another (it may print conflicts and must stay readable). The timer sync already does common first, then the rest at once.
- [ ] iets issue: pure evaluation refuses a local input outside the flake (`git+file:` locked by rev included), so every `nh os/home` call passes `--impure`. Draft: `iets-issue.md`. Goal: drop `--impure`.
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

- [ ] Root directory: `/usr` holds only `/usr/bin/env` (removing it, `environment.usrbinenv = null`, breaks every downloaded script that starts with `#!/usr/bin/env`), users' temporary files go to `/tmp/user-UID` (`sys/zswap+tmpfs.nix`). Left: the empty `/srv` that systemd's `home.conf` creates; `/lib64` stays while nix-ld is on (the alternative is running every foreign program in its own mount namespace, `buildFHSEnv`); a temporary directory per program, removed when it exits, exists only for systemd units (`PrivateTmp`, `RuntimeDirectory`), for the rest it needs a launcher.
- [ ] nix-ld: the list is nixpkgs' AppImage set plus what interpreters and command-line tools link to (libffi, sqlite, readline, fuse...). Compared with public configurations (Mic92/dotfiles `fhs-compat.nix`, the author of nix-ld; mitchellh, kclejeune, lucasew, inclyc, keenanweaver, linkfrg): nobody keeps a tested "base" list, most copy the module's default or Steam's/AppImage's set; what they had and I did not (libusb1, libbsd, nghttp2, libwebp, giflib) is added. Left: check against the benchmark that did not start and whatever else fails; `ldd program | grep "not found"` names what is missing.
- [?] Memory, to compare and measure, nothing decided:
    - zswap against "virtual swap" (vswap, the kernel patch series that lets zswap work without a swap device behind it; not merged when this was written: check its state) and against zram. Follow the project; today zswap needs the swap partition.
    - KSM (`hardware.ksm.enable`): merges equal pages, but only of programs that ask for it with `madvise(MADV_MERGEABLE)` (QEMU does) or of all with `ksmtuned`/`prctl(PR_SET_MEMORY_MERGE)`; costs CPU for scanning and opens a timing side channel between programs. Worth it with virtual machines, to measure otherwise.
    - `vm.overcommit_memory`: 0 is the default (heuristic: refuses only absurd requests), 1 never refuses, 2 refuses beyond swap + `vm.overcommit_ratio` % of RAM. My choice in principle is 2: what a program was promised it must get, otherwise it grows into memory as soon as some is freed, hangs and takes the system with it; either full reservation, or a program that handles a refused allocation itself, no freezes and no kills. Not set yet, because with 2 the limit counts promised and not used memory: browsers (V8 reserves gigabytes per tab), Go, Java, Electron, and every `fork` of a large process (Nix builds, shells) ask for far more than they touch, and get ENOMEM they do not handle with half of RAM free. To do on the laptop: watch `Committed_AS` against `CommitLimit` in `/proc/meminfo` for a usual day, then try 2 with a ratio that leaves that much room (and swap counts in full), with a way back in the boot menu.
    - My idea, to keep: memory must not sit idle. The kernel already does it per page: `malloc(10^6 elements)` reserves addresses only, a page of RAM is given on the first write to it, so an unused vector costs nothing. What does stay idle is memory a program wrote once and never reads again; that is what swap/zswap is for.
    - My idea, to keep: no OOM kill; a thread that asks for memory when there is none is frozen until the kernel frees some elsewhere. What exists: with overcommit the failure comes not from `malloc` but from the write to a page, where there is no error to return, hence the kill. cgroup v2 `memory.high` does freeze-and-reclaim (throttles the group instead of killing it), `memory.max` kills; systemd-oomd kills by pressure. To try: `MemoryHigh=` on the user slice or on heavy units so that they slow down instead of dying. A deadlock is possible when everything waits and nothing frees, so some killer stays as the last resort.
    - Languages: Rust (`try_reserve`, fallible allocation), Zig (every allocation returns an error) and C can handle ENOMEM; it only fires under overcommit 2 or a cgroup/ulimit limit. To look at once, not a task.
- [~] zswap command in Nushell (zswap-cli is not installed and not wanted): one coloured table from `/sys/module/zswap/parameters`, `/sys/kernel/debug/zswap` and `/proc/meminfo` (stored, compressed size, ratio, pool limit, rejected and written-back pages), plus switches for compressor, pool percent, shrinker. First list what zramctl could do that is missing here.
- [?] Secrets, compared by post-quantum encryption (no encryption without it); nothing is enabled yet. All three encrypt with age, whose post-quantum recipient is `age1pq1...` (hybrid ML-KEM-768 + X25519, `age-keygen -pq`, age 1.3; nixpkgs has 1.3.2). An SSH host key as recipient is never post-quantum, so each needs its own age key file on the host.
    - sops-nix: sops takes `age1pq1` since 3.12 (nixpkgs: 3.13.3, sops-nix is built with the same). Tried here: encrypts and decrypts. Trap: sops accepts a classical recipient next to a post-quantum one, each gets its own copy of the data key, and the file is then as weak as the classical one; age itself refuses such a mix. Several values per file, templates, the oldest and most used.
    - [nix-secrets](https://github.com/unnamed-systems/nix-secrets) (the "nix-secret" I remembered): Rust, age crate 0.13 with `age::pq`, `nix-secrets keygen --pq`; refuses the mix like age. NixOS, Home Manager, nix-darwin, Hjem; templates and generators. Young (since 2026-07, about 200 stars): read the code before trusting it. Not tried.
    - agenix: calls the `age` program, so it depends on which one: age 1.3.2 can, rage in nixpkgs (0.12.1) cannot. One file per secret. Which program its module calls by default: to check.
    - To decide: sops-nix (mature, but the mix must be forbidden by review of `.sops.yaml`) or nix-secrets (strict, young). In both, what is decrypted lands in `/run` at activation and never in the store.
- [ ] VICTUS: RTX 3050 Ti. Set up by hand, on the laptop, testing each step at once (not remotely, not by Devin). To decide there: `hardware.nvidia-container-toolkit.enable` (not obsolete: it is the current option, it replaced `virtualisation.docker.enableNvidia`; needed only to give the card to containers), PRIME offload, power on battery.
- [ ] VICTUS: nbfc-linux and my options for it (`sys/options/services/nbfc-linux.nix`, `nbfc-VICTUS.json`). Same rule: by hand on the laptop; a wrong fan curve is not something to push blind.
- [ ] nix-output-monitor: a total "left to download" line (its open issue #253). 2.2.0 (the pinned one) already shows `done/size` and a bar for every running download, but only inside the dependency graph, which it draws when something is being built; with downloads alone there are only path counters. It has no settings. Until then the total is the line nix prints before it starts ("... MiB download").
- [ ] DNS: several independent sources. Today unbound forwards to Cloudflare, Quad9 and Control D and already moves to another one on a timeout or an error; but "no such name" from one of them is final, and with all three unreachable nothing resolves. Decided: never fall back to unencrypted queries (no `forward-first`). Options left: a second forwarder set by another transport (DoH through dnscrypt-proxy); an issue/PR to unbound for retrying a negative answer elsewhere. Do not leave as is.
- [ ] Offline DNS table for when every encrypted resolver is blocked: a weekly job resolves, first of all, the sites I use myself (taken from unbound's own query statistics, plus a hand-written list), and then a world top list, and stores name -> addresses locally; switching to the table must need no rebuild, ideally happen by itself (unbound `local-data` loaded through `unbound-control`, or a small daemon unbound forwards to). Nothing ready is known: a daemon and a package of its own. Limits to keep in mind: CDN addresses change within hours and depend on location.
- [ ] Compiler cache: compare kache (github.com/kunobi-ninja/kache) and sccache, then pick one; no module until then. The requirement is one cache for the whole system, nix builds included (passing it into the nix sandbox), not per project. To check for each: what it caches (kache claims linked Rust executables too, sccache does not), C/C++ setup, whether it works inside the sandbox, speed on my projects. kache is not in the pinned nixpkgs, sccache is.
- [~] journald, important, later: 256M per service. 1G in total is set; journald has no size limit per service. Ways: `LogNamespace=` with its own `SystemMaxUse=256M` (a separate journald instance per namespace, read with `journalctl --namespace`), given by a module to every unit of ours and to the known flooders; or a timer that finds the units above 256M and reports them. Find out whether a default namespace for all units is workable. 4G on the server host.
- [ ] Mounting any filesystem: ZFS, NTFS, exFAT, btrfs, XFS, F2FS, APFS/HFS+ and other rare ones (`boot.supportedFilesystems` plus user-space tools).
- [~] bcachefs tmpdir: waits for upstream bcachefs (expected January); bcachefs is installed as DKMS now. Idea: big builds and archives use a disk `TMPDIR` on a subvolume outside snapshots instead of the tmpfs `/tmp` (20% of RAM).
- [~] GUI archiver (File Roller, Engrampa, Ark): much later.
- [~] GCC vs Clang as the default toolchain, free-threaded Python in a dev shell: later.
- [ ] systemd units of user-level daemons take their package from the pinned package revision; drivers and other low-level parts follow the system nixpkgs.
- [~] Server host (no repository yet; move this to its own list then): `storeVerify.calendar = "daily"`; journal 4G; `restartIfChanged = false` for stateful services, bcachefs subvolumes, hosts entries for the local network without the Internet.
- [ ] Hashed password file for the user (with secrets, see Sessions).
- [~] Face recognition at unlock (howdy) as an addition, never instead of the password or FIDO2; at the least, a photo of whoever logs in or fails to. With Sessions, after FIDO2.

## Kernel hardening

- [ ] Apply these settings in the NixOS module. After reboot, check that the IOMMU uses translated DMA and verify the three sysctl values.

```nix
boot.kernelParams = [                  # Pass these options to Linux at boot.
    "iommu.passthrough=0"              # Use IOMMU address translation by default for device access to RAM.
    "randomize_kstack_offset=on"       # Vary the kernel stack offset on each system call.
];                                     # End of the kernel command line options.
boot.kernel.sysctl = {                 # Apply these runtime settings through systemd-sysctl.
    "kernel.randomize_va_space" = 2;   # Randomize process addresses, including the stack, mappings and heap.
    "kernel.kptr_restrict" = 2;        # Show zero for kernel pointers printed with %pK, even to root.
    "kernel.dmesg_restrict" = 1;       # Require CAP_SYSLOG to read the kernel log with dmesg.
};                                     # End of the sysctl settings.
```

## Server disk encryption

- [ ] One LUKS2 volume per disk, including the boot SSD, with bcachefs on top (`aes-xts-plain64 --key-size 512`, two 256-bit AES keys). Let cryptsetup choose the sector size from the device. Keep bcachefs data and metadata checksums for accidental corruption.
- [?] SSD speed on the 7700X. Compare the same `fio` workload on scratch space with and without LUKS, including sequential transfers and small random I/O. Measure CPU time and tail latency as well as throughput. Try periodic TRIM through `allowDiscards` only if revealing unused ranges is acceptable.
- [ ] HDD recovery after RAID failure takes priority over a second cipher. Use a single encryption layer with independent unlock and recovery keys per HDD. Each surviving member can then be unlocked on another machine with its own code, even if the SSD or array is lost. A shared password would also allow separate unlocks but would expose every member if leaked.
- [?] Test recovery on a spare array before choosing the layout. A single unlocked member of a multi-device bcachefs may lack file data or metadata. If every HDD must be readable on its own, use a separate filesystem per HDD.
- [?] SSD unlock via fTPM and [Lanzaboote Measured Boot](https://nix-community.github.io/lanzaboote/how-to-guides/enable-measured-boot.html). Include PCR 4 for the boot loader and Lanzaboote image alongside PCR 0 and 7. Test PCR 1 and 2 for stability on this board. Verify the generated policy after a rebuild and boot loader update. Test recovery after a TPM reset on a test setup. Verify RAM encryption support and activation on this CPU and board. The running OS can still read mounted data.
- [?] Home-only boot. An IP address is public information. Require a separate home device to contribute a secret over an authenticated channel, with automatic unlock failing closed if unavailable. A separate TPM-only LUKS slot would bypass that requirement. If even a normal boot at home must leave the data locked, require a PIN or physical key before unlocking the protected volumes.
- [ ] Generate an independent random 32-byte unlock key per HDD, root-only on the encrypted SSD, outside Git, the Nix store and initrd. Each key can be replaced separately. Access to the unlocked SSD as root exposes all keys kept there. For especially sensitive HDDs keep one required secret off the server.
- [ ] Record a separate `systemd-cryptenroll --recovery-key` per LUKS volume on paper with its UUID, away from the server. Test each on a rescue system with compatible bcachefs support and without the original TPM or SSD key files. Check all slots for temporary passwords. Use Argon2id for any human passphrase (costs RAM and time per guess, paid at unlock only).
- [ ] Keep the LUKS header on each disk for portability. Metadata is public, the volume key is encrypted in each slot. Keep protected offline `cryptsetup luksHeaderBackup` copies separate from the codes and refresh after slot changes. An old header and an old code still unlock the same volume key. Test header recovery on a copy.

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
