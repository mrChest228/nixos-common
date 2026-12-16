{ config, lib, pkgs, vars, com, cur, ... }: let
    nix = "${config.nix.package}/bin/nix --extra-experimental-features nix-command";
    key = "/var/lib/nix-signing/secret-key"; # root only; its public half lies next to it
in {
    # Every path built on this machine is signed by the machine's own key, so "has a signature" holds for the
    # whole store and not only for what came from the caches. The key is made once, at the first activation.
    # What it proves: the path is as it was built or downloaded. What it cannot: root can read the key and sign
    # anything, so against a root-level intruder the answer is outside this machine (TODO.md, store integrity)
    system.activationScripts.nixSigningKey = ''
        if [ ! -s ${key} ]; then
            ${pkgs.coreutils}/bin/install -d -m 0700 /var/lib/nix-signing
            (umask 077; ${nix} key generate-secret --key-name ${vars.host}-1 > ${key})
            ${nix} key convert-secret-to-public < ${key} > ${key}.pub
            # what was built here before the key existed (nix marks it "ultimate") gets its signature now, once
            ${nix} path-info --all --sigs | ${pkgs.gawk}/bin/awk '$2 == "ultimate" { print $1 }' \
                | ${pkgs.findutils}/bin/xargs -r ${nix} store sign --key-file ${key} || true
        fi
    '';
    nix.settings.secret-key-files = [ key ];

    # nix-verify: every store path is read back and compared with the hash in nix's database (a changed or
    # damaged file fails the unit), and must carry a signature of a trusted cache or of this machine (listed as
    # untrusted otherwise). Files in /nix/store that nix does not know are listed too: a build running right now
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
            description = "Check /nix/store contents and signatures";
            # nh-clean takes the same lock (sys/nix.nix): gc must not delete paths under the check, the two wait for each other
            script = ''
                exec 9> /run/lock/nix-maintenance.lock
                ${pkgs.util-linux}/bin/flock 9
                known=$(${nix} path-info --all | ${pkgs.coreutils}/bin/sort)
                for path in /nix/store/*; do
                    case "$path" in *.lock|*.drv.chroot|*.check) continue ;; esac
                    ${pkgs.gnugrep}/bin/grep -qxF "$path" <<< "$known" || echo "not in nix's database: $path"
                done
                exec ${nix} store verify --all --sigs-needed 1 \
                    --option extra-trusted-public-keys "$(${pkgs.coreutils}/bin/cat ${key}.pub)"
            '';
            serviceConfig = {
                Type = "oneshot";
                CPUSchedulingPolicy = "idle";
                IOSchedulingClass = "idle";
            };
        };
    };
}
