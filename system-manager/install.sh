#!/bin/sh
# System Manager installer for Linux (x86_64 & ARM64).
# Installs the native desktop app, CLI, and Applications menu entry without sudo.
# Needs only sh, tar, sha256sum (or shasum), and curl (or wget). Uses zstd when
# available for smaller, faster downloads and falls back to gzip automatically.
#
#   curl -fsSL https://g-ai.org/system-manager/install.sh | sh
#
# Flags (pass via `sh -s -- <flags>`):
#   --version <ver>     Install a specific version (e.g. '26.12.29#1')
#   --bin-dir <dir>     Where commands are installed (default: ~/.local/bin)
#   --data-dir <dir>    Where release files live (default: ~/.local/share/system-manager)
#   --no-desktop        Skip Applications menu entry and icon installation
#   --uninstall         Remove System Manager launchers, desktop entry, and versions
#   --quiet, -q         Minimal output
#   --help, -h          Show this help
#
# Environment:
#   SYSTEM_MANAGER_VERSION           Exact version to install
#   SYSTEM_MANAGER_HOME              Install data directory (default: $XDG_DATA_HOME/system-manager)
#   SYSTEM_MANAGER_BIN_DIR           Command directory (default: ~/.local/bin)
#   SYSTEM_MANAGER_RELEASE_BASE_URL  Mirror for releases/download (default: GitHub)
#   SYSTEM_MANAGER_NO_DESKTOP        Set to 1 to skip desktop entry & icon
#   NO_COLOR                         Disable ANSI colors
set -eu

repo="g-AI-org/system-manager"
min_glibc_major=2
min_glibc_minor=31

usage() {
  cat <<'EOF'
System Manager installer for Linux (x86_64 & ARM64)

Usage:
  curl -fsSL https://g-ai.org/system-manager/install.sh | sh
  curl -fsSL https://g-ai.org/system-manager/install.sh | sh -s -- [options]

Options:
  --version <ver>     Install a specific version (e.g. '26.12.29#1')
  --bin-dir <dir>     Command directory (default: ~/.local/bin)
  --data-dir <dir>    Install data directory (default: ~/.local/share/system-manager)
  --no-desktop        Skip desktop menu entry and icon
  --uninstall         Remove System Manager (keeps ~/.config/system-manager)
  -q, --quiet         Suppress banner and progress output
  -h, --help          Show this help
EOF
}

