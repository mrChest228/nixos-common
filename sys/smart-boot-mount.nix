{ config, lib, pkgs, utils, vars, com, cur, ... }:
let
    esp = config.boot.loader.efi.efiSysMountPoint;
in {
    # systemd's own ESP automount (systemd-gpt-auto-generator) stays as the fallback: it starts after this service and,
    # with the ESP already mounted, would fail with "already a mount point, refusing start". With the condition it is
    # skipped silently then, and works as before when this service has failed
    systemd.units."${utils.escapeSystemdPath esp}.automount" = {
        overrideStrategy = "asDropin";
        text = ''
            [Unit]
            ConditionPathIsMountPoint=!${esp}
        '';
    };
    # boot.automount is based on LoaderDevicePartUUID that are given from bootloader. Systemd-boot gives this variable, but some unknown bootloader (maybe even GRUB2) doesn't give it. I hate this. This service mounts /boot only from UEFI variables
    systemd.services.smart-boot-mount = {
        description = "ESP mount based on UEFI BootCurrent/BootXXXX variables only";
        # We need successful end of root switch
        requires = [ "local-fs-pre.target" ];
        after    = [ "local-fs-pre.target" ];

        # Before all the root dirs mount target
        before   = [ "local-fs.target" "boot.mount" "boot.automount" ];
        wantedBy = [ "local-fs.target" ];

        serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
        };
        unitConfig.DefaultDependencies = false;
        restartIfChanged = false; # The ESP is mounted once per boot, a changed unit must not remount it on nixos-rebuild

        path = with pkgs; [
            coreutils
            util-linux
        ];

        script = ''
            # The unit runs once per boot (restartIfChanged = false), so a mounted ESP here is always somebody else's
            mountpoint -q ${esp} && { echo "${esp} is already mounted"; exit 1; }
            [ -d /sys/firmware/efi/efivars ] || { echo "no EFI variables: not a UEFI boot"; exit 2; }
            mkdir -p ${esp}

            BOOT_HEX=$(od -An -t x1 -j 4 -N 2 /sys/firmware/efi/efivars/BootCurrent-8be4df61-93ca-11d2-aa0d-00e098032b8c | tr -d ' \n')
            [ -z "$BOOT_HEX" ] && { echo "BootCurrent EFI variable is empty"; exit 3; }

            BOOT_NUM="''${BOOT_HEX:2:2}''${BOOT_HEX:0:2}" # Little Endian fixing

            BOOT_VAR="/sys/firmware/efi/efivars/Boot''${BOOT_NUM}-8be4df61-93ca-11d2-aa0d-00e098032b8c"
            VAR_HEX=$(od -An -v -t x1 "$BOOT_VAR" | tr -d ' \n')

            PART_OFFSET_STR=''${VAR_HEX#*04012a00}
            [ "$PART_OFFSET_STR" == "$VAR_HEX" ] && { echo "Boot$BOOT_NUM EFI variable: no hard drive node in the device path"; exit 4; }

            RAW_UUID=''${PART_OFFSET_STR:40:32}
            echo "RAW_UUID: $RAW_UUID"
            [ ''${#RAW_UUID} -ne 32 ] && { echo "Boot$BOOT_NUM EFI variable: partition signature is too short"; exit 5; }

            # Little Endian fixing
            ESP_UUID="''${RAW_UUID:6:2}''${RAW_UUID:4:2}''${RAW_UUID:2:2}''${RAW_UUID:0:2}-''${RAW_UUID:10:2}''${RAW_UUID:8:2}-''${RAW_UUID:14:2}''${RAW_UUID:12:2}-''${RAW_UUID:16:4}-''${RAW_UUID:20:12}"
            echo "ESP_UUID: $ESP_UUID"

            # vfat partitions only. Patch the string for other types
            mount -t vfat -o dmask=0077,fmask=0177 PARTUUID="$ESP_UUID" ${esp} || { echo "mount of PARTUUID=$ESP_UUID failed"; exit 6; }
        '';
    };
}
