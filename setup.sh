#!/usr/bin/env bash
# setup.sh: the steps of action.yml. One script serves Linux, macOS and
# Windows (Git Bash on the hosted runners).
#
#   setup.sh resolve   the release that `latest` names, and the cache key parts
#   setup.sh install   xlings, then its mirror, index and packages
#
# Inputs arrive as SETUP_XLINGS_* environment variables (action.yml).
#
# WHAT IS THE INTERFACE AND WHAT IS NOT. action.yml's inputs and outputs are the
# interface and keep their meaning within a major version. Everything in this
# file is implementation: which installer runs, in what order, and what it falls
# back to may change in any release, provided the outputs mean what they did.
set -euo pipefail

version="${SETUP_XLINGS_VERSION:-latest}"
version="${version#v}"
mirror="${SETUP_XLINGS_MIRROR:-GLOBAL}"
packages="${SETUP_XLINGS_PACKAGES:-}"
update_index="${SETUP_XLINGS_UPDATE_INDEX:-false}"
add_to_path="${SETUP_XLINGS_ADD_TO_PATH:-true}"

# The lineage of what the cache holds (see action.yml). Raise it when a release
# of this script changes what ~/.xlings contains.
cache_version=1

case "$(uname -s)" in
  MINGW* | MSYS* | CYGWIN*) windows=1; user_home="$USERPROFILE"; exe=.exe ;;
  *)                        windows=0; user_home="$HOME";        exe=   ;;
esac
# Git Bash converts a POSIX path in an argument for a native program (curl,
# xlings); a workflow may turn that off for its own steps, and this script's
# paths (mktemp's /tmp/...) then reach curl unconverted and cannot be written.
# The conversion is this script's convention, whatever the caller's.
if [ "$windows" = 1 ]; then unset MSYS_NO_PATHCONV MSYS2_ARG_CONV_EXCL; fi
xlings_home="$user_home/.xlings"

out() { echo "$1=$2" >> "$GITHUB_OUTPUT"; }
log() { echo "setup-xlings: $*"; }
die() { echo "::error::setup-xlings: $*"; exit 1; }

# A path in the form a native program reads: forward slashes on Windows.
native() { if [ "$windows" = 1 ]; then cygpath -m "$1"; else printf '%s' "$1"; fi; }

# Highest release tag (vYYYY.M.D.N) of a GitHub repository. `git ls-remote`
# needs no API token and is not rate limited.
latest_tag() {
  git ls-remote --tags --refs "https://github.com/$1" \
    | sed -n 's#.*refs/tags/v\([0-9][0-9.]*\)$#\1#p' \
    | sort -t. -k1,1n -k2,2n -k3,3n -k4,4n | tail -1
}

# Runs "$@" up to three times, thirty seconds apart.
retry() {
  local n
  for n in 1 2 3; do
    "$@" && return 0
    [ "$n" = 3 ] || { log "attempt $n failed; retrying"; sleep 30; }
  done
  return 1
}

resolve() {
  local v="$version"
  [ "$v" != latest ] || v="$(latest_tag openxlings/xlings)"
  [ -n "$v" ] || die "cannot resolve the latest xlings release"
  out version "$v"
  out cache-version "$cache_version"
  # The package list belongs to the cache key: a cache saved before a line was
  # added would never gain that package.
  out packages "$(printf '%s' "$packages" | git hash-object --stdin | cut -c1-12)"
}

# The xlings executable this home holds, if any. Where the installer puts it
# is the installer's business, so the places it has used are looked at in turn.
find_xlings() {
  local c
  for c in "$xlings_home/subos/current/bin/xlings$exe" "$xlings_home/bin/xlings$exe"; do
    if [ -f "$c" ]; then printf '%s' "$c"; return 0; fi
  done
  return 1
}

# The release an executable answers, from `xlings --version` ("xlings 2026.12.18.1").
version_of() { "$1" --version 2>/dev/null | head -1 | awk '{print $2}'; }

# The project's own installer, from the tag of the release it installs so that
# the script that runs is the one released with that xlings; a release that
# predates the scripts takes them from main.
fetch_installer() {
  local name="$1" dest="$2" ref
  for ref in "v$version" main; do
    curl -fsSL --retry 2 --retry-delay 3 -o "$dest" \
      "https://raw.githubusercontent.com/openxlings/xlings/$ref/tools/other/$name" && return 0
  done
  return 1
}

