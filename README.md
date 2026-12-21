# nixos-common

Modules shared by my NixOS hosts. No inputs and no lock of its own: each host is a separate repository
(`nixos-VICTUS`, ...) that imports from here by path and owns its `flake.lock`. What is left to do: `TODO.md`.

## What is wrong with Linux, most annoying first

Not complaints about NixOS: it already took almost everything out of `/`. What is listed is hard-coded below it,
in the kernel, in glibc's ABI and in systemd, and can only be fixed there.

Principles: one directory per purpose, with a name that says it; nothing in `/` that exists for compatibility
alone; memory must not sit idle (reserved and never touched, or held by a file nobody reads).

0. **Not Linux, but first so that it is not forgotten: iets refuses a local repository as an input.** Pure
   evaluation rejects `git+file:///etc/nixos/common` even when the lock pins it by revision and hash, so every
   `nh os`/`nh home` call here passes `--impure`. To do: file the issue (draft: `iets-issue.md`), then drop `--impure`.
1. **Swap does not grow and one cannot hibernate into a growing one.** A partition or a file of a size chosen in
   advance; too small and memory ends, too large and the disk is wasted. Wanted: one swap file that grows when
   memory does not fit and that hibernation writes into. Waiting for bcachefs. Until then: a swap partition and zswap.
2. **Five places for temporary files: `/tmp`, `/var/tmp`, `/run`, `/run/user/UID`, `/dev/shm`.** They differ in who
   may write, whether a reboot empties them and whether they are on disk, and the names say none of that.
   One would do, with the three properties as attributes of a directory in it.
3. **`/run`.** The same thing as `/tmp` (memory, emptied by a reboot), made a second root directory because `/tmp`
   was open to everyone and sometimes on disk. The name says nothing, and it cannot be renamed or linked: systemd
   mounts it itself and the path is compiled into systemd, udev, dbus and everything that talks to them.
4. **`/tmp` shows everyone's file names to everyone, and nothing removes a program's files when it exits.**
   The directory should be the program's own (user, then PID), gone with the process. Exists only for systemd
   units (`PrivateTmp`, `RuntimeDirectory`). Here: `/tmp/user-UID`, mode 700; per program is in `TODO.md`.
5. **`/usr`, `/usr/local`, `/bin`, `/sbin`, `/lib`.** A second disk mounted in 1971 because the first one was full,
   copied by every distribution since; has nothing to do with users. One directory of programs is enough.
   Here `/sbin`, `/lib` and `/usr/local` do not exist. `/usr/bin` does, thanks to every fucking script that
   starts with `#!/usr/bin/env` or `#!/usr/bin/python` instead of naming what it runs, the installer of half the
   programs downloaded from the internet among them. The kernel opens the path after `#!` as it is written and
   does not look into `PATH`, so nothing but a file at that very path helps: envfs (`sys/nixos/nix-ld.nix`) shows
   in `/usr/bin` and `/bin` whatever `PATH` has. Rule for myself: never write `/usr` anywhere, only `/bin` and
   `/lib`; in a script, `#!/bin/sh`, or `#!/usr/bin/env name` for anything else, while there is no other way.
6. **`/lib64`.** The path of the loader, `/lib64/ld-linux-x86-64.so.2`, is written into every program built for
   another distribution. A directory per kind of library is reasonable: libraries of two word sizes cannot be
   mixed. The name is not: they differ by architecture, not by "64", so it should have been `/lib-x86-64`.
   Stays while nix-ld is on, with that one file in it.
7. **`/bin/sh` and `#!/usr/bin/env`.** The first is compiled into libc (`system()`, `popen()`), so `/bin` exists for
   one link. The second exists because the kernel does not look an interpreter up in `PATH`, so every script names
   a program in a directory that is there for nothing else.
8. **Memory of a file in tmpfs and memory of a program are the same to the kernel.** A large temporary file pushes
   idle programs into swap instead of going there itself; a mount cannot be told "evict this first".
9. **`/run/user/UID`.** A directory `user` whose only purpose is one more level; `/run/user-UID` says the same.
   Compiled into systemd.
10. **`/srv`, `/mnt`, `/media`, `/opt`.** Empty directories created "by the standard". On NixOS only `/srv` appears
    (systemd's `home.conf`). `/mnt` is the one I use, so it is created at boot (`sys/disks.nix`).
11. **`/var/lib` puts the data of every service side by side**, one directory per service and nothing above it that
    says which data may sit next to which. Rights of the service's user are the only wall.
