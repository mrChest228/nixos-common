{ config, lib, pkgs, vars, com, cur, ... }: {
    systemd.settings.Manager = {
        DefaultTimeoutStopSec = "30s"; # Services stopping timer before killing during shutting down
        DefaultTimeoutStartSec = "30s";
    };
    # TODO (server host): systemd.services.<name>.restartIfChanged = false on stateful
    # services (NAS, DB, media), reloadTriggers where the daemon can reload; restart them by hand
    # journalctl reads this journal (every service's output and the kernel's messages, kept across reboots);
    # dmesg shows only the kernel's own buffer since boot; systemctl starts, stops and shows units
    services.journald.settings.Journal = {
        SystemMaxUse = lib.mkDefault "1G"; # Total size of /var/log/journal, the oldest files are removed first. TODO: 4G on the server host
        SystemKeepFree = "1G";             # Don't grow while the root fs has less free space than this
        # journald has no size limit per service, only a rate limit per service (below, its defaults written out):
        # a service printing more than that many lines in the interval loses the excess. A size cap for one noisy
        # service is a journal namespace of its own (LogNamespace=), see TODO.md
        RateLimitIntervalSec = "30s";
        RateLimitBurst = 10000;
    };
}
