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
        # Ceiling, not a reservation. A file here is memory like a program's: it counts against vm.overcommit_ratio,
        # and the kernel has no rule "swap the file out before the programs", it evicts whatever was touched longest ago
        tmpfsSize = "75%";
    };
    # Shadows systemd's own tmp.conf (the tmpfiles module drops its copy when /etc has a file of the same name):
    # /tmp entries untouched for 2 days are removed, /var/tmp (on disk) keeps the 30-day default.
    # X: what lies in a user's directory ages the same way, the directory itself stays (TMPDIR points at it)
    environment.etc."tmpfiles.d/tmp.conf".text = ''
        q /tmp        1777 root root 2d
        q /var/tmp    1777 root root 30d
        X /tmp/user-*
    '';

    # A temporary directory of one's own, /tmp/user-UID: programs ask TMPDIR where to put temporary files, and in
    # plain /tmp everybody sees the names of everybody's. Mode 700; emptied by a reboot together with /tmp.
    # Anyone may create a directory of that name first, so it is used only when it is a real directory this user owns.
    # The login shell is bash (niri.nix), niri-session hands its environment to everything started in the session
    environment.extraInit = ''
        tmp="/tmp/user-$(id -u)"
        mkdir -m 700 "$tmp" 2>/dev/null
        if [ -d "$tmp" ] && [ ! -L "$tmp" ] && [ -O "$tmp" ] && chmod 700 "$tmp"; then
            export TMPDIR="$tmp"
        fi
        unset tmp
    '';
}
