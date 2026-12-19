{ config, lib, pkgs, vars, com, cur, ... }: {
    swapDevices = [{
        device = "/dev/disk/by-partlabel/${vars.host}-swap";
    }];
    boot.zswap = {
        enable = true;
        compressor = "zstd";
        shrinkerEnabled = true;
    };
    # /tmp in RAM (strictatime, so tmpfiles can age files exactly). Its pages are ordinary swappable memory:
    # under pressure they go to zswap (compressed RAM) and then to the swap partition, never to the root fs
    boot.tmp = {
        useTmpfs = true;
        tmpfsSize = "20%"; # ceiling, not a reservation; a runaway write fails with ENOSPC instead of pushing RAM into swap
    };
    # Shadows systemd's own tmp.conf (the tmpfiles module drops its copy when /etc has a file of the same name):
    # /tmp entries untouched for 2 days are removed, /var/tmp (on disk) keeps the 30-day default
    environment.etc."tmpfiles.d/tmp.conf".text = ''
        q /tmp     1777 root root 2d
        q /var/tmp 1777 root root 30d
    '';

    # A temporary directory of one's own: /run/user/UID is created by logind at the login as a tmpfs only its user can
    # enter and is removed with everything in it when the user's last session ends. Programs ask TMPDIR where to put
    # temporary files, so they go to its tmp/ and nobody else sees even their names; /tmp is left to root and services
    # (which get a private one from PrivateTmp). The login shell is bash (niri.nix), niri-session hands its environment
    # to everything started in the session
    environment.extraInit = ''
        if [ -n "$XDG_RUNTIME_DIR" ] && [ -w "$XDG_RUNTIME_DIR" ] && mkdir -p -m 700 "$XDG_RUNTIME_DIR/tmp"; then
            export TMPDIR="$XDG_RUNTIME_DIR/tmp"
        fi
    '';
    # Ceiling of /run/user/UID, 10% of RAM by default. Not a reservation: its pages are swappable like a program's
    # memory and count against vm.overcommit_ratio the same way, so a file there is taken from what programs may allocate
    services.logind.settings.Login.RuntimeDirectorySize = "75%";
}
