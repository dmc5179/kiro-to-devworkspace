#!/bin/bash
#
# Per-user (non-root) installer for the Kiro IDE desktop app on Linux x64.
#
# Downloads the latest stable build from Kiro's metadata feed (or uses a
# local --tarball), ALWAYS verifies the vendor code-signing signature with
# openssl before touching anything, and installs under ~/.local/share/kiro
# with a launcher symlink in ~/.local/bin. Shell rc files are never edited
# and nothing is ever sourced: if the bin dir is not on PATH, the script
# prints the line to add instead.
#
# Usage: install.sh [--tarball PATH] [--prefix DIR] [--bin-dir DIR]
#                   [--signature FILE] [--certificate FILE]
#                   [--no-desktop] [--dry-run]

set -euo pipefail

readonly META_URL='https://prod.download.desktop.kiro.dev/stable/metadata-linux-x64-stable.json'
readonly SIGNED_BASE='https://prod.download.desktop.kiro.dev/releases/stable/linux-x64/signed'
# Tarball file name -> version, e.g. kiro-ide-1.6.42-stable-linux-x64.tar.gz
readonly TAR_RE='kiro-ide-(.+)-stable-linux-x64\.tar\.gz'
# SHA-256 fingerprint of the Kiro code-signing certificate (Amazon.com, Inc. /
# AWS Kiro, DigiCert Trusted G4 Code Signing CA1; valid 2026-03-27 to 2027-03-26),
# recorded 2026-12-08. The certificate comes from the same host as the tarball,
# so the subject/issuer text checks alone prove nothing; this pin does. When
# Amazon rotates the certificate, check the new one out of band and pass
# --cert-sha256.
readonly DEFAULT_CERT_SHA256='B2:E2:81:97:2F:FC:28:44:FF:B2:E2:E6:1A:2C:D8:53:FA:C0:31:2F:B7:F0:9A:8D:D1:84:1E:E5:86:7D:0C:AD'

prefix="$HOME/.local/share/kiro"
bindir="$HOME/.local/bin"
tarball_arg=''
cert_override=''
sig_override=''
cert_sha256="$DEFAULT_CERT_SHA256"
no_desktop=0
dry_run=0

version=''
tarball=''
cert_path=''
sig_path=''
tmpdir=''
staging=''

info() { printf '==> %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
dir_on_path() { # <dir> -> 0 if <dir> is an entry of $PATH
  case ":$PATH:" in
    *":$1:"*) return 0 ;;
    *) return 1 ;;
  esac
}
fetch() { # fetch <output-file> <url>
  curl -fsSL --retry 3 --retry-delay 2 -o "$1" "$2" || die "download failed: $2"
}
usage() {
  cat <<'EOF'
Usage: install.sh [OPTIONS]

Per-user installer for the Kiro IDE desktop app on Linux x64. Downloads the
latest stable build, verifies its code-signing signature (always), and
installs to $HOME/.local/share/kiro with a launcher in $HOME/.local/bin.
Never edits shell rc files and never needs root.

Options:
  --tarball PATH       Install from this local tarball instead of downloading
                       the latest stable build.
  --prefix DIR         Install directory (default: $HOME/.local/share/kiro).
  --bin-dir DIR        Directory for the kiro symlink (default: $HOME/.local/bin).
  --certificate FILE   Use this code-signing certificate instead of downloading
                       it (for offline installs with --tarball).
  --signature FILE     Use this signature file instead of downloading it.
  --cert-sha256 FP     Expected SHA-256 fingerprint of the signing certificate
                       (AA:BB:... form). Default: the pinned 2026 Kiro certificate.
  --no-desktop         Skip desktop integration (menu entry, kiro:// URL
                       handler, icons).
  --dry-run            Verify the signature and print what would be done,
                       changing nothing.
  -h, --help           Show this help and exit.
EOF
}

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --tarball|--prefix|--bin-dir|--certificate|--signature|--cert-sha256)
        [ $# -ge 2 ] || die "$1 requires an argument"
        local value=$2
        case "$1" in
          --tarball)     tarball_arg=$value ;;
          --prefix)      prefix=$value ;;
          --bin-dir)     bindir=$value ;;
          --certificate) cert_override=$value ;;
          --signature)   sig_override=$value ;;
          --cert-sha256) cert_sha256=$value ;;
        esac
        shift 2
        ;;
      --tarball=*)     tarball_arg=${1#*=}; shift ;;
      --prefix=*)      prefix=${1#*=}; shift ;;
      --bin-dir=*)     bindir=${1#*=}; shift ;;
      --certificate=*) cert_override=${1#*=}; shift ;;
      --signature=*)   sig_override=${1#*=}; shift ;;
      --cert-sha256=*) cert_sha256=${1#*=}; shift ;;
      --no-desktop)    no_desktop=1; shift ;;
      --dry-run)       dry_run=1; shift ;;
      -h|--help)       usage; exit 0 ;;
      *)               die "unknown option: $1 (try --help)" ;;
    esac
  done
  prefix=${prefix%/}
  bindir=${bindir%/}
  [ -n "$prefix" ]   || die "--prefix must not be empty"
  [ -n "$bindir" ]   || die "--bin-dir must not be empty"
  [ "$prefix" != "/" ] || die "--prefix must not be /"
}

