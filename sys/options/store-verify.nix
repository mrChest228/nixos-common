{ config, lib, pkgs, vars, com, cur, ... }: {
    options.storeVerify.calendar = lib.mkOption {
        type = lib.types.str;
        default = "weekly";
        example = "daily";
        description = "When nix-verify re-reads the whole /nix/store (systemd OnCalendar): weekly on a laptop, daily on a server";
    };
}
