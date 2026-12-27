{ lib, vars, bin }:
''
        # Git runs here as root, so pulled/created files are root-owned; this fixes ownership under ${vars.configPath}.
        # Only wrong entries are touched: chown bumps ctime -> git rescans every file, and the path
        # unit below would retrigger itself forever.
        def --wrapped "main perms" [...args: string] {
            let given = (readArguments $args {} { no_lock: [ "--no-lock" ] } { hosts: [ "--hosts" "-h" ] })
            if ($given.words | is-not-empty) { error make { msg: $"($given.words | first): cfg perms takes only --hosts" } }
            let repos = (hostsRepos $given.hosts? | default (configRepos))
            if not ($given.no_lock? | default false) {
                withRepoLocks wait "cfg perms" $repos perms --no-lock --hosts ...($repos | path basename)
            }
            repairRepoPerms $repos
        }
        def repairRepoPerms [repos: list<string>] {
            let firstUser = "${builtins.head vars.users}"
            let users = ${lib.toNu vars.users}
            let foreign = (foreignHmDirs $repos)
            # never touched: foreign dirs, and cfg.lock, which stays 0600 (see lockRunner in _lib.nix)
            let prunes = ($foreign | append ($repos | each { |repo| $"($repo)/.git/cfg.lock" }) | each { |d| [ "-path" $d "-prune" "-o" ] } | flatten)
            for repo in $repos {
                if not ($repo | path exists) { continue }  # first boot: repos may not exist yet
                signByHand $repo
                let hm = $"($repo)/hm"
                if ($hm | path exists) {
                    ^${bin.find} $repo -path $hm -prune -o ! -user root -exec ${bin.chown} -h root '{}' +
                    # hm belongs to root (1755) with an ACL for the first user; the sticky bit stops anyone
                    # from renaming hm/root — `mv hm/root x; mkdir hm/root` would feed root someone else's
                    # code on the next passwordless reconf. The ACL's mask shows up as group bits in stat
                    # (hm looks 1775), so hm is excluded from the chmod steps below.
                    if ((^${bin.stat} -c %U $hm | complete).stdout | str trim) != "root" { ^${bin.chown} root $hm }
                    if not (((^${bin.stat} -c %a $hm | complete).stdout | str trim) in [ "1755" "1775" ]) { ^${bin.chmod} 1755 $hm }
                    let wantAcl = [ "user::rwx" $"user:($firstUser):rwx" "group::r-x" "mask::rwx" "other::r-x" ] | str join "\n"
                    if ((^${bin.getfacl} -cp $hm | complete).stdout | str trim) != $wantAcl { ^${bin.setfacl} -b -m $"mask::rwx,u:($firstUser):rwx" $hm }
                    for dir in (^${bin.find} $hm -mindepth 1 -maxdepth 1 -type d | lines) {
                        if ($foreign | any { |d| $d == $dir }) { continue }
                        let name = ($dir | path basename)
                        # files root evaluates must not be user-writable: update/reconf run without a
                        # password, that would be a passwordless path to root
                        let owner = if $name == "root" { "root" } else if ($users | any { |u| $u == $name }) { $name } else { $firstUser }
                        ^${bin.find} $dir ! -user $owner -exec ${bin.chown} -h $owner '{}' +
                    }
                    ^${bin.find} $hm -mindepth 1 -maxdepth 1 ! -type d ! -user $firstUser -exec ${bin.chown} -h $firstUser '{}' +
                } else {
                    ^${bin.find} $repo ! -user root -exec ${bin.chown} -h root '{}' +
                }
                # modes: readable by all (dirs need +x to enter), executable stays as git has it,
                # write only by the owner, no setuid/setgid (foreign dirs are pruned: never touched)
                ^${bin.find} $repo ...$prunes ! -type l ! -path $hm -perm /022 -exec ${bin.chmod} go-w '{}' +
                ^${bin.find} $repo ...$prunes ! -type l ! -path $hm -perm /6000 -exec ${bin.chmod} ug-s '{}' +
                ^${bin.find} $repo ...$prunes -type d ! -path $hm ! -perm -555 -exec ${bin.chmod} a+rx '{}' +
                ^${bin.find} $repo ...$prunes -type f ! -path $hm ! -perm -444 -exec ${bin.chmod} a+r '{}' +
            }
            for d in $foreign {
                reportProblem "cfg perms" $"foreign hm dir ($d): fix its owner and run cfg perms again" --quiet
            }
            if ($foreign | is-not-empty) { exit 1 }
        }
''
