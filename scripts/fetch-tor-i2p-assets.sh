#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_DIR="$PROJECT_ROOT/app"
I2P_DIR="$APP_DIR/i2p"
TOR_PT_DIR="$APP_DIR/tor-pt"

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

TOR_EXPERT_BUNDLE_VERSION="${TOR_EXPERT_BUNDLE_VERSION:-16.0.1}"
TOR_EXPERT_BUNDLE_BASE_URL="${TOR_EXPERT_BUNDLE_BASE_URL:-https://archive.torproject.org/tor-package-archive/torbrowser/${TOR_EXPERT_BUNDLE_VERSION}}"
TOR_EXPERT_BUNDLE_LINUX_X86_64_SHA256="${TOR_EXPERT_BUNDLE_LINUX_X86_64_SHA256:-7039cb16060ab22e669852e55774d894b55f25ea8bd0ab7194d3478429a58725}"
TOR_EXPERT_BUNDLE_LINUX_AARCH64_SHA256="${TOR_EXPERT_BUNDLE_LINUX_AARCH64_SHA256:-67040520d44c87ccaaf5aa7df0dc1ff122eb938dbb600ae7722e8b6b75282a4b}"
TOR_EXPERT_BUNDLE_MACOS_X86_64_SHA256="${TOR_EXPERT_BUNDLE_MACOS_X86_64_SHA256:-15464d99adc3bb4de1308260d79878336b04a1ac1aeff83e10f192de7d235946}"
TOR_EXPERT_BUNDLE_MACOS_AARCH64_SHA256="${TOR_EXPERT_BUNDLE_MACOS_AARCH64_SHA256:-0b7d022017c31e3f972d06465bcd7ac50feb66ac825547419a934914fe4bb156}"

I2PD_VERSION_DEFAULT="3.0.0"
I2PD_VERSION="${I2PD_VERSION:-$I2PD_VERSION_DEFAULT}"
I2PD_BASE_URL="${I2PD_BASE_URL:-https://github.com/PurpleI2P/i2pd/releases/download/$I2PD_VERSION}"
I2PD_LINUX_AMD64_SHA512="${I2PD_LINUX_AMD64_SHA512:-d2b78dda11920484b370d56c3f5053d6a335b8aa929e284cbdd5009f83f1d1c5f90ec4d13335f03eaac8c6bd89895ee34e045cc40282bbd9946800a796094f7e}"
I2PD_LINUX_ARM64_SHA512="${I2PD_LINUX_ARM64_SHA512:-2c71ec0b466618192997bb3f1803943beadbd2f1cfb618b0b282bafeed4baa5839ff21e30b0736f6e81cba97d12f8649e34913c8d158421f8e2af996855280d9}"
I2PD_MACOS_SHA512="${I2PD_MACOS_SHA512:-3fe3355aaa61ea8241a0def37eed95a77cd96d5ce35a0e176094c92ddca74c3593e1c451e689d6d0a592b05f7a5b57683e3899ff4dc21c025f6167b5b4160e29}"
I2PD_LINUX_SOURCE="${I2PD_LINUX_SOURCE:-only}"
I2PD_REPO_URL="${I2PD_REPO_URL:-https://github.com/PurpleI2P/i2pd.git}"
I2PD_REF="${I2PD_REF:-3.0.0}"
I2PD_COMMIT="${I2PD_COMMIT:-137dde2f433b2142eec7a2307608d7d082be086f}"

TOR_PT_SOURCE="${TOR_PT_SOURCE:-auto}"
LYREBIRD_REPO_URL="${LYREBIRD_REPO_URL:-https://gitlab.torproject.org/tpo/anti-censorship/pluggable-transports/lyrebird.git}"
LYREBIRD_REF="${LYREBIRD_REF:-0.10.0}"
LYREBIRD_COMMIT="${LYREBIRD_COMMIT:-59ac7e400c384773f5584dbe366516ad04a33d9f}"
LYREBIRD_GO_MODULE="gitlab.torproject.org/tpo/anti-censorship/pluggable-transports/lyrebird"
TOR_PT_GO_INSTALL_FALLBACK="${TOR_PT_GO_INSTALL_FALLBACK:-1}"
FETCH_RETRY_ATTEMPTS="${FETCH_RETRY_ATTEMPTS:-4}"
FETCH_RETRY_DELAY_SECONDS="${FETCH_RETRY_DELAY_SECONDS:-3}"

log() {
  echo -e "${GREEN}[$(date +'%Y-%m-%d %H:%M:%S')]${NC} $1"
}