# What the Windows installer does after it has chosen a release: download the
# release's archive, check the sha256 published beside it when there is one,
# unpack it and run its own `xlings self install`. It is the fallback for a
# runner where the installer script itself cannot run.
install_from_archive() {
  local tmp="$1" release="https://github.com/openxlings/xlings/releases/download/v$version" asset ok=
  for asset in "xlings-$version-openkal-bundle.tar.gz" "xlings-$version-windows-x86_64.zip"; do
    # No --retry-all-errors: an asset a release does not publish is a 404 to
    # move past, not a failure to repeat.
    if curl -L -fsS --retry 3 -o "$tmp/$asset" "$release/$asset"; then ok=1; break; fi
  done
  [ -n "$ok" ] || return 1
  if curl -L -fsS --retry 3 -o "$tmp/$asset.sha256" "$release/$asset.sha256" 2> /dev/null; then
    local want have
    want="$(cut -d' ' -f1 "$tmp/$asset.sha256" | tr -d '\r')"
    have="$(sha256sum "$tmp/$asset" | cut -d' ' -f1)"
    [ "$want" = "$have" ] || die "$asset is $have, the release states $want"
  fi
  case "$asset" in
    *.zip) if command -v unzip > /dev/null; then unzip -q -o "$tmp/$asset" -d "$tmp/unpacked"; else 7z x -y -o"$tmp/unpacked" "$tmp/$asset" > /dev/null; fi ;;
    *)     mkdir -p "$tmp/unpacked"; tar -xzf "$tmp/$asset" -C "$tmp/unpacked" ;;
  esac
  local dir
  dir="$(find "$tmp/unpacked" -maxdepth 1 -type d -name 'xlings-*' | head -1)"
  [ -n "$dir" ] && [ -f "$dir/bin/xlings$exe" ] || return 1
  ( cd "$dir" && "./bin/xlings$exe" self install )
}

install_xlings() {
  local have x
  if x="$(find_xlings)"; then
    have="$(version_of "$x")"
    if [ "$have" = "$version" ]; then
      log "xlings $have present"
      return 0
    fi
  fi
  local tmp script
  tmp="$(mktemp -d)"
  export XLINGS_VERSION="$version"
  export XLINGS_NON_INTERACTIVE=1
  if [ "$windows" = 1 ]; then
    # PowerShell 7: Windows PowerShell 5.1 cannot run the installer's probe
    # (openxlings/xlings#782).
    script="$tmp/quick_install.ps1"
    # SETUP_XLINGS_TEST_ARCHIVE=1 skips the installer script, so that CI runs the
    # fallback below on a runner where the script works. It is a test hook, not
    # part of the interface.
    if [ -z "${SETUP_XLINGS_TEST_ARCHIVE:-}" ] \
       && fetch_installer quick_install.ps1 "$script" \
       && retry pwsh -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$script")"; then
      :
    else
      log "the installer script did not run; installing from the release archive"
      install_from_archive "$tmp" || die "xlings $version could not be installed"
    fi
  else
    script="$tmp/quick_install.sh"
    fetch_installer quick_install.sh "$script"
    retry bash "$script" "v$version" < /dev/null
  fi
  find_xlings > /dev/null || die "xlings is not in $xlings_home after installation"
}

# The lines of an input that holds a list: `#` starts a comment, a blank line
# is nothing, and each other line is one argument list.
each_line() {
  local fn="$1" text="$2" line
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%%#*}"
    # shellcheck disable=SC2086  # each line is one argument list
    set -- $line
    [ "$#" -gt 0 ] || continue
    "$fn" "$@"
  done <<< "$text"
}

install_package() {
  log "xlings install $*"
  retry "$xlings" install "$@" -y
}

install() {
  install_xlings
  xlings="$(find_xlings)"
  local have
  have="$(version_of "$xlings")"
  [ "$have" = "$version" ] || die "xlings $version was requested, $have is installed"

  local bin
  bin="$(dirname "$xlings")"
  export PATH="$bin:$PATH"
  if [ "$add_to_path" = true ]; then
    if [ "$windows" = 1 ]; then cygpath -w "$bin"; else echo "$bin"; fi >> "$GITHUB_PATH"
  fi

  "$xlings" config --mirror "$mirror" > /dev/null
  if [ "$update_index" = true ]; then retry "$xlings" update; fi
  each_line install_package "$packages"

  # `path` is the executable itself, not the link a PATH directory holds to it:
  # a program that copies xlings (mcpp does, from MCPP_VENDORED_XLINGS) copies
  # the file it can run on its own.
  local real="$xlings_home/bin/xlings$exe"
  [ -f "$real" ] || real="$xlings"
  out version "$have"
  out path "$(native "$real")"
  out home "$(native "$xlings_home")"
  log "xlings $have ready"
}

case "${1:-}" in
  resolve) resolve ;;
  install) install ;;
  *) die "usage: setup.sh resolve|install" ;;
esac
