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
    # One entry for every command, so that a mistake is answered with one line, "cfg: what is wrong",
    # not with Nushell's frame around the code of this script, and --help is the same everywhere.
    def --wrapped main [...args: string] {
        let rest = ($args | skip 1)
        # hold and unhold are ordinary Nushell commands: their flag is passed as a flag, not as a word
        let targets = ($rest | where { |word| $word != "--no-lock" })
        let usage = { commit: $COMMIT_USAGE, status: $STATUS_USAGE, rename: $RENAME_USAGE, sync: $SYNC_USAGE, hold: $HOLD_USAGE, unhold: $HOLD_USAGE, hold-list: $HOLD_USAGE, perms: $HOLD_USAGE }
        let command = ($args | get -o 0 | default "--help")
        try {
            if $command == "--help" {
                print ($usage | values | uniq | str join "\n")
            } else if $command not-in $usage {
                error make { msg: $"($command): no such command; cfg --help lists them" }
            } else if "--help" in ($rest | take until { |word| $word == "--" }) {
                print ($usage | get $command)
            } else {
                match $command {
                    "commit" => { cfg commit ...$rest }
                    "status" => { cfg status ...$rest }
                    "rename" => { cfg rename ...$rest }
                    "sync" => { cfg sync ...$rest }
                    "perms" => { cfg perms ...$rest }
                    "hold" => { cfg hold ...$targets --no-lock=("--no-lock" in $rest) }
                    "unhold" => { cfg unhold ...$targets --no-lock=("--no-lock" in $rest) }
                    "hold-list" => { if ($rest | is-empty) { cfg hold-list } else { error make { msg: $"($rest | first): cfg hold-list takes nothing" } } }
                }
            }
        } catch { |problem|
            print -e $"cfg: ($problem.msg? | default $problem)"
            exit 1
        }
    }
'').command
