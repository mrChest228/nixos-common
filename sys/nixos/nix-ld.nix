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
            ]);
    };
}