require_tools() {
  local cmd
  for cmd in openssl tar mktemp readlink basename dirname; do
    have "$cmd" || die "required command not found: $cmd"
  done
  # curl/jq are only needed when something is downloaded: the metadata feed,
  # the tarball, or the certificate/signature sidecars without overrides.
  if [ -z "$tarball_arg" ] || [ -z "$cert_override" ] || [ -z "$sig_override" ]; then
    for cmd in curl jq; do
      have "$cmd" || die "required command not found: $cmd"
    done
  fi
}

version_from_name() { # <tarball-file-name> -> version, e.g. 1.6.42
  local name=$1
  [[ $name =~ $TAR_RE ]] || return 1
  printf '%s\n' "${BASH_REMATCH[1]}"
}

# Downloads the latest stable tarball plus its certificate and signature
# sidecar files (all three URLs come from the metadata feed) into $tmpdir.
download_latest() {
  info 'Fetching Kiro stable metadata'
  fetch "$tmpdir/metadata.json" "$META_URL"

  local cert_url='' tar_url='' sig_url='' url
  while IFS= read -r url; do
    case "$url" in
      */certificate.pem) cert_url=$url ;;
      */signature.bin)   sig_url=$url ;;
      *.tar.gz)          tar_url=$url ;;
    esac
  done < <(jq -r '.releases[].updateTo.url' "$tmpdir/metadata.json")
  if [ -z "$cert_url" ] || [ -z "$tar_url" ] || [ -z "$sig_url" ]; then
    die "metadata feed did not contain certificate, tarball and signature URLs"
  fi

  version=$(version_from_name "$(basename "$tar_url")") \
    || die "cannot parse version from the metadata feed tarball URL: $tar_url"
  info "Latest stable Kiro: $version"

  fetch "$tmpdir/kiro.tar.gz" "$tar_url"
  tarball=$tmpdir/kiro.tar.gz
  if [ -z "$cert_override" ]; then
    fetch "$tmpdir/certificate.pem" "$cert_url"
    cert_path=$tmpdir/certificate.pem
  fi
  if [ -z "$sig_override" ]; then
    fetch "$tmpdir/signature.bin" "$sig_url"
    sig_path=$tmpdir/signature.bin
  fi
}

# Uses a local tarball; the certificate and signature sidecars are fetched
# from the signed-release directory matching the version in the file name
# unless overridden with --certificate/--signature (offline installs).
use_local_tarball() {
  [ -f "$tarball_arg" ] || die "tarball not found: $tarball_arg"
  tarball=$(readlink -f "$tarball_arg")
  version=$(version_from_name "$(basename "$tarball")") \
    || die "cannot parse version from tarball name '$(basename "$tarball")' (expected kiro-ide-<ver>-stable-linux-x64.tar.gz)"

  local signed_dir="$SIGNED_BASE/$version/tar"
  if [ -z "$cert_override" ]; then
    info "Downloading code-signing certificate for $version"
    fetch "$tmpdir/certificate.pem" "$signed_dir/certificate.pem"
    cert_path=$tmpdir/certificate.pem
  fi
  if [ -z "$sig_override" ]; then
    info "Downloading signature for $version"
    fetch "$tmpdir/signature.bin" "$signed_dir/signature.bin"
    sig_path=$tmpdir/signature.bin
  fi
}

