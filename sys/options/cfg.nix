{ config, lib, pkgs, vars, com, cur, ... }: {
    options.cfg.diffIgnore = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ "flake.lock" "*.age" "*.sops.*" "secrets/**" ];
        description = "Files whose changed lines cfg never prints, as globs matched at any depth: lock files (cfg lists their inputs itself) and encrypted secrets";
    };
    # a store file of the generation, not a part of the cfg script: changing the list rebuilds neither cfg nor
    # what depends on it, and cfg opens the file only when it is about to print lines
    config.environment = {
        systemPackages = [ (pkgs.writeTextDir "share/cfg/diff-ignore" (lib.concatLines config.cfg.diffIgnore)) ];
        pathsToLink = [ "/share/cfg" ];
    };
}
