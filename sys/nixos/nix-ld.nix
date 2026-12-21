{ config, lib, pkgs, vars, com, cur, ... }: {
    # Programs built for other distributions ask for /lib64/ld-linux-x86-64.so.2 and for libraries by bare name;
    # nix-ld stands at that path and looks the libraries up in the list below (they are not in any global /lib)
    programs.nix-ld = {
        enable = true;
        # Added to the module's own short list (zlib, zstd, libstdc++, curl, openssl, xz, systemd…), which is what
        # nix and systemd link to and not what a downloaded program wants.
        libraries =
            # what nixpkgs gives every AppImage: X11, Wayland, GL, Vulkan, GTK's stack, audio, fonts, SDL2, nss, dbus…
            pkgs.appimageTools.defaultFhsEnvArgs.multiPkgs pkgs
            ++ (with pkgs; [
                gtk3 libsecret krb5 libnotify           # the rest of that set: programs, not multiPkgs, there
                libxcrypt-legacy                        # libcrypt.so.1: glibc of other distributions still ships it
                ncurses icu libelf libunwind numactl    # terminal programs, .NET, profilers, benchmarks
                ocl-icd libva openal                    # OpenCL, video decoding, sound of games and benchmarks
                libxshmfence libxkbfile                 # Electron
                # below the desktop: what interpreters, databases and command-line tools link to
                fuse fuse3                              # libfuse.so.2: an AppImage mounts itself with it
                libffi sqlite readline libedit gdbm     # Python, Ruby and other interpreters shipped as binaries
                pcre2 lz4 libxslt libuv libaio          # grep-like tools, archives, XML, Node, databases and fio
                libseccomp libcap_ng                    # sandboxes of browsers and container tools
                # Compared with public configurations (the list of nix-ld's author, Mic92/dotfiles fhs-compat.nix,
                # and five more found by a code search): all they name is above or in the AppImage set, but these
                libusb1 libbsd nghttp2 libwebp giflib   # USB devices, BSD functions, HTTP/2, images
            ]);
    };
    # The other half of the same trouble: a script that starts with #!/usr/bin/python or #!/bin/bash. The kernel
    # opens that path as written and never looks into PATH. envfs mounts a file system over /usr/bin and /bin
    # in which any name is whatever the PATH of the asking program has under that name; /usr/bin/env and
    # /bin/sh are always there. It adds names and takes none away: with it off, only those two exist.
    # The price: every start through such a path goes through one more program (FUSE)
    services.envfs.enable = true;
}
