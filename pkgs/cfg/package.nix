# cfg — commits, syncs and fixes permissions of config repos in /etc/nixos (<vars.configPath>)
# Runs as root under per-repository locks; started by a user it re-runs itself through sudo.
# Installed and given a sudo rule by sys/config/packages+security.nix, cfg-sync/cfg-perms units in sys/config/services.nix (cfg-sync runs `cfg sync --quiet`).
# Called by update, rebuild and reconf for commits and permissions.
# Usage:
#   cfg commit [message] [--host (-h) <host|cur|com>] [--all (-a)] [--single (-s)] [--no-add (-n)] [--diff (-d)] — commit and push changes;
#     --diff shows the changed lines with their line numbers, except the files of programs.cfg.diffIgnore
#   cfg commit -m <message> <paths...> — commit and push only these files and directories
#   cfg status [paths...] [--host (-h) <host|cur|com>] [--all (-a)] [--diff (-d)] [--full (-f)] — what is changed and not committed;
#     --diff adds the changed lines (the three versions for a file with a conflict), --full lifts the limit on their number
#   cfg rename <message> [n] [--host (-h) <host|cur|com>] [--single (-s)] [--help] — rename this or an earlier commit
#     n is negative; omitted/-0 renames HEAD and -1 renames its parent; message and n may come in either order
#   cfg sync [--host (-h) <host|cur|com>] [--all (-a)] [--branch (-b) <branch>] [--quiet (-q)] — fetch, rebase and push; the only command that may confirm
#     a rewritten history or commits without a known signature, and the only one that leaves a conflict in the files to be resolved
#   cfg perms — repair config repository permissions
#   cfg hold [.|path|repo|all|com|cur] — pause cfg fetch/push; local commits and renames still work.
#     No target: the repository of the current directory. A hold is not the command lock: --no-lock does not bypass it
#   cfg hold-list — the held repositories, by whom and since when
#   cfg unhold [.|path|repo|all|com|cur] — resume cfg fetch/push
# Examples:
#   cfg commit "niri: blur"
#   cfg status sys hm/niri.nix --diff
#   cfg commit -m "niri: blur" hm/niri.nix
#   cfg rename "niri: blur"
#   cfg rename "niri: blur" -1   # rename the commit before the last one
#   cfg rename -1 "niri: blur"   # the same
#   cfg sync --host cur
#   cfg hold                   # hold the repository I am in
#   cfg sync --branch server   # that branch in every repo that has it, no checkout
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
