# proton-drive-cli-nix

[![build](https://github.com/AndrewFarber/proton-drive-cli-nix/actions/workflows/build.yml/badge.svg)](https://github.com/AndrewFarber/proton-drive-cli-nix/actions/workflows/build.yml)

Nix flake that packages the Proton Drive CLI (`proton-drive`) for Linux from
Proton's official prebuilt binary. The binary is downloaded from `proton.me`
at build time. This repo contains no redistributed binaries.

Supports `x86_64-linux` and `aarch64-linux`. The CLI is MIT-licensed
([source](https://github.com/ProtonDriveApps/sdk/tree/main/cli)), but this
package uses Proton's prebuilt binary.

> [!NOTE]
> This is an unofficial community packaging, not affiliated with or endorsed
> by Proton AG.

## Try it

```sh
nix run github:AndrewFarber/proton-drive-cli-nix -- --help
nix run github:AndrewFarber/proton-drive-cli-nix -- auth login
```

## Use in a NixOS / Home Manager flake

```nix
inputs.proton-drive-cli.url = "github:AndrewFarber/proton-drive-cli-nix";
inputs.proton-drive-cli.inputs.nixpkgs.follows = "nixpkgs";  # optional

# then either
home.packages = [ inputs.proton-drive-cli.packages.${pkgs.stdenv.hostPlatform.system}.default ];
# or
nixpkgs.overlays = [ inputs.proton-drive-cli.overlays.default ];  # -> pkgs.proton-drive-cli
```

The overlay **replaces** nixpkgs' own `proton-drive-cli` (see below) with
this package.

`packages` is built against this flake's locked nixpkgs (`nixos-unstable`)
unless you set `follows`.

### How this differs from nixpkgs' `proton-drive-cli`

nixpkgs already has `proton-drive-cli`. It builds the CLI from the
`ProtonDriveApps/sdk` source with nixpkgs' `bun`. This flake instead takes
the binary Proton builds and tests (patched with `autoPatchelfHook`), and
follows Proton's releases daily, not on the nixpkgs update cadence. Both
install the `proton-drive` command, so install only one of them.

## Sign-in and session storage

`proton-drive auth login` signs in through your browser. The session is
stored in the Secret Service keyring through libsecret, so a Secret Service
provider (GNOME Keyring, KeePassXC, KWallet, ...) must be running and
unlocked. The wrapper puts `libsecret` and `glib` on `LD_LIBRARY_PATH`, since
the CLI loads them at runtime.

## How it works

Proton lists its CLI releases in
<https://proton.me/download/drive/cli/version.json> (human-readable:
[index.html](https://proton.me/download/drive/cli/index.html)): version and
per-platform binary URLs with SHA-512 checksums.

1. [`sources.json`](sources.json) pins one binary per architecture by URL and
   SHA-512, and [`package.nix`](package.nix) fetches it with `fetchurl`.
2. `package.nix` sets the ELF interpreter with `autoPatchelfHook` (the binary
   only links against glibc) and wraps it. It does **not** strip the binary:
   the CLI is a `bun build --compile` executable, and its JS bundle lives in
   an ELF section that stripping would remove.
3. The build runs `proton-drive version` and checks the version it reports.

## Updates

`.github/workflows/update.yml` runs daily:

1. `.github/update-sources.sh` reads `version.json` and picks the newest
   Stable release. For a new version it downloads each binary, checks it
   against the SHA-512 from the manifest, checks the ELF architecture, and
   checks that the binary embeds the expected version (`cli-drive@<version>+`).
   It refuses a version older than the one pinned, a pinned version whose
   checksum changed upstream, URLs outside
   `https://proton.me/download/drive/cli/<version>/`, and architectures that
   disagree on the version.
2. If anything changed, the package is built for both architectures
   (`build.yml`; aarch64 on GitHub's `ubuntu-24.04-arm` runner).
3. Only if the build passes, the new `sources.json` is committed to `main`.
   If `main` moved while the run was building, the commit is skipped (that
   combination was never built), and the next run starts over. The workflow
   only runs from `main`.

`.github/workflows/update-lock.yml` does the same weekly with
`nix flake update nixpkgs` for `flake.lock`.

To update locally instead: `just update` (Proton Drive CLI) or
`just update-lock` (nixpkgs), then `just build`.

The workflows run with read-only tokens. Only the final commit jobs get
`contents: write`, and every action is pinned to a commit SHA (Dependabot
proposes bumps). Those commit jobs push straight to `main`, so branch
protection on `main` must allow `github-actions[bot]` to push.

## Development

```sh
git clone https://github.com/AndrewFarber/proton-drive-cli-nix
cd proton-drive-cli-nix
direnv allow   # or: nix develop
```

The dev shell provides `just`, the lint tools, and `curl`/`jq` for the
update script. The repo ships an `.envrc` (`use flake`), so with
[direnv](https://direnv.net) and nix-direnv the shell loads automatically on
`cd`. Without direnv, enter it with `nix develop` or prefix commands with
`nix develop -c` (e.g. `nix develop -c just update`).

`just` lists the recipes: `lint`, `fmt`, `check`, `build`, `run`, `update`,
`update-lock`.

## Known limitations

- **No signatures upstream.** Proton signs neither `version.json` nor the
  CLI binaries. Trust rests on TLS to `proton.me` plus the SHA-512 in the
  manifest. Once pinned, Nix enforces the checksum, and the update script
  refuses downgrades and changed checksums.
- **Linux only.** Proton also ships macOS, FreeBSD, Windows and musl builds;
  this flake packages the glibc Linux ones.
- `proton-drive version` checks online for a newer release. It has no
  self-update command; update via this flake.
