# The options of cfg and the commands around it; what they switch on is in sys/config
{ config, lib, pkgs, vars, com, cur, ... }: {
    options.programs.cfg = {
        enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            example = false;
            description = "Install the config commands (cfg, gen, rebuild, reconf, clean) and sync the config repositories by timer. Off for a system that does not manage itself, such as a live USB stick";
        };
        # the inputs it updates will be listed here too (TODO.md)
        update.enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            example = false;
            description = "Install `update` (nix flake update, then a new boot generation). Off for a server, whose inputs are updated on purpose";
        };
        diffIgnore = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ "flake.lock" "*.age" "*.sops.*" "secrets/**" ];
            description = "Files whose changed lines cfg never prints, as globs matched at any depth: lock files (cfg lists their inputs itself) and encrypted secrets";
        };
    };
}
