# Draft: issue for numtide/iets

**Title:** Pure evaluation rejects a flake input that is a local git repository outside the flake (`git+file:` locked by `rev`)

**Setup**

- NixOS, `iets.classic.enable = true` (iets version: `<iets --version on the laptop>`).
- Host flake in `/etc/nixos/VICTUS`, with an input pointing at a sibling repository:
  `common.url = "git+file:///etc/nixos/common";`
- `flake.lock` pins that input by `rev` and `narHash`, so the evaluation is reproducible.

**What happens**

`nh os switch .` (pure evaluation, the default) fails; the same command with `--impure` works.
Error text: `<paste the full output of the failing command here>`
(an earlier run ended with `attribute 'currentSystem' missing`; to be confirmed on the current version).

**What is expected**

The input is locked by revision and hash, the same way a `github:` input is. Upstream Nix evaluates such a flake in pure mode. Pure evaluation should accept it without `--impure`.

**Why it matters**

The common repository must stay a local sibling directory: rebuilds have to work offline, and a commit made there is used before it is pushed anywhere. Today every `nh os` / `nh home` call has to pass `--impure`, which also switches off the purity checks for everything else in the configuration.

**To reproduce** (minimal)

```
mkdir -p /tmp/t/common /tmp/t/host && cd /tmp/t/common && git init -q
echo '{ outputs = { self }: { path = ./.; }; }' > flake.nix && git add . && git commit -qm init
cd ../host && git init -q
cat > flake.nix <<'X'
{ inputs.common.url = "git+file:///tmp/t/common";
  outputs = { self, common }: { value = builtins.pathExists (common.path + "/flake.nix"); }; }
X
git add . && nix flake lock && git add flake.lock
nix eval .#value            # with iets: fails;  with upstream nix: true
nix eval --impure .#value   # true
```

Not yet verified: the minimal reproduction above was written from the description of the failure, not run under iets. Run it on the laptop first and replace the two placeholders.