version="${SYSTEM_MANAGER_VERSION:-}"
base_url="${SYSTEM_MANAGER_RELEASE_BASE_URL:-https://github.com/${repo}/releases/download}"
xdg_data="${XDG_DATA_HOME:-}"
case "$xdg_data" in
  /*) ;;
  *) xdg_data="$HOME/.local/share" ;;
esac
sm_home="${SYSTEM_MANAGER_HOME:-${xdg_data}/system-manager}"
bin_dir="${SYSTEM_MANAGER_BIN_DIR:-$HOME/.local/bin}"
no_desktop="${SYSTEM_MANAGER_NO_DESKTOP:-0}"
uninstall=false
quiet=false

while [ "$#" -gt 0 ]; do
  case "$1" in
    --version)
      [ -n "${2:-}" ] || { printf 'system-manager install: --version requires a value\n' >&2; exit 1; }
      version="$2"; shift 2 ;;
    --version=)
      printf 'system-manager install: --version requires a value\n' >&2; exit 1 ;;
    --version=*)
      version="${1#*=}"; shift ;;
    --bin-dir)
      [ "$#" -ge 2 ] || { printf 'system-manager install: --bin-dir requires a value\n' >&2; exit 1; }
      bin_dir="$2"; shift 2 ;;
    --bin-dir=*)
      bin_dir="${1#*=}"; shift ;;
    --data-dir)
      [ "$#" -ge 2 ] || { printf 'system-manager install: --data-dir requires a value\n' >&2; exit 1; }
      sm_home="$2"; shift 2 ;;
    --data-dir=*)
      sm_home="${1#*=}"; shift ;;
    --no-desktop)
      no_desktop=1; shift ;;
    --uninstall)
      uninstall=true; shift ;;
    -q | --quiet)
      quiet=true; shift ;;
    -h | --help)
      usage; exit 0 ;;
    *)
      printf 'system-manager install: unknown option %s (run with --help)\n' "$1" >&2
      exit 1 ;;
  esac
done

expand_path() {
  p="$1"
  case "$p" in "~" | "~/"*) p="$HOME${p#"~"}" ;; esac
  case "$p" in
    /*) ;;
    *)
      cur="$(pwd -P && printf .)"
      p="${cur%??}/$p"
      ;;
  esac
  while [ "${p%/}" != "$p" ] && [ "$p" != / ]; do p="${p%/}"; done
  printf '%s' "$p"
}

sm_home="$(expand_path "$sm_home")"
bin_dir="$(expand_path "$bin_dir")"
xdg_data="$(expand_path "$xdg_data")"
apps_dir="${xdg_data}/applications"
icons_dir="${xdg_data}/icons/hicolor/scalable/apps"
desktop_file="${apps_dir}/system-manager.desktop"
icon_file="${icons_dir}/system-manager.svg"
versions_dir="${sm_home}/versions"
start_epoch="$(date +%s 2>/dev/null || printf '0')"

fail() {
  if "$interactive"; then printf '\r\033[2K' >&2; fi
  printf '\nsystem-manager install: %s\n' "$1" >&2
  exit 1
}

# ANSI output stays on stderr so `curl ... | sh` keeps live progress.
interactive=false
if [ -t 2 ] && [ "${TERM:-}" != dumb ] && ! "$quiet"; then interactive=true; fi
reset= bold= muted= accent= cyan= green= yellow=
if "$interactive" && [ -z "${NO_COLOR:-}" ]; then
  reset="$(printf '\033[0m')"
  bold="$(printf '\033[1m')"
  muted="$(printf '\033[2m')"
  accent="$(printf '\033[38;5;39m')"
  cyan="$(printf '\033[38;5;86m')"
  green="$(printf '\033[32m')"
  yellow="$(printf '\033[33m')"
fi

step() {
  if "$quiet"; then return 0; fi
  if "$interactive"; then
    printf '\r\033[2K  %s%s%s' "$muted" "$1" "$reset" >&2
  else
    printf '  %s\n' "$1" >&2
  fi
}

print_banner() {
  if ! "$interactive"; then return 0; fi
  printf '\n' >&2
  printf '  %s╭─────────╮%s\n' "$accent" "$reset" >&2
  printf '  %s│%s %s━━%s○%s──── %s│%s  %sSystem Manager%s\n' "$accent" "$reset" "$cyan" "$bold" "$muted" "$accent" "$reset" "$bold" "$reset" >&2
  printf '  %s│%s %s━━━━%s○%s── %s│%s  %sLinux desktop & CLI installer%s\n' "$accent" "$reset" "$cyan" "$bold" "$muted" "$accent" "$reset" "$muted" "$reset" >&2
  printf '  %s│%s %s━━━%s○%s─── %s│%s\n' "$accent" "$reset" "$cyan" "$bold" "$muted" "$accent" "$reset" >&2
  printf '  %s╰─────────╯%s\n\n' "$accent" "$reset" >&2
}

nl='
'
launcher_head="#!/bin/sh${nl}# system-manager-launcher${nl}exec '"
launcher_tail="' \"\$@\"${nl}"

launcher_script() {
  quoted="$(printf '%sx' "$1" | sed "s/'/'\\\\''/g")"
  printf '%s%s%s' "$launcher_head" "${quoted%x}" "$launcher_tail"
}

script_target() {
  [ -f "$1" ] && [ ! -L "$1" ] && [ "$(wc -c < "$1")" -le 4096 ] || return 0
  contents="$(cat "$1"; printf x)"
  contents="${contents%x}"
  case "$contents" in "$launcher_head"*"$launcher_tail") ;; *) return 0 ;; esac
  quoted="${contents#"$launcher_head"}"
  unquoted="$(printf '%sx' "${quoted%"$launcher_tail"}" | sed "s/'\\\\''/'/g")"
  unquoted="${unquoted%x}"
  [ -n "$unquoted" ] && [ "$(launcher_script "$unquoted"; printf x)" = "${contents}x" ] && printf '%s' "$unquoted"
  return 0
}

# True when $1 is <versions_dir>/<version>/<bin_name>.
version_binary() {
  cand="$1"
  root="$2"
  name="$3"
  case "$cand" in "$root"/*) ;; *) return 1 ;; esac
  case "${cand#"$root"/}" in */*/*) return 1 ;; */"$name") return 0 ;; *) return 1 ;; esac
}

