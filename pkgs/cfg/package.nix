# cfg — commits, syncs and fixes permissions of config repos in /etc/nixos (<vars.configPath>)
# Runs as root under per-repository locks; started by a user it re-runs itself through sudo.
# Installed and given a sudo rule by sys/config/packages+security.nix, cfg-sync/cfg-perms units in sys/config/services.nix (cfg-sync runs `cfg sync --quiet`).
# Called by update, rebuild and reconf for commits and permissions.
# Every command with its flags and examples: README.md in this directory. In short:
#   cfg status [paths...] [-N [-b <branches...>]] [-d <no|short|full>]   what is not committed, or the commit N back
#   cfg commit [message] [-p <paths...>]                           sync, commit, sign, push
#   cfg rename <message> [-N]                                       rename the last commit or the one N before it
#   cfg sync [-b <branches...>] [-a] [-q]                            fetch, rebase, push
#   cfg hold | unhold [target], cfg hold-list                       pause and resume fetch/push of a repository
#   cfg perms                                                       repair owners and modes
# --hosts (-h) <name|cur|com|path>... picks the repositories in every one of them: every word up to the next flag.
{ lib, pkgs, vars, com, cur }:
let
    scripts = import ../_lib.nix { inherit lib pkgs vars com; };
    subcommands = lib.concatStringsSep "\n" [
        (import ./commit.nix { inherit vars; })
        (import ./status.nix { inherit vars; })
        (import ./rename.nix { inherit vars; })
        (import ./sync.nix { inherit vars; inherit (scripts) bin; })
        (import ./hold.nix { inherit (scripts) bin; })
        (import ./perms.nix { inherit lib vars; inherit (scripts) bin; })
    ];
    definitions = [ ./report.nix ./history.nix ./sync-lib.nix ./inputs.nix ./lib.nix ]
        |> map (file: import file { inherit vars; inherit (scripts) bin; })
        |> lib.concatStringsSep "\n";
in (scripts.mkRootConfigCommand "cfg" ''
    ${scripts.nuBase}
    ${definitions}
    ${subcommands}
    # bare `cfg` shows the generated help
    def main [] { help main }
'').command