resolve_overrides() {
  if [ -n "$cert_override" ]; then
    [ -f "$cert_override" ] || die "certificate not found: $cert_override"
    cert_path=$(readlink -f "$cert_override")
  fi
  if [ -n "$sig_override" ]; then
    [ -f "$sig_override" ] || die "signature file not found: $sig_override"
    sig_path=$(readlink -f "$sig_override")
  fi
  [ -n "$cert_path" ] || die "internal error: no certificate path"
  [ -n "$sig_path" ]  || die "internal error: no signature path"
}

# Signature verification, always. Aborts on any failure before the install
# prefix is touched in any way.
verify_signature() { # <tarball> <certificate> <signature>
  local tb=$1 cert=$2 sig=$3
  local pub="$tmpdir/pub.pem" subject issuer verify_out

  openssl x509 -in "$cert" -pubkey -noout > "$pub" 2>/dev/null \
    || die "could not extract a public key from $cert"
  local fp
  fp=$(openssl x509 -in "$cert" -noout -fingerprint -sha256 | sed 's/^.*=//') \
    || die "could not read the certificate fingerprint"
  [ "${fp^^}" = "${cert_sha256^^}" ] \
    || die "certificate fingerprint $fp does not match the pinned $cert_sha256 (if Amazon rotated the certificate, verify the new one out of band and pass --cert-sha256)"

  verify_out=$(openssl dgst -sha256 -verify "$pub" -signature "$sig" "$tb" 2>&1) \
    || die "signature verification FAILED for $(basename "$tb"): $verify_out"

  subject=$(openssl x509 -in "$cert" -noout -subject) \
    || die "could not read the certificate subject"
  issuer=$(openssl x509 -in "$cert" -noout -issuer) \
    || die "could not read the certificate issuer"

  case "$subject" in
    *'O=Amazon.com, Inc.'*) : ;;
    *) die "unexpected certificate subject: $subject" ;;
  esac
  case "$subject" in
    *'OU=AWS Kiro'*) : ;;
    *) die "unexpected certificate subject: $subject" ;;
  esac
  case "$issuer" in
    *'DigiCert'*) : ;;
    *) die "unexpected certificate issuer: $issuer" ;;
  esac
  openssl x509 -in "$cert" -checkend 0 >/dev/null 2>&1 \
    || die "the code-signing certificate has expired"

  info "Signature verified: $verify_out"
  info "Certificate: pinned SHA-256 $cert_sha256 (O=Amazon.com, Inc. / OU=AWS Kiro, DigiCert), currently valid"
}

