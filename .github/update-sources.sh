#!/usr/bin/env bash
# Rewrite sources.json from Proton's Drive CLI release manifest (version.json).
# Trust chain: HTTPS (proton.me) -> version.json -> SHA-512 of the binary ->
# the binary itself (ELF architecture and the version string it embeds).
# Proton publishes no signatures for the CLI binaries, so TLS to proton.me is
# the only anchor. To limit the damage of a bad manifest, this also refuses
# version downgrades, a pinned version whose checksum changed, and URLs
# outside Proton's download directory.
# Only Stable releases are considered (and, should the manifest ever carry a
# RolloutPercentage, only fully rolled out ones).
# Needs: curl, jq, sha512sum, od, grep, GNU sort.
set -euo pipefail
# Keep errexit inside $(...) too; entry runs in a substitution.
shopt -s inherit_errexit

# Work from the repo root whatever the caller's cwd.
cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.."

manifest_url=https://proton.me/download/drive/cli/version.json
download_prefix=https://proton.me/download/drive/cli/
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

die() {
  echo "update-sources: $*" >&2
  exit 1
}

# Query the current sources.json. A missing file means a fresh start; an
# unreadable one is an error, so it can't silently skip the downgrade check.
pinned() {
  [[ -e sources.json ]] || return 0
  jq "$@" sources.json || die "cannot read sources.json"
}

curl -fsSL --proto '=https' --tlsv1.2 "$manifest_url" -o "$work/version.json" ||
  die "could not download $manifest_url"

# SC2016: the single-quoted $vars are jq variables.
# shellcheck disable=SC2016
entry() { # nix-system manifest-platform url-dir elf-machine
  local latest version url sha512 current newest pinned_sha512 bin machine

  # Every Stable release with exactly one file for this platform, then the
  # newest by version.
  latest=$(jq -r --arg platform "$2" '
    .Releases[]
    | select(.CategoryName == "Stable" and (.RolloutPercentage // 1) == 1)
    | select(.Version | type == "string" and test("^[0-9]+(\\.[0-9]+)+$"))
    | [.Files[] | select(.Platform == $platform)] as $files
    | select($files | length == 1)
    | "\(.Version) \($files[0].Url) \($files[0].Sha512CheckSum)"
  ' "$work/version.json" | sort -V | tail -1) || die "unexpected version.json layout"
  [[ -n "$latest" ]] || die "no Stable release for $2 in version.json"
  read -r version url sha512 <<<"$latest"

  [[ "$url" == "${download_prefix}${version}/$3/proton-drive" ]] ||
    die "unexpected download URL for $version: $url"
  [[ "$sha512" =~ ^[0-9a-f]{128}$ ]] || die "bad SHA-512 for $version: $sha512"

  current=$(pinned -r --arg sys "$1" '.[$sys].version // empty')
  if [[ -n "$current" ]]; then
    newest=$(printf '%s\n%s\n' "$current" "$version" | sort -V | tail -1)
    [[ "$newest" == "$version" ]] || die "refusing downgrade on $1: $current -> $version"
  fi

  # A release is never rebuilt under the same version; if the checksum moved,
  # stop and let a human look rather than follow it.
  pinned_sha512=$(pinned -r --arg sys "$1" --arg v "$version" \
    'if .[$sys].version == $v then .[$sys].sha512 // empty else empty end')
  if [[ -n "$pinned_sha512" ]]; then
    [[ "$pinned_sha512" == "$sha512" ]] ||
      die "checksum of the pinned $version changed upstream: $pinned_sha512 -> $sha512"
  else
    # New release: download it once to check the binary matches the manifest.
    bin=$work/proton-drive
    curl -fsSL --proto '=https' --tlsv1.2 "$url" -o "$bin" || die "could not download $url"
    echo "$sha512  $bin" | sha512sum --check --quiet || die "$url does not match its SHA-512"
    # ELF magic, then e_machine (little-endian 16-bit at offset 18).
    [[ "$(od -An -tx1 -N4 "$bin" | tr -d ' ')" == 7f454c46 ]] || die "$url is not an ELF binary"
    machine=$(od -An -tx1 -j18 -N2 "$bin" | tr -d ' ')
    [[ "$machine" == "$4" ]] || die "$url has ELF machine $machine, expected $4"
    # The CLI reports its version as cli-drive@<version>+<commit>.
    grep -qaF "cli-drive@${version}+" "$bin" || die "$url does not embed version $version"
    rm -f "$bin"
  fi

  jq -n --arg sys "$1" --arg version "$version" --arg url "$url" --arg sha512 "$sha512" \
    '{($sys): {$version, $url, $sha512}}'
}

# Build into the work dir: entry() reads the current sources.json, and a
# failure must leave it untouched.
{
  entry x86_64-linux linux/x64 linux-x64 3e00
  entry aarch64-linux linux/arm64 linux-arm64 b700
} | jq -s --sort-keys 'add' >"$work/sources.json"

# Both architectures must be on the same release.
[[ "$(jq '[.[].version] | unique | length' "$work/sources.json")" == 1 ]] ||
  die "architectures disagree on the version: $(jq -c 'map_values(.version)' "$work/sources.json")"

mv "$work/sources.json" sources.json