warn() {
  echo -e "${YELLOW}[WARN]${NC} $1"
}

error() {
  echo -e "${RED}[ERROR]${NC} $1" >&2
  exit 1
}

if [[ "${SKIP_TOR_I2P_FETCH:-}" == "1" ]]; then
  log "Skipping Tor/I2P asset fetch (SKIP_TOR_I2P_FETCH=1)."
  exit 0
fi

OS="$(uname -s)"
case "$OS" in
  Darwin) PLATFORM="macos" ;;
  Linux) PLATFORM="linux" ;;
  MINGW*|MSYS*|CYGWIN*) error "Use scripts/fetch-tor-i2p-assets.ps1 on Windows." ;;
  *) error "Unsupported OS: $OS" ;;
esac

ARCH_RAW="$(uname -m)"
case "$ARCH_RAW" in
  x86_64|amd64) ARCH_LABEL="x86_64" ;;
  aarch64|arm64) ARCH_LABEL="aarch64" ;;
  *) error "Unsupported architecture: $ARCH_RAW" ;;
esac

have_cmd() {
  command -v "$1" >/dev/null 2>&1
}

retry_cmd() {
  local attempts="$1"
  local delay="$2"
  local description="$3"
  shift 3

  local try=1
  local current_delay="$delay"
  while true; do
    if "$@"; then
      return 0
    fi
    if (( try >= attempts )); then
      warn "$description failed after ${attempts} attempts."
      return 1
    fi
    warn "$description failed (attempt ${try}/${attempts}); retrying in ${current_delay}s..."
    sleep "$current_delay"
    try=$((try + 1))
    current_delay=$((current_delay * 2))
  done
}

clone_repo() {
  local url="$1"
  local dest="$2"
  rm -rf "$dest"
  git init -q "$dest"
  git -C "$dest" remote add origin "$url"
}

normalize_mode() {
  echo "$1" | tr '[:upper:]' '[:lower:]'
}

tor_pt_source_enabled() {
  local mode
  mode="$(normalize_mode "$TOR_PT_SOURCE")"
  case "$mode" in
    1|true|yes|on|auto|only) return 0 ;;
    *) return 1 ;;
  esac
}

tor_pt_source_only() {
  local mode
  mode="$(normalize_mode "$TOR_PT_SOURCE")"
  case "$mode" in
    only) return 0 ;;
    *) return 1 ;;
  esac
}

i2pd_linux_source_enabled() {
  local mode
  mode="$(normalize_mode "$I2PD_LINUX_SOURCE")"
  case "$mode" in
    1|true|yes|on|auto|only) return 0 ;;
    *) return 1 ;;
  esac
}

i2pd_linux_source_only() {
  local mode
  mode="$(normalize_mode "$I2PD_LINUX_SOURCE")"
  case "$mode" in
    only) return 0 ;;
    *) return 1 ;;
  esac
}

download_file() {
  local url="$1"
  local dest="$2"

  if have_cmd curl; then
    curl -fsSL --retry 3 --retry-delay 2 -o "$dest" "$url"
    return 0
  fi
  if have_cmd wget; then
    wget -q -O "$dest" "$url"
    return 0
  fi
  error "Missing download tool: install curl or wget."
}

sha256_check() {
  local file="$1"
  local expected="$2"
  if [[ -z "$expected" ]]; then
    error "Missing expected SHA256 for $file"
  fi
  if have_cmd sha256sum; then
    local actual
    actual="$(sha256sum "$file" | awk '{print $1}')"
    [[ "$actual" == "$expected" ]] || error "SHA256 mismatch for $file"
    return 0
  fi
  if have_cmd shasum; then
    local actual
    actual="$(shasum -a 256 "$file" | awk '{print $1}')"
    [[ "$actual" == "$expected" ]] || error "SHA256 mismatch for $file"
    return 0
  fi
  error "Missing sha256sum/shasum to verify $file"
}

sha512_check() {
  local file="$1"
  local expected="$2"
  if [[ -z "$expected" ]]; then
    error "Missing expected SHA512 for $file"
  fi
  if have_cmd sha512sum; then
    local actual
    actual="$(sha512sum "$file" | awk '{print $1}')"
    [[ "$actual" == "$expected" ]] || error "SHA512 mismatch for $file"
    return 0
  fi
  if have_cmd shasum; then
    local actual
    actual="$(shasum -a 512 "$file" | awk '{print $1}')"
    [[ "$actual" == "$expected" ]] || error "SHA512 mismatch for $file"
    return 0
  fi
  error "Missing sha512sum/shasum to verify $file"
}