is_owned_launcher() {
  cmd_path="$1"
  cmd_name="$2"
  real_versions=""
  if [ -d "$versions_dir" ]; then
    real_versions="$(CDPATH='' cd -P -- "$versions_dir" 2>/dev/null && pwd || true)"
  fi
  existing=""
  if [ -L "$cmd_path" ]; then
    existing="$(readlink "$cmd_path" 2>/dev/null || true)"
    case "$existing" in /*) ;; *) existing="$(dirname -- "$cmd_path")/${existing}" ;; esac
  else
    existing="$(script_target "$cmd_path")"
  fi
  [ -n "$existing" ] || return 1
  existing_dir="$(CDPATH='' cd -P -- "$(dirname -- "$existing")" 2>/dev/null && pwd || true)"
  case "$existing" in
    */./* | */../* | */. | */..) ;;
    *)
      if version_binary "$existing" "$versions_dir" "$cmd_name"; then return 0; fi
      if [ -n "$real_versions" ] && version_binary "$existing" "$real_versions" "$cmd_name"; then return 0; fi
      ;;
  esac
  if [ -n "$existing_dir" ] && [ -n "$real_versions" ] &&
    version_binary "${existing_dir}/${existing##*/}" "$real_versions" "$cmd_name"; then
    return 0
  fi
  return 1
}

refresh_desktop_caches() {
  if command -v update-desktop-database >/dev/null 2>&1 && [ -d "$apps_dir" ]; then
    update-desktop-database -q "$apps_dir" 2>/dev/null || true
  fi
  icon_theme_dir="${xdg_data}/icons/hicolor"
  if command -v gtk-update-icon-cache >/dev/null 2>&1 && [ -d "$icon_theme_dir" ]; then
    gtk-update-icon-cache -q -f -t "$icon_theme_dir" 2>/dev/null || true
  fi
}

if "$uninstall"; then
  print_banner
  removed=0
  for cmd in system-manager system-manager-app system-monitor-dock; do
    p="${bin_dir}/${cmd}"
    if [ -e "$p" ] || [ -L "$p" ]; then
      if is_owned_launcher "$p" "$cmd"; then
        rm -f "$p"
        removed=$((removed + 1))
      else
        printf '  %sSkipped %s (not managed by System Manager)%s\n' "$yellow" "$p" "$reset" >&2
      fi
    fi
  done
  if [ -f "$desktop_file" ] && grep -q '^# Managed by system-manager install\.sh$' "$desktop_file" 2>/dev/null; then
    rm -f "$desktop_file"
    removed=$((removed + 1))
  fi
  if [ -f "$icon_file" ] && [ -f "${sm_home}/.icon-managed" ]; then
    rm -f "$icon_file"
    removed=$((removed + 1))
  fi
  if [ -d "$versions_dir" ] || [ -L "${sm_home}/current" ] || [ -f "${sm_home}/.icon-managed" ]; then
    rm -rf "$versions_dir" "${sm_home}/current" "${sm_home}/.icon-managed"
    rmdir "$sm_home" 2>/dev/null || true
    removed=$((removed + 1))
  fi
  refresh_desktop_caches
  if [ "$removed" -eq 0 ]; then
    printf '  System Manager is not installed in %s.\n\n' "$sm_home" >&2
  else
    printf '  %sRemoved System Manager.%s\n' "$green" "$reset" >&2
    printf '  %sUser settings in ~/.config/system-manager were kept.%s\n\n' "$muted" "$reset" >&2
  fi
  exit 0
fi

print_banner
step "Checking system..."

case "$(uname -s)" in
  Linux) platform="linux" ;;
  Darwin)
    fail "macOS uses a native signed app bundle. Run \`just install-macos\` from the workspace, or use a Linux machine for this installer." ;;
  *)
    fail "unsupported operating system: $(uname -s). System Manager prebuilt archives currently support Linux (x86_64 and ARM64)." ;;
esac

case "$(uname -m)" in
  x86_64 | amd64) arch="x86_64" ;;
  aarch64 | arm64) arch="aarch64" ;;
  *)
    fail "unsupported architecture: $(uname -m). Supported Linux architectures: x86_64, aarch64." ;;
esac

# Check glibc compatibility before downloading anything.
check_glibc() {
  ver=""
  if command -v getconf >/dev/null 2>&1; then
    out="$(getconf GNU_LIBC_VERSION 2>/dev/null || true)"
    case "$out" in
      *glibc*[0-9]*) ver="$(printf '%s\n' "$out" | sed -n 's/.* \([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p')" ;;
    esac
  fi
  if [ -z "$ver" ] && command -v ldd >/dev/null 2>&1; then
    out="$(ldd --version 2>&1 | head -n 2 || true)"
    case "$out" in
      *musl*) fail "musl Linux (e.g. Alpine) is not supported; System Manager requires glibc ${min_glibc_major}.${min_glibc_minor}+." ;;
    esac
    ver="$(printf '%s\n' "$out" | sed -n '1s/.* \([0-9][0-9]*\.[0-9][0-9]*\)[^0-9]*$/\1/p')"
  fi
  if [ -n "$ver" ]; then
    maj="${ver%%.*}"
    min="${ver#*.}"
    min="${min%%.*}"
    case "$maj:$min" in
      *[!0-9:]*) ;;
      *)
        if [ "$maj" -lt "$min_glibc_major" ] || { [ "$maj" -eq "$min_glibc_major" ] && [ "$min" -lt "$min_glibc_minor" ]; }; then
          fail "glibc ${ver} is too old; System Manager requires glibc ${min_glibc_major}.${min_glibc_minor}+ (Ubuntu 20.04+, Debian 11+, Fedora 32+, Arch, etc.)."
        fi
        ;;
    esac
  fi
}
check_glibc