# Installs the extracted tree into $prefix. The tarball is extracted into a
# staging dir next to $prefix (same filesystem, so the swap is a rename) and
# the previous install is kept as $prefix.prev, replacing any older .prev.
# Idempotent: safe to run repeatedly.
install_tree() {
  local parent first_entry
  parent=$(dirname "$prefix")
  mkdir -p "$parent"

  first_entry=$(tar -tzf "$tarball" 2>/dev/null | head -n 1 || true)
  [ -n "$first_entry" ] || die "cannot list tarball contents: $tarball"
  case "$first_entry" in
    */*) : ;;
    *) die "unexpected tarball layout: first entry '$first_entry' is not inside a top-level directory" ;;
  esac

  staging=$(mktemp -d "$parent/.kiro-install.XXXXXX")
  tar -xzf "$tarball" -C "$staging" --strip-components=1
  [ -x "$staging/bin/kiro" ] || die "extracted tree has no executable bin/kiro"

  if [ -e "$prefix" ]; then
    rm -rf "$prefix.prev"
    mv "$prefix" "$prefix.prev"
    info "Previous install kept at $prefix.prev"
  fi
  mv "$staging" "$prefix"
  staging=''
  info "Installed Kiro $version to $prefix"

  mkdir -p "$bindir"
  ln -sfn "$prefix/bin/kiro" "$bindir/kiro"
  info "Launcher: $bindir/kiro -> $prefix/bin/kiro"
}

install_icons() { # <xdg-data-dir>
  local xdg_data=$1
  local src="$prefix/resources/app/resources/linux/code.png"
  local hicolor="$xdg_data/icons/hicolor"
  local dir size
  if [ ! -f "$src" ]; then
    warn "icon not found at $src; skipping hicolor icons"
    return 0
  fi
  if have magick; then
    for size in 32 48 64 128 256 512; do
      dir="$hicolor/${size}x${size}/apps"
      mkdir -p "$dir"
      magick "$src" -resize "${size}x${size}" "$dir/kiro.png" || {
        warn "magick failed to render the ${size}x${size} icon"
        return 0
      }
    done
    info "Installed hicolor icons (32-512) under $hicolor"
  else
    dir="$hicolor/512x512/apps"
    mkdir -p "$dir"
    cp "$src" "$dir/kiro.png"
    info "magick not found; copied a single 512x512 icon to $dir/kiro.png"
  fi
  if have gtk-update-icon-cache; then
    gtk-update-icon-cache -f -t "$hicolor" >/dev/null 2>&1 \
      || warn "gtk-update-icon-cache failed for $hicolor (icons still work)"
  fi
}

# Desktop integration: menu entry, kiro:// URL handler and hicolor icons,
# all with absolute paths. Best-effort: failures here warn, they do not undo
# the install.
install_desktop_integration() {
  local xdg_data desktop_dir
  xdg_data="${XDG_DATA_HOME:-$HOME/.local/share}"
  desktop_dir="$xdg_data/applications"
  mkdir -p "$desktop_dir"

  cat > "$desktop_dir/kiro.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Kiro
Comment=Kiro IDE (agentic IDE from AWS)
Exec="$prefix/bin/kiro" %F
Icon=kiro
Terminal=false
Categories=Development;IDE;
EOF

  cat > "$desktop_dir/kiro-url-handler.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Kiro URL Handler
Comment=Handles kiro:// links
Exec="$prefix/bin/kiro" --open-url %U
Icon=kiro
NoDisplay=true
Terminal=false
MimeType=x-scheme-handler/kiro;
EOF
  info "Wrote $desktop_dir/kiro.desktop and $desktop_dir/kiro-url-handler.desktop"

  if have xdg-mime; then
    # xdg-mime exits 0 without writing anything if the config dir is missing.
    mkdir -p "${XDG_CONFIG_HOME:-$HOME/.config}"
    xdg-mime default kiro-url-handler.desktop x-scheme-handler/kiro >/dev/null 2>&1 \
      || warn "xdg-mime could not register the kiro:// URL handler"
  fi
  if have update-desktop-database; then
    update-desktop-database "$desktop_dir" >/dev/null 2>&1 \
      || warn "update-desktop-database failed for $desktop_dir"
  fi

  install_icons "$xdg_data"
}

print_plan() {
  local xdg_data
  xdg_data="${XDG_DATA_HOME:-$HOME/.local/share}"
  echo "dry-run: signature verified OK; nothing has been changed. Would do:"
  echo "  install  : $tarball -> $prefix"
  if [ -e "$prefix" ]; then
    echo "  previous : move $prefix -> $prefix.prev (replacing any older .prev)"
  fi
  echo "  launcher : symlink $bindir/kiro -> $prefix/bin/kiro"
  if [ "$no_desktop" -eq 0 ]; then
    echo "  desktop  : $xdg_data/applications/kiro.desktop"
    echo "  desktop  : $xdg_data/applications/kiro-url-handler.desktop (kiro:// handler)"
    echo "  icons    : $xdg_data/icons/hicolor/<32,48,64,128,256,512>x<N>/apps/kiro.png"
  fi
  if ! dir_on_path "$bindir"; then
    echo "  PATH     : $bindir is not on PATH; the user would be told to add it"
  fi
}

path_hint() {
  # Never edit rc files, never source anything: print one line instead.
  if ! dir_on_path "$bindir"; then
    # shellcheck disable=SC2016  # the user should copy the literal $PATH
    printf 'Add %s to your PATH, e.g.: export PATH="%s:$PATH"\n' "$bindir" "$bindir"
  fi
}

main() {
  parse_args "$@"
  require_tools

  tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/kiro-install.XXXXXX")
  trap 'rm -rf "$tmpdir" "${staging:-}"' EXIT

  if [ -n "$tarball_arg" ]; then
    use_local_tarball
  else
    download_latest
  fi
  resolve_overrides

  verify_signature "$tarball" "$cert_path" "$sig_path"

  if [ "$dry_run" -eq 1 ]; then
    print_plan
    return 0
  fi

  install_tree
  if [ "$no_desktop" -eq 0 ]; then
    install_desktop_integration
  fi
  path_hint
  info "Done. Start Kiro with: $bindir/kiro"
}

main "$@"
