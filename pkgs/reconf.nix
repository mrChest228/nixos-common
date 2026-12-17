# reconf — commits config changes and switches the Home Manager configurations
# Runs as root under per-repository locks; started by a user it re-runs itself through sudo.
# Installed and given a sudo rule by sys/config/packages+security.nix; calls cfg commit and gen clean.
# Usage: reconf [message?] [--no-add (-n)]
# Example:
#   reconf
{ lib, pkgs, vars, com, cur }:
let
    scripts = import ./_lib.nix { inherit lib pkgs vars com; };
in (scripts.mkRootConfigCommand "reconf" ''
        ${scripts.nuSwitch}
        def main [message?: string, --no-add(-n), --no-lock] {
            if not $no_lock {
                let flags = (if $no_add { [ "--no-add" ] } else { [] }) ++ (if $message == null { [] } else { [ "--" $message ] })
                withRepoLocks wait reconf (switchRepos) --no-lock ...$flags
            }
            checkNoForeign
            commitIfChanged "Reconf" $message --no-add=$no_add
            homeSwitchAll
            ^${scripts.bin.gen} clean
        }
    '').command