ensure_repo() {
  local url="$1"
  local ref="$2"
  local commit="$3"
  local dest="$4"

  if [[ ! -d "$dest/.git" ]]; then
    log "Cloning $url"
    if ! retry_cmd "$FETCH_RETRY_ATTEMPTS" "$FETCH_RETRY_DELAY_SECONDS" "clone $url" clone_repo "$url" "$dest"; then
      warn "Failed to clone $url"
      return 1
    fi
  fi
  git -C "$dest" remote set-url origin "$url"
  if ! (cd "$dest" && retry_cmd "$FETCH_RETRY_ATTEMPTS" "$FETCH_RETRY_DELAY_SECONDS" "fetch $commit from $url" env GIT_TERMINAL_PROMPT=0 git fetch --depth 1 origin "$commit" >/dev/null 2>&1); then
    warn "Failed to fetch $commit from $url"
    return 1
  fi
  if ! (cd "$dest" && GIT_TERMINAL_PROMPT=0 git checkout -q "$commit"); then
    warn "Failed to checkout $commit in $dest"
    return 1
  fi
  local head
  head="$(cd "$dest" && git rev-parse HEAD)"
  if [[ "$head" != "$commit" ]]; then
    warn "Expected $ref ($commit) but found $head in $dest"
    return 1
  fi
}

go_arch_label() {
  case "$1" in
    amd64) echo "x86_64" ;;
    arm64) echo "aarch64" ;;
    *) echo "$1" ;;
  esac
}

pt_go_arches() {
  if [[ "$PLATFORM" == "macos" ]]; then
    echo "amd64 arm64"
  elif [[ "$ARCH_LABEL" == "x86_64" ]]; then
    echo "amd64"
  else
    echo "arm64"
  fi
}

remove_legacy_pt_binaries() {
  local name
  for name in snowflake-client obfs4proxy; do
    rm -f "$TOR_PT_DIR/$PLATFORM/$name" \
      "$TOR_PT_DIR/$PLATFORM/$name-x86_64" "$TOR_PT_DIR/$PLATFORM/$name-aarch64"
  done
}

copy_lyrebird_notices() {
  local source="$1"
  local goos="$2"
  local goarch="$3"
  local modules notices module notice
  modules="$(mktemp)"
  notices="$(mktemp)"
  if ! (cd "$source" && CGO_ENABLED=0 GOWORK=off GOOS="$goos" GOARCH="$goarch" \
    go list -mod=readonly -deps -f '{{with .Module}}{{.Dir}}{{end}}' ./cmd/lyrebird) > "$modules"; then
    rm -f "$modules" "$notices"
    return 1
  fi
  # Keep notices for the actual linked modules, including Snowflake/WebRTC.
  # Module roots may contain spaces; process each path without word splitting.
  while IFS= read -r module; do
    [[ -n "$module" ]] || continue
    while IFS= read -r notice; do
      printf '\n===== %s / %s =====\n' "$(basename "$module")" "$(basename "$notice")" >> "$notices"
      cat "$notice" >> "$notices" || {
        rm -f "$modules" "$notices"
        return 1
      }
    done < <(find "$module" -maxdepth 1 -type f \
      \( -iname 'LICENSE*' -o -iname 'COPYING*' -o -iname 'NOTICE*' \) -print | LC_ALL=C sort)
  done < <(LC_ALL=C sort -u "$modules")
  if [[ ! -s "$notices" ]] || \
    ! cp "$notices" "$TOR_PT_DIR/$PLATFORM/lyrebird.LICENSE.txt" || \
    ! cp "$source/LICENSE-GPL3.txt" "$TOR_PT_DIR/$PLATFORM/lyrebird.LICENSE-GPL3.txt"; then
    rm -f "$modules" "$notices"
    return 1
  fi
  chmod 644 "$TOR_PT_DIR/$PLATFORM/lyrebird.LICENSE.txt" \
    "$TOR_PT_DIR/$PLATFORM/lyrebird.LICENSE-GPL3.txt" || {
      rm -f "$modules" "$notices"
      return 1
    }
  rm -f "$modules" "$notices"
}

