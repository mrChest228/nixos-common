{ config, lib, pkgs, vars, com, cur, ... }:
let
    cfg = config.programs.cfg;
    commands = [ pkgs.cfg pkgs.gen pkgs.rebuild pkgs.reconf pkgs.clean ] ++ lib.optional cfg.update.enable pkgs.update;
in lib.mkIf cfg.enable {
    environment = {
        # diff-ignore is a store file of the generation, not a part of the cfg script: changing the list rebuilds
        # neither cfg nor what depends on it, and cfg opens it only when it has lines to print
        systemPackages = commands ++ [ (pkgs.writeTextDir "share/cfg/diff-ignore" (lib.concatLines cfg.diffIgnore)) ];
        pathsToLink = [ "/share/cfg" ];
    };
    # the root-only commands re-run themselves through sudo
    security.sudo.extraRules = [{
        groups = [ "wheel" ];
        commands = map (package: { command = lib.getExe package; options = [ "NOPASSWD" ]; }) commands;
    }];
    # the repos are owned by root but read by users (git refuses a repo owned by someone else otherwise)
    programs.git.config.safe.directory = [ "${vars.configPath}/*" ];
}
