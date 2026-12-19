{ config, lib, pkgs, vars, com, cur, ... }: {
    # No /usr: its only entry is /usr/bin/env, and with null the activation removes the link and both directories.
    # Packages don't need it (nixpkgs rewrites their shebangs to store paths); a script from outside that starts with
    # #!/usr/bin/env fails with "bad interpreter": run it as `<interpreter> script` or change its first line.
    # What is left in / that NixOS itself owns: /bin/sh (libc's system() and popen() have that path compiled in) and
    # /lib64/ld-linux-x86-64.so.2 (nix-ld.nix: the path is written into every foreign binary)
    environment.usrbinenv = null;
}
