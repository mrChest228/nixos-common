{ config, lib, pkgs, vars, com, cur, ... }: {
    options.cfg.diffIgnore = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ "flake.lock" "*.age" "*.sops.*" "secrets/**" ];
        description = "Files whose changed lines `cfg commit --diff` does not print, as globs matched at any depth: lock files (cfg lists their inputs itself) and encrypted secrets. cfg reads the list from /etc on every run";
    };
    config.environment.etc."nixos-config/diff-ignore".text = lib.concatLines config.cfg.diffIgnore;
}
