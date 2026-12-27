{ lib, pkgs, vars, com }: rec {
    # every external the scripts run, by absolute path: store paths for packages, the running system's for what must
    # match it (nix, systemctl, switch-to-configuration), the setuid wrapper for sudo
    bin = {
        chown = "${pkgs.coreutils}/bin/chown";
        chmod = "${pkgs.coreutils}/bin/chmod";
        stat = "${pkgs.coreutils}/bin/stat";
        readlink = "${pkgs.coreutils}/bin/readlink";
        id = "${pkgs.coreutils}/bin/id";
        env = "${pkgs.coreutils}/bin/env";
        install = "${pkgs.coreutils}/bin/install";
        find = "${pkgs.findutils}/bin/find";
        flock = "${pkgs.util-linux}/bin/flock";
        logger = "${pkgs.util-linux}/bin/logger";
        mkdir = "${pkgs.coreutils}/bin/mkdir";
        runuser = "${pkgs.util-linux}/bin/runuser";
        getfacl = "${pkgs.acl}/bin/getfacl";
        setfacl = "${pkgs.acl}/bin/setfacl";
        git = "${pkgs.git}/bin/git";
        ssh = "${pkgs.openssh}/bin/ssh";
        "ssh-keygen" = "${pkgs.openssh}/bin/ssh-keygen";
        nh = "${pkgs.nh}/bin/nh";
        gen = "${pkgs.gen}/bin/gen";
        cfg = "${pkgs.cfg}/bin/cfg";
        "notify-send" = "${pkgs.libnotify}/bin/notify-send";
        systemctl = "/run/current-system/sw/bin/systemctl";
        "systemd-run" = "/run/current-system/sw/bin/systemd-run";
        nix = "/run/current-system/sw/bin/nix";
        "nix-env" = "/run/current-system/sw/bin/nix-env";
        "nixos-rebuild" = "/run/current-system/sw/bin/nixos-rebuild";
        "switch-to-configuration" = "/run/current-system/bin/switch-to-configuration";
        sudo = "/run/wrappers/bin/sudo";
    };
    # this host's key for the config repositories: its public half is a deploy key of every repository the host may
    # use, and the signer of the commits made here
    hostKey = "/root/.ssh/nixos-config";
    # Whose commits are expected (git's allowed signers format, "name ssh-ed25519 AAAA..." per line). Built on
    # every run from this host's own public key plus signersExtra, the other hosts' keys. The repositories are
    # public and the keys are not for publishing, so neither file is in a repository
    signers = "/run/nixos-config/allowed_signers";
    signersExtra = "/root/.ssh/nixos-config-signers";
    # PATH for root scripts. sudo keeps the caller's PATH on NixOS, so the impl replaces it: a fake nix/git
    # earlier in the user's PATH would otherwise run as root. Everything the scripts run themselves is
    # called by full path; PATH only serves programs those start by name:
    #   /run/current-system/sw/bin  nh runs nix and nixos-rebuild by name; nix/HM activation may call systemctl
    childPath = [ "/run/current-system/sw/bin" ];
    # One lock per repository: <git dir>/cfg.lock, next to Git's own index.lock but a different file. Git creates
    # index.lock for the moment it rewrites the index and removes it; cfg.lock stays, what counts is the flock on
    # it, held while a cfg command works on the repository. Mode 0600: a flock needs only an open descriptor, so
    # a readable lock file would let any user block cfg. The file says who holds the lock.
    # A command run by hand waits for a busy repository 5 times 3 s, saying each time who holds it; the service
    # does not wait, its next run is 2 minutes away. Waiters are not queued: when the lock is released the
    # kernel wakes whichever it picks.
    # Usage: <mode> <label> <impl> <repo path>... -- <args>; mode wait runs `impl args` once under all the locks,
    # sync/sync-quiet run `impl sync --host <repo>` per repository, each under its own lock
    lockRunner = pkgs.writeScript "nixos-config-lock" ''
        #!${pkgs.nushell}/bin/nu -n
        const BUSY = 75  # flock's exit code here when the lock was not free in time
        const TRIES = 5
        def lockFile [repo: string] {
            let dir = (^${bin.git} -C $repo rev-parse --path-format=absolute --git-common-dir | complete)
            if $dir.exit_code != 0 { error make { msg: $"($repo): cannot resolve Git directory\n($dir.stderr)" } }
            let file = ([($dir.stdout | str trim) "cfg.lock"] | path join)
            if not ($file | path exists) { ^${bin.install} -m 0600 /dev/null $file }
            $file
        }
        def holder [file: string] {
            let owner = (try { open --raw $file | str trim } catch { "" })
            if ($owner | is-empty) { "unknown" } else { $owner }
        }
        # runs the rest under the repo's lock: at once when it is free, else (not the service) after waiting
        def --wrapped acquire [mode: string, label: string, repo: string, ...args: string] {
            let file = (lockFile $repo)
            let quiet = $mode == "sync-quiet"
            for try in 0..(if $quiet { 0 } else { $TRIES }) {
                if $try > 0 { print -e $"(ansi dark_gray)($repo): busy, waiting ($try)/($TRIES): (holder $file)(ansi reset)" }
                let rc = (try {
                    ^${bin.flock} --close -E $BUSY -w (if $try == 0 { "0" } else { "3" }) $file ${pkgs.nushell}/bin/nu -n $env.CURRENT_FILE held $mode $label $file ...$args
                    0
                } catch { |e| $e.exit_code? | default 1 })
                if $rc != $BUSY { return $rc }
            }
            if $quiet {
                ^${bin.logger} -t nixos-config -- $"($repo): busy, skipped ($label); holder: (holder $file)"
            } else {
                print -e $"(ansi yellow)($repo): still busy after ($TRIES * 3) s, ($label) not run; holder: (holder $file)(ansi reset)"
            }
            $BUSY
        }

        def --wrapped "main held" [mode: string, label: string, file: string, ...args: string] {
            let owner = ($env.SUDO_USER? | default "root")
            $"PID=($nu.pid) user=($owner) command=($label)(char nl)" | save --force $file
            let separator = ($args | enumerate | where {|arg| $arg.item == "--" } | first | get index)
            let more = ($args | take $separator)
            let command = ($args | skip ($separator + 1))
            let rc = (if ($more | is-empty) {
                try { ^${pkgs.nushell}/bin/nu -n ...$command; 0 } catch { |e| $e.exit_code? | default 1 }
            } else {
                acquire $mode $label ($more | first) ...($args | skip 1)
            })
            # BUSY is reserved for a timeout at this flock level.
            exit (if $rc == $BUSY { 1 } else { $rc })
        }

        def --wrapped main [mode: string, label: string, impl: string, ...args: string] {
            let separator = ($args | enumerate | where {|arg| $arg.item == "--" } | first | get index)
            let repos = ($args | take $separator)
            let flags = ($args | skip ($separator + 1))
            if ($repos | is-empty) { exec ${pkgs.nushell}/bin/nu -n $impl ...$flags }
            if $mode == "wait" {
                let rc = (acquire $mode $label ($repos | first) ...($repos | skip 1) ...[ "--" $impl ] ...$flags)
                exit (if $rc == $BUSY { 1 } else { $rc })
            }
            # common first: the hosts' locks point at it. The service then takes the rest at once, so one slow
            # or busy repository holds nobody back; a manual sync stays in order, it may ask questions
            let runOne = { |repo| acquire $mode $label $repo ...[ "--" $impl sync --host ($repo | path basename) --no-lock --batch ] ...$flags }
            let codes = if $mode == "sync-quiet" {
                [ (do $runOne ($repos | first)) ] ++ ($repos | skip 1 | par-each --keep-order $runOne)
            } else {
                $repos | each $runOne
            }
            # 0 or 77: something was reported; 76: nothing to say; BUSY: skipped, an error only for a manual sync
            let reported = ($codes | any { |rc| $rc in [ 0 77 $BUSY ] })
            let failed = ($codes | any { |rc| not ($rc in [ 0 76 77 $BUSY ]) or ($rc == $BUSY and $mode != "sync-quiet") })
            if $mode == "sync" and not $failed and not $reported {
                print $"(ansi dark_gray)everything up to date(ansi reset)"
            }
            exit (if $failed { 1 } else { 0 })
        }
    '';
    # Sudo and per-repo flock coordinate cfg commands; Git run by hand does not take these locks.
    mkRootConfigCommand = name: text: rec {
        # real script lives in the store: sudoers can only point at files users can't edit
        impl = pkgs.writeScript "${name}-impl" ''
            #!${pkgs.nushell}/bin/nu -n
            $env.PATH = ${lib.toNu childPath}
            use ${com + /sys/my-std.nu} *
            # common first, the rest by name: every command takes the locks in the same order
            def --wrapped withRepoLocks [mode: string, label: string, repos: list<string>, ...args: string] {
                let common = "${vars.configPath}/common"
                let rest = ($repos | where { |repo| $repo != $common } | uniq | sort)
                let ordered = (if $common in $repos { [ $common ] } else { [] }) ++ $rest
                exec ${pkgs.nushell}/bin/nu -n ${lockRunner} $mode $label $env.CURRENT_FILE ...$ordered ...([ "--" ] ++ $args)
            }
            ${text}
        '';
        command = pkgs.writeScriptBin name ''
            #!${pkgs.nushell}/bin/nu -n
            def --wrapped main [...args: string] {
                if not (is-admin) {
                    exec ${bin.sudo} ($env.CURRENT_FILE | path expand) ...$args
                } else {
                    exec ${impl} ...$args
                }
            }
        '';
    };
    # The person at the terminal proves it is a person: sudo asks the caller's password, ignoring any cached
    # credentials (-k). Runs as the caller, because root is never asked; a genuine root session (no SUDO_USER)
    # has already proven itself at login. Without a terminal there is nobody to ask: false
    nuConfirmHuman = ''
        # A yes/no question; Enter is "yes", with --no it is "no". Without a terminal there is nobody to ask: false
        def askYes [question: string, --no] {
            if not (is-terminal --stdin) { return false }
            let reply = (input $"($question) (if $no { "[y/N]" } else { "[Y/n]" }): " | str trim | str lowercase)
            $reply in [ "y" "ye" "yes" ] or ($reply == "" and not $no)
        }
        def confirmHuman [prompt: string] {
            if not (is-terminal --stdin) { return false }
            let sudoUser = ($env.SUDO_USER? | default "")
            if ($sudoUser | is-empty) { return true }
            try {
                ^${bin.runuser} -u $sudoUser -- ${bin.sudo} -k -v -p $"($prompt) [password for ($sudoUser)]: "
                true
            } catch { false }
        }
    '';
    # nushell text shared by every config command: safe git, reporting, foreign hm dir checks
    nuBase = ''
        ${nuConfirmHuman}
        def hostRepos [] {
            ls ${vars.configPath} | where { |e| $e.type == dir and ($"($e.name)/.git" | path exists) } | get name | where { |n| ($n | path basename) not-in [ "common" "cur" ] }
        }
        def configRepos [] {
            [ "${vars.configPath}/common" ] ++ (hostRepos)
        }
        # host: a repository's name, cur, com, or a path inside a repository ("." too)
        def hostRepo [host: string] {
            if ($host | str contains "/") or $host == "." {
                let repo = (repoFromPath $host)
                if $repo == null { error make { msg: $"($host): not inside a config repository" } }
                return $repo
            }
            let dir = (if $host == "cur" { "${vars.host}" } else if $host in [ "com" "common" ] { "common" } else { $host })
            if $dir !~ '^[A-Za-z0-9_][A-Za-z0-9_.-]*$' { error make { msg: $"($host): not a repo name" } }
            let repo = $"${vars.configPath}/($dir)"
            if not ($"($repo)/.git" | path exists) { error make { msg: $"($repo) is not a config repo" } }
            $repo
        }
        def repoFromPath [path: string] {
            let repos = (configRepos)
            let repoIds = ($repos | each { |r| (^${bin.stat} -L -c '%d:%i' $r | complete | get stdout | str trim) })
            mut p = ($path | path expand)
            loop {
                let id = (^${bin.stat} -L -c '%d:%i' $p | complete | get stdout | str trim)
                let hits = ($repoIds | enumerate | where { |x| $id != "" and $x.item == $id })
                if ($hits | is-not-empty) { return ($repos | get $hits.0.index) }
                let parent = ($p | path dirname)
                if $parent == $p { return null }
                $p = $parent
            }
        }
        def currentRepo [host?: string, --single] {
            if ($host | is-not-empty) { return (hostRepo $host) }
            let found = (repoFromPath $env.PWD)
            if $found == null or ($found == "${vars.configPath}/common" and not $single) {
                "${vars.configPath}/${vars.host}"
            } else {
                $found
            }
        }
        # all git calls go through this: hooks and fsmonitor are disabled so the repos' own hooks/watchers can't run, and the deploy key is used for SSH remotes.
        # Git run by hand knows nothing of cfg.lock and takes only its own index.lock, for the moment it rewrites
        # the index. cfg waits for that file 5 times 3 s, naming the process that holds it.
        def gitDirectory [repo: string] {
            let cached = (try { if $env._CFG_GIT_CONTEXT?.repo? == $repo { $env._CFG_GIT_CONTEXT.dir } } catch { null })
            if $cached != null { return $cached }
            let result = (^${bin.git} -C $repo rev-parse --absolute-git-dir | complete)
            if $result.exit_code != 0 { error make { msg: $"($repo): cannot resolve Git directory\n($result.stderr)" } }
            $result.stdout | str trim
        }
        def withRepoGitDirectory [repo: string, action: closure] {
            let dir = (gitDirectory $repo)
            with-env { _CFG_GIT_CONTEXT: { repo: $repo, dir: $dir } } { do $action $dir }
        }
        # the process that has Git's index.lock open: "PID=1234 user=gena command=git commit -m x"
        def indexLockHolder [indexLock: string] {
            let fds = (^${bin.find} /proc -maxdepth 3 -path '/proc/[0-9]*/fd/*' -lname $indexLock | complete | get stdout | lines)
            if ($fds | is-empty) { return "no process has index.lock open" }
            let pid = ($fds.0 | split row "/" | get 2)
            let command = (try { open --raw $"/proc/($pid)/cmdline" | decode utf-8 | str replace --all (char nul) " " | str trim } catch { "?" })
            let user = (^${bin.stat} -c %U $"/proc/($pid)" | complete | get stdout | str trim)
            $"PID=($pid) user=($user) command=($command)"
        }
        def --wrapped gitSafe [repo: string, ...args: string] {
            let input = $in
            let indexLock = ([(gitDirectory $repo) "index.lock"] | path join)
            mut tries = 0
            while ($indexLock | path exists) {
                let who = (indexLockHolder $indexLock)
                if $tries >= 5 { error make { msg: $"($repo): Git is still busy after 15 s \(($who)\); if no Git is running, ($indexLock) is stale: remove it" } }
                $tries += 1
                print -e $"(ansi dark_gray)($repo): Git is busy, waiting ($tries)/5: ($who)(ansi reset)"
                sleep 3sec
                # a script of several git commands takes the lock again at once: give it a second
                if not ($indexLock | path exists) { sleep 1sec }
            }
            # the host key ${hostKey} both reaches origin and signs every commit made here (commit, amend, rebase);
            # commit-tree ignores commit.gpgSign and is given -S where it is called
            let gitArgs = [
                -C $repo -c core.hooksPath=/dev/null -c core.fsmonitor=false
                -c "core.sshCommand=${bin.ssh} -i ${hostKey} -o IdentitiesOnly=yes"
                -c gpg.format=ssh -c "gpg.ssh.program=${bin."ssh-keygen"}" -c "user.signingKey=${hostKey}" -c commit.gpgSign=true
                -c "gpg.ssh.allowedSignersFile=${signers}"
            ] ++ $args
            if $input == null { ^${bin.git} ...$gitArgs } else { $input | ^${bin.git} ...$gitArgs }
        }
        # writes ${signers}; false while this host has no key, then nothing can be verified
        def signersKnown [] {
            if not ("${hostKey}.pub" | path exists) { return false }
            let own = "${vars.host} " + (open --raw "${hostKey}.pub" | str trim | split row " " | take 2 | str join " ")
            let extra = if ("${signersExtra}" | path exists) { open --raw "${signersExtra}" | lines | where { |line| ($line | str trim) != "" and not ($line | str trim | str starts-with "#") } } else { [] }
            let text = (([ $own ] ++ $extra | str join (char nl)) + (char nl))
            if (try { open --raw "${signers}" } catch { "" }) != $text {
                ^${bin.mkdir} -p -m 0700 -- ("${signers}" | path dirname)
                let tmp = $"${signers}.($nu.pid)"
                $text | save --force $tmp
                mv --force $tmp "${signers}"
            }
            true
        }
        def requireHostKey [] {
            if not ("${hostKey}" | path exists) { error make { msg: "no host key ${hostKey}: cfg signs every commit with it" } }
        }
        # Git run by hand in the repository signs with the host key as well (commit, rebase, merge): otherwise a
        # conflict resolved by hand would leave unsigned commits carrying this host's name
        def signByHand [repo: string] {
            let wanted = { "gpg.format": "ssh", "user.signingKey": "${hostKey}", "commit.gpgSign": "true", "gpg.ssh.allowedSignersFile": "${signers}" }
            let have = (^${bin.git} -C $repo config --local --get-regexp '^(gpg\.format|user\.signingkey|commit\.gpgsign|gpg\.ssh\.allowedsignersfile)$' | complete | get stdout | lines | each { |line| $line | split row " " | get -o 1 })
            if $have == ($wanted | values) { return }
            for key in ($wanted | columns) { ^${bin.git} -C $repo config --local $key ($wanted | get $key) }
        }
        # Notices of the timer-run sync: the journal plus a desktop notification, rate-limited. The state survives
        # reboots: one file per subject with the text, when it was first seen and when it was last reported.
        const NOTICE_DIR = "/var/lib/nixos-config/notices"
        def noticePath [key: string] {
            [$NOTICE_DIR ($key | str replace --all "/" "_")] | path join
        }
        def clearNotice [key: string] {
            let file = (noticePath $key)
            if ($file | path exists) { rm $file }
        }
        # error notices are keyed <repo>.error and <repo>_<branch>.error
        def errorKey [label: string] {
            ($label | str replace "${vars.configPath}/" "") + ".error"
        }
        def clearErrorNotices [repo: string] {
            let name = ($repo | path basename)
            if not ($NOTICE_DIR | path exists) { return }
            for file in (ls $NOTICE_DIR | get name) {
                let base = ($file | path basename)
                if $base == $"($name).error" or (($base | str starts-with $"($name)_") and ($base | str ends-with ".error")) { rm $file }
            }
        }
        # true when the notice is due: `first` after its subject was first seen (or after --since), then once
        # per `every` (null: never again). `subject` is the part of the text that does not change; a new subject starts over.
        def noticeDue [key: string, subject: string, first: duration, every: any, --since: datetime] {
            let file = (noticePath $key)
            let now = (date now)
            let saved = (try { open --raw $file | from json } catch { null })
            let state = if $saved != null and $saved.subject == $subject { $saved } else {
                { subject: $subject, since: ($since | default $now | format date '%+'), last: null }
            }
            let due = if $state.last == null {
                ($now - ($state.since | into datetime)) >= $first
            } else {
                $every != null and ($now - ($state.last | into datetime)) >= $every
            }
            if $due or $saved != $state {
                ^${bin.mkdir} -p -m 0700 -- $NOTICE_DIR
                (if $due { $state | upsert last ($now | format date '%+') } else { $state }) | to json --raw | save --force $file
            }
            $due
        }
        # to the notification daemon of every configured user who has one running; the hint makes a new notice
        # replace the previous one instead of piling up
        def notifyUsers [text: string, --urgency: string = "critical"] {
            for user in ${lib.toNu vars.users} {
                try {
                    ^${bin."systemd-run"} --quiet --collect --machine $"($user)@.host" --user ${bin."notify-send"} -u $urgency -a cfg -h string:x-canonical-private-synchronous:nixos-config "NixOS config" $text e> /dev/null
                } catch { }
            }
        }
        def notice [key: string, text: string, first: duration, every: any, --subject: string, --since: datetime, --urgency: string = "critical", --journal-only] {
            if not (noticeDue $key ($subject | default $text) $first $every --since=$since) { return }
            ^${bin.logger} -t nixos-config -- $"($text) [by ($env.SUDO_USER? | default "root")]"
            if not $journal_only { notifyUsers $text --urgency=$urgency }
        }
        # manual errors print in red; quiet errors (the service) go to the journal and to the users at once, and
        # while the same error stays, again every 30 minutes rather than on every 2-minute run
        def reportProblem [repo: string, text: string, --quiet] {
            if not $quiet {
                print -e $"(ansi red)($repo): ($text)(ansi rst)"
            } else {
                notice (errorKey $repo) $"($repo): ($text)" 0sec 30min
            }
        }
        # direct subdirs of hm whose owner is none of {root, first user, expected owner} are foreign:
        # never chown/chmod them (perms) and refuse to run anything else while they exist —
        # a stray owned-by-someone dir under hm can become code root evaluates after a passwordless reconf
        def foreignHmDirs [repos?: list<string>] {
            let firstUser = "${builtins.head vars.users}"
            let users = ${lib.toNu vars.users}
            mut bad = []
            for repo in ($repos | default (configRepos)) {
                let hm = $"($repo)/hm"
                if not ($hm | path exists) { continue }
                for dir in (^${bin.find} $hm -mindepth 1 -maxdepth 1 -type d | lines) {
                    let name = ($dir | path basename)
                    let owner = ((^${bin.stat} -c %U $dir | complete).stdout | str trim)
                    let allowed = if $name == "root" {
                        [ "root" ]
                    } else if ($users | any { |u| $u == $name }) {
                        [ "root" $firstUser $name ]
                    } else {
                        [ "root" $firstUser ]
                    }
                    if not ($allowed | any { |o| $o == $owner }) { $bad = ($bad | append $dir) }
                }
            }
            $bad
        }
        # foreign dirs always go to the journal and the first user's notifications, not only in --quiet
        def checkNoForeign [] {
            let foreign = (foreignHmDirs)
            for d in $foreign {
                reportProblem "cfg" $"foreign hm dir ($d): fix its owner and run cfg perms" --quiet
            }
            if ($foreign | is-not-empty) { exit 1 }
        }
    '';
    # nuBase plus what only the switching commands (update, rebuild, reconf) need.
    nuSwitch = ''
        ${nuBase}
        def switchRepos [] {
            [ "${vars.configPath}/common" "${vars.configPath}/${vars.host}" (currentRepo) ]
        }
        def commitIfChanged [prefix: string, message?: string, --no-add] {
            # status --porcelain is empty only when the worktree is clean
            let dirty = (not ((gitSafe $"${vars.configPath}/cur" status --porcelain | complete).stdout | is-empty))
            if $dirty or ($message | is-not-empty) {
                let msg = (if ($message | is-empty) { $"($prefix) (date now | format date '%Y-%m-%d %H:%M:%S %:z')" } else { $message })
                let noAddArgs = if $no_add { [ "--no-add" ] } else { [] }
                try { ^${bin.cfg} commit $msg --no-lock ...$noAddArgs } catch { }
                # a flake sees only what git tracks: with an uncommitted tree the build would silently miss new files
                if not ((gitSafe $"${vars.configPath}/cur" status --porcelain | complete).stdout | is-empty) {
                    error make { msg: "the config is not committed (see above), not switching" }
                }
            }
        }
        # root's HM must only come from root-owned, tightly permissioned hm/root dirs: root evaluates
        # these files and the switch runs without a password — a user-writable or ACL'd hm/root is a
        # passwordless path to root. If a check fails, only root's switch is skipped.
        def rootHmSafe [] {
            [ "${vars.configPath}/common/hm/root" "${vars.configPath}/${vars.host}/hm/root" ]
            | all { |d|
                if not ($d | path exists) { true } else {
                    let ownerOk = ((^${bin.find} $d -maxdepth 0 ! -user root | complete).stdout | is-empty)
                    let writeOk = ((^${bin.find} $d -maxdepth 0 -perm /022 | complete).stdout | is-empty)
                    let aclOk = ((^${bin.getfacl} -cp $d | complete).stdout | lines | where { |l| not ($l =~ '^(user|group|other|mask)::') } | is-empty)
                    $ownerOk and $writeOk and $aclOk
                }
            }
        }
        def homeSwitchAll [] {
            # runuser from root asks no password; sudo env_reset drops NH_FLAKE, hence the explicit flake path
            # --impure: see sys/nixos/iets.nix (iets reads the locked local common only in impure mode)
            if (rootHmSafe) {
                with-env { HOME: "/root" } { ^${bin.nh} home switch ${vars.configPath}/cur -c "root@${vars.host}" --impure }
            } else {
                print $"(ansi red)hm/root is not owned and permissioned for root; skipping root's home switch(ansi rst)"
            }
            for u in ${lib.toNu vars.users} {
                if ((^${bin.id} -u $u | complete).exit_code != 0) {
                    print $"(ansi yellow)($u): no such user yet, skipping home switch(ansi rst)"
                    continue
                }
                let uid = ((^${bin.id} -u $u | complete).stdout | str trim)
                ^${bin.runuser} -u $u -- ${bin.env} HOME=$"/home/($u)" XDG_RUNTIME_DIR=$"/run/user/($uid)" ${bin.nh} home switch ${vars.configPath}/cur -c $"($u)@${vars.host}" --impure
            }
        }
        # Generations switched into between two boots differ little: only the last of them is kept. lstGen is the
        # newest generation before this build; it is dropped unless it is the one booted from (bootedGen,
        # /run/booted-system: /run/current-system follows every switch and would always equal lstGen) or nothing new
        # was built. Deleting its profile link is safe while it runs: /nix/var/nix/gcroots/current-system holds it
        def dropLstGen [bootedGen: string, lstGen: string, newGen: string] {
            if ($lstGen == $bootedGen) or ($lstGen == $newGen) { return }
            let lstLinks = (ls /nix/var/nix/profiles
                | where { |e| $e.type == "symlink" and ($e.name | path basename | str starts-with "system-") }
                | where { |e| ((^${bin.readlink} -f $e.name | complete).stdout | str trim) == $lstGen })
            if (($lstLinks | length) == 1) {
                ^${bin."nix-env"} --profile /nix/var/nix/profiles/system --delete-generations ($lstLinks.0.name | path basename | str replace -a -r '\D' ''')

                ^${bin."switch-to-configuration"} boot
            }
        }
    '';
}