build_lyrebird_from_directory() {
  local repo="$1"
  local goarch goos label output
  goos="$PLATFORM"
  [[ "$PLATFORM" != "macos" ]] || goos="darwin"
  mkdir -p "$TOR_PT_DIR/$PLATFORM"
  for goarch in $(pt_go_arches); do
    label="$(go_arch_label "$goarch")"
    output="$TOR_PT_DIR/$PLATFORM/lyrebird-$label"
    log "Building Lyrebird $LYREBIRD_REF ($goos/$goarch)"
    if ! (cd "$repo" && \
      CGO_ENABLED=0 GOWORK=off GOOS="$goos" GOARCH="$goarch" \
      go build -mod=readonly -buildvcs=false -trimpath \
      -ldflags "-s -w -buildid= -X main.lyrebirdVersion=$LYREBIRD_REF" \
      -o "$output" ./cmd/lyrebird); then
      return 1
    fi
    chmod +x "$output"
    printf 'version=%s\nsource=%s\ncommit=%s\n' \
      "$LYREBIRD_REF" "$LYREBIRD_REPO_URL" "$LYREBIRD_COMMIT" > "$output.SOURCE.txt"
    chmod 644 "$output.SOURCE.txt"
  done
  copy_lyrebird_notices "$repo" "$goos" "$goarch" || return 1
  remove_legacy_pt_binaries
}

build_tor_pt_via_go_module() {
  tor_pt_source_enabled && [[ "$TOR_PT_GO_INSTALL_FALLBACK" != "0" ]] && have_cmd go || return 1
  local tmpdir source
  tmpdir="$(mktemp -d)"
  # The module proxy can provide the same pinned commit if Git is unavailable.
  # Build from its verified cache instead of go install, which rejects a custom
  # GOBIN when cross-compiling the second macOS architecture.
  if ! (cd "$tmpdir" && GOWORK=off go mod download "$LYREBIRD_GO_MODULE@$LYREBIRD_COMMIT"); then
    rm -rf "$tmpdir"
    return 1
  fi
  source="$(cd "$tmpdir" && GOWORK=off go list -m -f '{{.Dir}}' "$LYREBIRD_GO_MODULE@$LYREBIRD_COMMIT")"
  rm -rf "$tmpdir"
  [[ -n "$source" ]] && build_lyrebird_from_directory "$source"
}

build_tor_pt_from_source() {
  tor_pt_source_enabled && have_cmd go && have_cmd git || return 1
  local repo="$TOR_PT_DIR/.build/lyrebird"
  ensure_repo "$LYREBIRD_REPO_URL" "$LYREBIRD_REF" "$LYREBIRD_COMMIT" "$repo" || return 1
  build_lyrebird_from_directory "$repo"
}

extract_archive_or_copy() {
  local archive="$1"
  local target="$2"
  local dest="$3"
  local tmpdir="$4"

  if [[ -n "$tmpdir" ]]; then
    mkdir -p "$tmpdir"
  fi

  case "$archive" in
    *.zip)
      have_cmd unzip || error "Missing unzip to extract $archive"
      unzip -q "$archive" -d "$tmpdir"
      ;;
    *.tar.gz|*.tgz|*.tar.xz|*.tar.bz2)
      have_cmd tar || error "Missing tar to extract $archive"
      tar -xf "$archive" -C "$tmpdir"
      ;;
    *)
      cp "$archive" "$dest"
      return 0
      ;;
  esac

  local found
  found="$(find "$tmpdir" -type f \( -name "$target" -o -name "${target}.exe" \) | head -n 1)"
  if [[ -z "$found" ]]; then
    error "Could not find $target inside $archive"
  fi
  cp "$found" "$dest"
}

