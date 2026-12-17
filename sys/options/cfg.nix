# The config commands (cfg, gen, rebuild, reconf, clean, update) and their sudo rules; the units are in services/cfg.nix
{ config, lib, pkgs, vars, com, cur, ... }:
let
    cfg = config.cfg;
    commands = [ pkgs.cfg pkgs.gen pkgs.rebuild pkgs.reconf pkgs.clean ] ++ lib.optional cfg.update.enable pkgs.update;
in {
    options.cfg = {
        enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            example = false;
            description = "Install the config commands and sync the config repositories by timer. Off for a system that does not manage itself, such as a live USB stick";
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
        strictSigners = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "Refuse commits from origin that are not signed by a known host (this one and those of /root/.ssh/nixos-config-signers) until a person confirms them. Off: such commits are taken and shown with UNSIGNED or UNKNOWN KEY and their lines";
        };
    };
    config = lib.mkIf cfg.enable {
        environment = {
            # Store files of the generation, not parts of the cfg script: changing them rebuilds neither cfg nor
            # what depends on it, and cfg opens them only when it has lines to print or an unknown signer to judge
            systemPackages = commands ++ [ (pkgs.writeTextDir "share/cfg/diff-ignore" (lib.concatLines cfg.diffIgnore)) ]
                ++ lib.optional cfg.strictSigners (pkgs.writeTextDir "share/cfg/strict-signers" "");
            pathsToLink = [ "/share/cfg" ];
        };
        # the root-only commands re-run themselves through sudo
        security.sudo.extraRules = [{
            groups = [ "wheel" ];
            commands = map (package: { command = "${package}/bin/${package.name}"; options = [ "NOPASSWD" ]; }) commands;
        }];
        # the repos are owned by root but read by users (git refuses a repo owned by someone else otherwise)
        programs.git.config.safe.directory = [ "${vars.configPath}/*" ];
    };
}