command -v tar >/dev/null 2>&1 || fail "tar is required"
if command -v sha256sum >/dev/null 2>&1; then
  checksum() { sha256sum < "$1" | cut -d' ' -f1; }
elif command -v shasum >/dev/null 2>&1; then
  checksum() { shasum -a 256 < "$1" | cut -d' ' -f1; }
else
  fail "sha256sum or shasum is required"
fi

downloader=""
if command -v curl >/dev/null 2>&1; then
  downloader="curl"
elif command -v wget >/dev/null 2>&1; then
  downloader="wget"
else
  fail "curl or wget is required"
fi

has_zstd=false
if command -v zstd >/dev/null 2>&1; then
  has_zstd=true
fi

# Exponential backoff: 1s, 2s, 4s on transient HTTP 408/429/5xx or network error.
backoff() {
  case "$1" in 408 | 429) ;; 4??) return 1 ;; esac
  [ "$2" -lt 4 ] && sleep "$((1 << ($2 - 1)))"
}

# Exit 44 on 404 so callers can distinguish missing assets from transient failures.
fetch() {
  url="$1"
  dest="$2"
  accept="${3:-*/*}"
  if [ "$downloader" = curl ]; then
    attempt=1
    while :; do
      code=0
      case "$url" in
        https://*)
          status="$(curl --proto '=https' --tlsv1.2 -sSL --connect-timeout 10 -H "Accept: ${accept}" -w '%{http_code}' "$url" -o "$dest")" || code=$? ;;
        *)
          status="$(curl -sSL --connect-timeout 10 -H "Accept: ${accept}" -w '%{http_code}' "$url" -o "$dest")" || code=$? ;;
      esac
      case "$code:$status" in 0:2??) break ;; esac
      backoff "$status" "$attempt" || break
      attempt=$((attempt + 1))
    done
    [ "$code" -eq 0 ] || return 1
    case "$status" in
      2??) return 0 ;;
      404) return 44 ;;
      *) printf 'GET %s returned HTTP %s\n' "$url" "$status" >&2; return 1 ;;
    esac
  else
    wget -q --server-response --timeout=15 --header="Accept: ${accept}" "$url" -O "$dest" 2>"$dest.headers" && rm -f "$dest.headers" && return 0
    if grep -q ' 404 ' "$dest.headers" 2>/dev/null; then rm -f "$dest.headers"; return 44; fi
    cat "$dest.headers" >&2; rm -f "$dest.headers"; return 1
  fi
}

mb() {
  tenths=$((($1 * 10 + 524288) / 1048576))
  printf '%s.%s' "$((tenths / 10))" "$((tenths % 10))"
}

download_start() {
  url="$1"
  dest="$2"
  if [ "$downloader" = curl ]; then
    case "$url" in
      https://*)
        curl --proto '=https' --tlsv1.2 -fsSL --connect-timeout 10 -w '%{http_code}' -D "$dest.headers" "$url" -o "$dest" >"$dest.status" 2>"$dest.errors" & ;;
      *)
        curl -fsSL --connect-timeout 10 -w '%{http_code}' -D "$dest.headers" "$url" -o "$dest" >"$dest.status" 2>"$dest.errors" & ;;
    esac
  else
    wget -q --server-response --timeout=15 "$url" -O "$dest" 2>"$dest.headers" &
  fi
  download_pid=$!
}

download_retry() {
  result=0
  wait "$download_pid" || result=$?
  download_pid=
  [ "$result" -ne 0 ] && [ -f "$2.status" ] && backoff "$(cat "$2.status")" "$attempt" || return 1
  attempt=$((attempt + 1))
  download_start "$1" "$2"
}