build_i2pd_linux_from_source() {
  if ! i2pd_linux_source_enabled; then
    return 1
  fi

  local command
  for command in git make "${CXX:-c++}"; do
    if ! have_cmd "$command"; then
      warn "Missing $command; cannot build the Linux i2pd compatibility binary."
      return 1
    fi
  done

  local build_root="$I2P_DIR/.build/i2pd"
  if ! ensure_repo "$I2PD_REPO_URL" "$I2PD_REF" "$I2PD_COMMIT" "$build_root"; then
    warn "Failed to materialize pinned i2pd source at $I2PD_COMMIT."
    return 1
  fi

  local jobs="${I2PD_BUILD_JOBS:-}"
  if [[ -z "$jobs" ]]; then
    if have_cmd nproc; then
      jobs="$(nproc)"
    else
      jobs=2
    fi
  fi

  log "Building i2pd $I2PD_REF from pinned source for Linux/$ARCH_LABEL"
  (
    cd "$build_root"
    make clean >/dev/null 2>&1 || true
    # Torrent tunnels are unused by the wallet and require newer Boost libraries.
    make \
      USE_STATIC=yes \
      USE_UPNP=no \
      TORRENTS=no \
      USE_GIT_VERSION=no \
      DEBUG=no \
      CXXFLAGS="-Os -pipe -fstack-protector-strong -D_FORTIFY_SOURCE=2" \
      LDFLAGS="-Wl,-z,relro,-z,now -Wl,--as-needed -Wl,--build-id=none -static-libgcc -static-libstdc++" \
      -j"$jobs"
  ) || {
    warn "Pinned i2pd source build failed."
    return 1
  }

  local dest_name
  case "$ARCH_LABEL" in
    x86_64) dest_name="i2pd-x86_64" ;;
    aarch64) dest_name="i2pd-aarch64" ;;
    *) error "Unsupported Linux architecture for i2pd: $ARCH_LABEL" ;;
  esac

  [[ -x "$build_root/i2pd" ]] || {
    warn "Pinned i2pd source build did not produce an executable."
    return 1
  }
  cp "$build_root/i2pd" "$I2P_DIR/linux/$dest_name"
  if have_cmd strip; then
    strip --strip-unneeded "$I2P_DIR/linux/$dest_name" || \
      warn "Unable to strip $dest_name."
  fi
  chmod +x "$I2P_DIR/linux/$dest_name"
  if ! "$I2P_DIR/linux/$dest_name" --version >/dev/null; then
    warn "The pinned i2pd binary cannot execute on its build host."
    return 1
  fi
}

fetch_i2p() {
  local version="$I2PD_VERSION"
  local base_url="$I2PD_BASE_URL"
  local tmpdir
  tmpdir="$(mktemp -d)"

  mkdir -p "$I2P_DIR/$PLATFORM"

  if [[ "$PLATFORM" == "macos" ]]; then
    local file="i2pd_${version}_osx.tar.gz"
    local url="$base_url/$file"
    local archive="$tmpdir/$file"
    log "Downloading i2pd (macOS): $url"
    download_file "$url" "$archive"
    sha512_check "$archive" "$I2PD_MACOS_SHA512"

    # Extract once, then store as universal (i2pd) or arch-specific (i2pd-x86_64 / i2pd-aarch64).
    local extracted="$tmpdir/i2pd"
    extract_archive_or_copy "$archive" "i2pd" "$extracted" "$tmpdir/unpack"
    chmod +x "$extracted"

    local dest_name="i2pd"
    if have_cmd lipo; then
      local archs
      archs="$(lipo -archs "$extracted" 2>/dev/null || true)"
      case "$archs" in
        *x86_64*arm64*|*arm64*x86_64*) dest_name="i2pd" ;;
        *x86_64*) dest_name="i2pd-x86_64" ;;
        *arm64*) dest_name="i2pd-aarch64" ;;
        *) dest_name="i2pd" ;;
      esac
    else
      # Best-effort default: treat the downloaded tarball as Intel-only.
      dest_name="i2pd-x86_64"
    fi

    # Avoid shipping a mismatched generic i2pd in universal builds.
    if [[ "$dest_name" != "i2pd" ]]; then
      rm -f "$I2P_DIR/macos/i2pd"
    else
      rm -f "$I2P_DIR/macos/i2pd-x86_64" "$I2P_DIR/macos/i2pd-aarch64"
    fi

    cp "$extracted" "$I2P_DIR/macos/$dest_name"
    chmod +x "$I2P_DIR/macos/$dest_name"
    rm -rf "$tmpdir"
    return 0
  fi

  if [[ "$PLATFORM" == "linux" ]]; then
    if build_i2pd_linux_from_source; then
      log "Linux i2pd built from pinned source."
      rm -rf "$tmpdir"
      return 0
    fi
    if i2pd_linux_source_only; then
      error "Pinned Linux i2pd source build is required. Install build-essential, libboost-program-options-dev, libssl-dev, and zlib1g-dev."
    fi

    warn "Falling back to the checksummed upstream Linux i2pd package. Compatibility verification must approve it before release."
    have_cmd ar || error "Missing 'ar' for extracting .deb packages"
    local deb_arch
    local dest_name
    case "$ARCH_LABEL" in
      x86_64) deb_arch="amd64"; dest_name="i2pd-x86_64" ;;
      aarch64) deb_arch="arm64"; dest_name="i2pd-aarch64" ;;
    esac
    local file="i2pd_${version}-1_${deb_arch}.deb"
    local url="$base_url/$file"
    local deb="$tmpdir/$file"
    log "Downloading i2pd (Linux ${deb_arch}): $url"
    download_file "$url" "$deb"
    if [[ "$deb_arch" == "amd64" ]]; then
      sha512_check "$deb" "$I2PD_LINUX_AMD64_SHA512"
    else
      sha512_check "$deb" "$I2PD_LINUX_ARM64_SHA512"
    fi
    (cd "$tmpdir" && ar x "$deb")
    local data_tar
    data_tar="$(find "$tmpdir" -maxdepth 1 -name 'data.tar.*' | head -n 1)"
    [[ -n "$data_tar" ]] || error "Failed to locate data.tar in $deb"
    mkdir -p "$tmpdir/extract"
    tar -xf "$data_tar" -C "$tmpdir/extract"
    local src="$tmpdir/extract/usr/bin/i2pd"
    [[ -f "$src" ]] || error "i2pd not found in $deb"
    cp "$src" "$I2P_DIR/linux/$dest_name"
    chmod +x "$I2P_DIR/linux/$dest_name"
    rm -rf "$tmpdir"
    return 0
  fi
}

