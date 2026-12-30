{ config, lib, pkgs, vars, com, cur, ... }: let
    nix = "${config.nix.package}/bin/nix --extra-experimental-features nix-command";
in {
    # nix-verify: every store path is read back and compared with the hash in nix's database (a changed or
    # damaged file fails the unit). Signatures are not asked for: local builds carry none (TODO.md, store
    # integrity). Files in /nix/store that nix does not know are listed too: a build running right now
    # may be among them, nh-clean removes the rest. Not covered: a path added through nix itself (valid by
    # definition) and known vulnerabilities (vulnix). By hand: systemctl start nix-verify; journalctl -u nix-verify
    systemd = {
        timers.nix-verify = {
            wantedBy = [ "timers.target" ];
            timerConfig = {
                OnCalendar = config.storeVerify.calendar;
                Persistent = true; # a laptop that was off at the time runs it after the next boot
                RandomizedDelaySec = "1h";
                AccuracySec = "1m";
            };
        };
        services.nix-verify = {
            description = "Check /nix/store contents";
            # nh-clean takes the same lock (sys/nixos/nix.nix): gc must not delete paths under the check, the two wait for each other
            script = ''
                exec 9> /run/lock/nix-maintenance.lock
                ${pkgs.util-linux}/bin/flock 9
                known=$(${nix} path-info --all | ${pkgs.coreutils}/bin/sort)
                for path in /nix/store/*; do
                    case "$path" in *.lock|*.drv.chroot|*.check) continue ;; esac
                    ${pkgs.gnugrep}/bin/grep -qxF "$path" <<< "$known" || echo "not in nix's database: $path"
                done
                exec ${nix} store verify --all --no-trust
            '';
            serviceConfig = {
                Type = "oneshot";
                CPUSchedulingPolicy = "idle";
                IOSchedulingClass = "idle";
            };
        };
    };
}