download() {
  if ! "$interactive"; then
    fetch "$1" "$2"
    return
  fi
  attempt=1
  dl_start="$(date +%s 2>/dev/null || printf '0')"
  download_start "$1" "$2"
  previous=-1
  ticks=0
  cr="$(printf '\r')"
  while kill -0 "$download_pid" 2>/dev/null || download_retry "$1" "$2"; do
    bytes=0
    total=0
    if [ -f "$2" ]; then bytes="$(wc -c < "$2")"; fi
    if [ -f "$2.headers" ]; then
      while read -r key value; do
        case "$key" in
          HTTP/*) total=0 ;;
          [Cc]ontent-[Ll]ength:) total="${value%"$cr"}" ;;
        esac
      done < "$2.headers"
    fi
    case "$total" in '' | *[!0-9]*) total=0 ;; esac
    ticks=$((ticks + 1))
    speed=""
    if [ "$bytes" -gt 0 ] && [ "$ticks" -ge 3 ]; then
      now_s="$(date +%s 2>/dev/null || printf '0')"
      dt=$((now_s - dl_start))
      if [ "$dt" -ge 1 ]; then
        rate_bytes=$((bytes / dt))
        speed="  $(mb "$rate_bytes") MB/s"
      fi
    fi
    if [ "$bytes" -ne "$previous" ]; then
      if [ "$total" -gt 0 ]; then
        percent=$((bytes * 100 / total))
        [ "$percent" -le 100 ] || percent=100
        filled=$((percent * 28 / 100))
        bar=; rest=; n=0
        while [ "$n" -lt 28 ]; do
          if [ "$n" -lt "$filled" ]; then bar="${bar}━"; else rest="${rest}─"; fi
          n=$((n + 1))
        done
        printf '\r\033[2K  %s%s%s%s%s %3d%%  %s%s / %s MB%s%s' \
          "$accent" "$bar" "$reset$muted" "$rest" "$reset" "$percent" \
          "$muted" "$(mb "$bytes")" "$(mb "$total")" "$speed" "$reset" >&2
      else
        printf '\r\033[2K  %sDownloading%s  %s MB%s%s' "$muted" "$reset" "$(mb "$bytes")" "$muted$speed" "$reset" >&2
      fi
      previous="$bytes"
    fi
    sleep 0.1
  done
  if [ "$result" -ne 0 ]; then
    printf '\n' >&2
    if [ -f "$2.errors" ]; then cat "$2.errors" >&2; else cat "$2.headers" >&2; fi
    return "$result"
  fi
  size="$(mb "$(wc -c < "$2")")"
  printf '\r\033[2K  %s━━━━━━━━━━━━━━━━━━━━━━━━━━━━%s 100%%  %s%s / %s MB%s\n' \
    "$cyan" "$reset" "$muted" "$size" "$size" "$reset" >&2
  rm -f "$2.headers" "$2.errors" "$2.status"
}

if [ -z "$version" ]; then
  step "Finding latest release..."
  tmp_index="$(mktemp)"
  trap 'rm -f "$tmp_index"' EXIT
  fetch "https://github.com/${repo}/releases/latest" "$tmp_index" "application/json" ||
    fetch "https://api.github.com/repos/${repo}/releases/latest" "$tmp_index" "application/json" ||
    fail "could not query latest release; set SYSTEM_MANAGER_VERSION to install a specific version"
  version="$(
    LC_ALL=C tr '{},' '\n\n\n' < "$tmp_index" |
      LC_ALL=C sed -n 's/^[[:space:]]*"tag_name"[[:space:]]*:[[:space:]]*"v\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*[^"]*\)"[[:space:]]*$/\1/p' |
      head -n 1
  )"
  rm -f "$tmp_index"
  trap - EXIT
  [ -n "$version" ] || fail "no published release found in ${repo}; set SYSTEM_MANAGER_VERSION"
else
  version="${version#v}"
fi

# GitHub tags and filenames use -N because # starts a URL fragment.
# Only a validated release identifier may become an installation directory.
case "$version" in
  '' | *[!0-9.#-]*) fail "invalid release version (expected e.g. '26.12.29#1')" ;;
esac
if ! printf '%s\n' "$version" | LC_ALL=C grep -Eq '^(0\.2\.0|[0-9]{2}\.[0-9]{2}\.[0-9]{2}([#-][1-9][0-9]*)?)$'; then
  fail "invalid release version (expected e.g. '26.12.29#1')"
fi
version="$(printf '%s' "$version" | tr '-' '#')"
artifact_version="$(printf '%s' "$version" | tr '#' '-')"
release_url="${base_url}/v${artifact_version}"
stem="system-manager-${artifact_version}-${platform}-${arch}"
target_dir="${versions_dir}/${version}"
stamp_expected="${version}:${platform}-${arch}"

check_versions() {
  for program in system-manager system-manager-app; do
    reported="$("$1/$program" --version </dev/null)" || return 1
    [ "$reported" = "$program $version" ] || return 1
  done
}

already_installed=false
if [ -x "${target_dir}/system-manager" ] && [ -x "${target_dir}/system-manager-app" ] &&
  [ -f "${target_dir}/.install-complete" ] && [ "$(cat "${target_dir}/.install-complete")" = "$stamp_expected" ] &&
  check_versions "$target_dir"; then
  already_installed=true
  step "System Manager ${version} (${arch}) is already installed."
else
  mkdir -p "$versions_dir"
  staging="$(mktemp -d "${versions_dir}/.staging-XXXXXX")"
  download_pid=
  trap '[ -z "$download_pid" ] || { kill "$download_pid" 2>/dev/null || true; wait "$download_pid" 2>/dev/null || true; }; rm -rf "$staging"' EXIT
  trap 'printf "\n" >&2; exit 130' INT
  trap 'printf "\n" >&2; exit 143' TERM

  if "$interactive"; then printf '\r\033[2K' >&2; fi
  if ! "$quiet"; then
    printf '  %sInstalling%s System Manager %s%s%s %s(%s-%s)%s\n\n' \
      "$muted" "$reset" "$bold" "$version" "$reset" "$muted" "$platform" "$arch" "$reset" >&2
  fi

  step "Fetching checksums..."
  fetch_status=0
  fetch "$release_url/SHA256SUMS" "${staging}/SHA256SUMS" || fetch_status=$?
  if [ "$fetch_status" -eq 44 ]; then
    fail "release $version was not found at $release_url"
  elif [ "$fetch_status" -ne 0 ]; then
    fail "could not download SHA256SUMS for v${version}"
  fi

  # Pick the smallest archive format supported natively on this host.
  archive=""
  expected=""
  format=""
  if "$has_zstd"; then
    cand="${stem}.tar.zst"
    cand_hash="$(grep " \*\{0,1\}${cand}\$" "${staging}/SHA256SUMS" | head -n 1 | cut -d' ' -f1 || true)"
    if [ -n "$cand_hash" ]; then
      archive="$cand"
      expected="$cand_hash"
      format="zstd"
    fi
  fi
  if [ -z "$archive" ]; then
    cand="${stem}.tar.gz"
    cand_hash="$(grep " \*\{0,1\}${cand}\$" "${staging}/SHA256SUMS" | head -n 1 | cut -d' ' -f1 || true)"
    if [ -n "$cand_hash" ]; then
      archive="$cand"
      expected="$cand_hash"
      format="gzip"
    fi
  fi
  [ -n "$archive" ] && [ -n "$expected" ] || fail "release v${version} has no archive for ${platform}-${arch}"

  step "Downloading ${archive}..."
  download "$release_url/$archive" "${staging}/${archive}" || fail "could not download ${archive}"

  step "Verifying SHA-256..."
  actual="$(checksum "${staging}/${archive}")"
  [ "$actual" = "$expected" ] || fail "SHA-256 mismatch for ${archive} (expected ${expected}, got ${actual})"

  step "Extracting..."
  if [ "$format" = zstd ]; then
    zstd -dc "${staging}/${archive}" | tar -xf - -C "$staging"
  else
    tar -xzf "${staging}/${archive}" -C "$staging"
  fi
  extracted="${staging}/${stem}"
  [ -x "${extracted}/system-manager" ] || fail "archive is missing system-manager executable"
  [ -x "${extracted}/system-manager-app" ] || fail "archive is missing system-manager-app executable"

  step "Verifying executables..."
  check_versions "$extracted" || fail "CLI and desktop must both report System Manager $version"
  printf '%s\n' "$stamp_expected" > "${extracted}/.install-complete"

  rm -rf "$target_dir"
  mv "$extracted" "$target_dir"
  rm -rf "${target_dir}/${stem}" "$staging"
  trap - EXIT
fi

# The release CLI knows the upstream version and both pinned checksums.
# Legacy releases have no setup command. Repeated installs also repair a
# missing helper, without touching the host package database or any disk.
if "$target_dir/system-manager" --help 2>/dev/null | grep -q 'setup-btrfs'; then
  step "Setting up Btrfs support..."
  if ! "$target_dir/system-manager" setup-btrfs >/dev/null 2>&1; then
    if "$interactive"; then printf '\r\033[2K' >&2; fi
    printf '  %sNote:%s Btrfs tools unavailable right now; click Install Btrfs tools in Storage to retry.\n' "$yellow" "$reset" >&2
  fi
fi

# Remember previously active version (if any) so pruning preserves it for rollback.
prev_active=""
if [ -L "${sm_home}/current" ]; then
  prev_link="$(readlink "${sm_home}/current" 2>/dev/null || true)"
  case "$prev_link" in
    versions/*) prev_active="${sm_home}/${prev_link}" ;;
    /*) prev_active="$prev_link" ;;
  esac
fi

# Keep an atomic `current` symlink for inspection and tooling.
ln -s "versions/${version}" "${sm_home}/.current.$$"
mv -Tf "${sm_home}/.current.$$" "${sm_home}/current" 2>/dev/null || {
  rm -f "${sm_home}/current" "${sm_home}/.current.$$"
  ln -s "versions/${version}" "${sm_home}/current"
}

step "Installing commands..."
mkdir -p "$bin_dir"

install_launcher() {
  cmd_name="$1"
  bin_path="${target_dir}/${cmd_name}"
  [ -x "$bin_path" ] || return 0
  dest="${bin_dir}/${cmd_name}"
  slot_empty=true
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    slot_empty=false
    if ! is_owned_launcher "$dest" "$cmd_name"; then
      fail "another ${cmd_name} already exists at ${dest}. Remove it and re-run, or run ${bin_path} directly."
    fi
  fi
  tmp_launcher="$(mktemp "${bin_dir}/.${cmd_name}.XXXXXX")"
  trap 'rm -f "$tmp_launcher"' EXIT
  launcher_script "$bin_path" > "$tmp_launcher"
  chmod 755 "$tmp_launcher"
  if "$slot_empty"; then
    ln "$tmp_launcher" "$dest" || fail "could not create ${dest}; another file appeared there."
  else
    mv -f "$tmp_launcher" "$dest"
  fi
  rm -f "$tmp_launcher"
  trap - EXIT
}

install_launcher "system-manager"
install_launcher "system-manager-app"
install_launcher "system-monitor-dock"

desktop_installed=false
if [ "$no_desktop" != "1" ]; then
  step "Integrating with desktop launcher..."
  mkdir -p "$apps_dir" "$icons_dir"
  if [ -f "${target_dir}/system-manager.svg" ]; then
    tmp_icon="$(mktemp "${icons_dir}/.system-manager-icon.XXXXXX")"
    cp "${target_dir}/system-manager.svg" "$tmp_icon"
    chmod 644 "$tmp_icon"
    mv -f "$tmp_icon" "$icon_file"
    printf 'managed\n' > "${sm_home}/.icon-managed"
  fi
  # Desktop Entry Spec Exec quoting for paths containing spaces or special chars.
  exec_app="${bin_dir}/system-manager-app"
  case "$exec_app" in
    *[[:space:]\"\'\\\`\$\(\)\&\;\<\>\|\*\?\~]*)
      esc_app="$(printf '%s' "$exec_app" | sed 's/\\/\\\\/g; s/"/\\"/g; s/\$/\\$/g; s/`/\\`/g')"
      exec_line="\"${esc_app}\""
      ;;
    *)
      exec_line="$exec_app"
      ;;
  esac
  tmp_desktop="$(mktemp "${apps_dir}/.system-manager.desktop.XXXXXX")"
  cat > "$tmp_desktop" <<EOF
# Managed by system-manager install.sh
[Desktop Entry]
Type=Application
Version=1.0
Name=System Manager
GenericName=Disk & System Manager
Comment=Inspect disks, manage partitions, USB devices, and system modules
Exec=${exec_line}
TryExec=${exec_app}
Icon=system-manager
Terminal=false
Categories=System;Utility;HardwareSettings;
Keywords=disk;ssd;nvme;hdd;partition;storage;usb;monitor;dock;
StartupNotify=true
StartupWMClass=system-manager
Actions=storage;devices;

[Desktop Action storage]
Name=Open Storage
Exec=${exec_line} --tab storage

[Desktop Action devices]
Name=Open Devices
Exec=${exec_line} --tab devices
EOF
  chmod 644 "$tmp_desktop"
  mv -f "$tmp_desktop" "$desktop_file"
  refresh_desktop_caches
  desktop_installed=true
fi

# Prune older managed versions (keep current + previous active version for rollback).
prev_kept=""
if [ -n "$prev_active" ] && [ "$prev_active" != "$target_dir" ] && [ -f "${prev_active}/.install-complete" ]; then
  prev_kept="$prev_active"
else
  for dir in "${versions_dir}"/*; do
    [ -d "$dir" ] || continue
    [ "$dir" != "$target_dir" ] || continue
    [ -f "${dir}/.install-complete" ] || continue
    if [ -z "$prev_kept" ] || [ "$dir" -nt "$prev_kept" ]; then
      prev_kept="$dir"
    fi
  done
fi
for dir in "${versions_dir}"/*; do
  [ -d "$dir" ] || continue
  [ "$dir" != "$target_dir" ] || continue
  [ "$dir" != "$prev_kept" ] || continue
  [ -f "${dir}/.install-complete" ] || continue
  rm -rf "$dir" 2>/dev/null || true
done

end_epoch="$(date +%s 2>/dev/null || printf '0')"
elapsed_note=""
if [ "$start_epoch" -gt 0 ] && [ "$end_epoch" -ge "$start_epoch" ]; then
  dt=$((end_epoch - start_epoch))
  if [ "$dt" -ge 1 ]; then
    elapsed_note=" in ${dt}s"
  fi
fi

if "$interactive"; then printf '\r\033[2K' >&2; fi
if ! "$quiet"; then
  if "$already_installed"; then
    printf '  %sSystem Manager %s is up to date%s' "$green" "$version" "$reset" >&2
  else
    printf '  %sInstalled System Manager %s%s%s' "$green" "$version" "$elapsed_note" "$reset" >&2
  fi
  if "$desktop_installed"; then
    printf ' %s(CLI + Applications menu)%s\n\n' "$muted" "$reset" >&2
  else
    printf '\n\n' >&2
  fi

  # PATH check & shell-specific setup command.
  read_from() {
    case "$1" in
      "") printf '%s' "$2" ;;
      /*) case "$1" in *[!A-Za-z0-9_./-]*) ;; *) printf '%s' "$1" ;; esac ;;
    esac
  }
  path_command=""
  path_rest="$bin_dir"
  path_prefix=""
  case "$bin_dir" in "$HOME"/*) path_rest="${bin_dir#"$HOME"}" path_prefix='$HOME' ;; esac
  case "$path_rest" in *[!A-Za-z0-9_./-]*) path_rest="" ;; esac
  if [ -n "$path_rest" ]; then
    path_line="export PATH=\"\$PATH:${path_prefix}${path_rest}\""
    shell_name="${SHELL:-}"
    case "${shell_name##*/}" in
      zsh)
        zsh_dir="$(read_from "${ZDOTDIR:-}" '~')"
        [ -z "$zsh_dir" ] || path_command="printf '\\n%s\\n' '${path_line}' >> ${zsh_dir}/.zshrc" ;;
      bash)
        path_command="printf '\\n%s\\n' '${path_line}' >> ~/.bashrc" ;;
      fish)
        config_dir="$(read_from "${XDG_CONFIG_HOME:-}" '~/.config')"
        fish_dir="${config_dir}/fish"
        [ -z "$config_dir" ] || path_command="mkdir -p ${fish_dir} && printf '\\n%s\\n' 'fish_add_path --append --path ${path_prefix}${path_rest}' >> ${fish_dir}/config.fish" ;;
    esac
  fi

  first_sm="$(command -v system-manager 2>/dev/null | tr -s / || true)"
  case "$first_sm" in "" | "${bin_dir}/system-manager") first_sm="" ;; esac
  on_path=false
  case ":${PATH}:" in
    *":${bin_dir}:"* | *":${bin_dir}/:"*) on_path=true ;;
  esac

  if [ -n "$first_sm" ]; then
    printf '  %sNote:%s another system-manager at %s runs first on PATH.\n' "$yellow" "$reset" "$first_sm" >&2
    printf '  Run %s%s/system-manager%s directly or adjust PATH.\n\n' "$bold" "$bin_dir" "$reset" >&2
  elif ! "$on_path"; then
    printf '  %s%s is not on your PATH yet.%s\n' "$yellow" "$bin_dir" "$reset" >&2
    if [ -n "$path_command" ]; then
      printf '  Add it permanently:\n\n    %s\n\n' "$path_command" >&2
    else
      printf '  Add %s to your PATH, then open a new terminal.\n\n' "$bin_dir" >&2
    fi
    printf '  Or run right now:\n\n' >&2
    printf '    %s%s/system-manager disks%s           %s# list SSD/HDD models%s\n' "$bold" "$bin_dir" "$reset" "$muted" "$reset" >&2
    if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
      printf '    %s%s/system-manager open storage%s    %s# open Storage UI%s\n\n' "$bold" "$bin_dir" "$reset" "$muted" "$reset" >&2
    else
      printf '    %s%s/system-manager inspect%s         %s# full disk & partition layout%s\n\n' "$bold" "$bin_dir" "$reset" "$muted" "$reset" >&2
    fi
  else
    printf '  Get started:\n\n' >&2
    printf '    %ssystem-manager disks%s           %s# list SSD/HDD models%s\n' "$bold" "$reset" "$muted" "$reset" >&2
    if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
      printf '    %ssystem-manager open storage%s    %s# open Storage desktop app%s\n' "$bold" "$reset" "$muted" "$reset" >&2
    fi
    printf '    %ssystem-manager inspect%s         %s# full disk & partition layout%s\n\n' "$bold" "$reset" "$muted" "$reset" >&2
  fi
  if "$desktop_installed" && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
    printf '  %sTip:%s You can also open %sSystem Manager%s from your desktop Applications menu.\n\n' "$muted" "$reset" "$bold" "$reset" >&2
  fi
fi