fetch_tor_pt() {
  mkdir -p "$TOR_PT_DIR/$PLATFORM"
  if build_tor_pt_from_source; then
    log "Tor pluggable transports built from source."
    return 0
  fi
  if build_tor_pt_via_go_module; then
    log "Tor pluggable transports built via Go module fallback."
    return 0
  fi
  if tor_pt_source_only; then
    error "Tor PT source build requested but failed. Install Go 1.26 or newer and check source availability."
  fi

  have_cmd tar || error "Missing tar to extract Tor Expert Bundle"
  local tmpdir goarch label file url archive checksum
  tmpdir="$(mktemp -d)"
  for goarch in $(pt_go_arches); do
    label="$(go_arch_label "$goarch")"
    file="tor-expert-bundle-$PLATFORM-$label-$TOR_EXPERT_BUNDLE_VERSION.tar.gz"
    url="$TOR_EXPERT_BUNDLE_BASE_URL/$file"
    case "$PLATFORM/$label" in
      linux/x86_64) checksum="$TOR_EXPERT_BUNDLE_LINUX_X86_64_SHA256" ;;
      linux/aarch64) checksum="$TOR_EXPERT_BUNDLE_LINUX_AARCH64_SHA256" ;;
      macos/x86_64) checksum="$TOR_EXPERT_BUNDLE_MACOS_X86_64_SHA256" ;;
      macos/aarch64) checksum="$TOR_EXPERT_BUNDLE_MACOS_AARCH64_SHA256" ;;
      *) error "Unsupported Tor Expert Bundle platform: $PLATFORM/$label" ;;
    esac
    archive="$tmpdir/$file"
    log "Downloading Tor Expert Bundle: $url"
    download_file "$url" "$archive"
    sha256_check "$archive" "$checksum"
    tar -xf "$archive" -C "$tmpdir" tor/pluggable_transports/lyrebird docs/lyrebird.txt
    [[ -f "$tmpdir/tor/pluggable_transports/lyrebird" && -f "$tmpdir/docs/lyrebird.txt" ]] || \
      error "Lyrebird or its license notices are missing from Tor Expert Bundle"
    cp "$tmpdir/tor/pluggable_transports/lyrebird" "$TOR_PT_DIR/$PLATFORM/lyrebird-$label"
    cp "$tmpdir/docs/lyrebird.txt" "$TOR_PT_DIR/$PLATFORM/lyrebird.LICENSE.txt"
    chmod +x "$TOR_PT_DIR/$PLATFORM/lyrebird-$label"
    printf 'version=%s\narchive=%s\nsha256=%s\n' \
      "$TOR_EXPERT_BUNDLE_VERSION" "$url" "$checksum" \
      > "$TOR_PT_DIR/$PLATFORM/lyrebird-$label.SOURCE.txt"
    chmod 644 "$TOR_PT_DIR/$PLATFORM/lyrebird.LICENSE.txt" \
      "$TOR_PT_DIR/$PLATFORM/lyrebird-$label.SOURCE.txt"
  done
  remove_legacy_pt_binaries
  rm -rf "$tmpdir"
}

log "Fetching Tor/I2P assets for $PLATFORM ($ARCH_LABEL)"
fetch_i2p
fetch_tor_pt
log "Tor/I2P assets downloaded."
