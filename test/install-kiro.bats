#!/usr/bin/env bats
#
# Tests for kiro-ide-install/install.sh: the per-user Kiro IDE installer.
#
# Runs the real 1.6.42 tarball (kiro-ide-install/*.tar.gz, gitignored) through
# the script with HOME, XDG_DATA_HOME, --prefix and --bin-dir all redirected
# into per-test temporary directories, so nothing in the real $HOME is
# touched. The certificate and signature are downloaded once in setup_file
# (network is available) and passed with --certificate/--signature, so these
# tests exercise the same verification path as a download run without
# re-downloading the 434 MB tarball.

REAL_TARBALL="$BATS_TEST_DIRNAME/../kiro-ide-install/kiro-ide-1.6.42-stable-linux-x64.tar.gz"
SCRIPT="$BATS_TEST_DIRNAME/../kiro-ide-install/install.sh"

setup_file() {
  local base="https://prod.download.desktop.kiro.dev/releases/stable/linux-x64/signed/1.6.42/tar"
  curl -fsSL "$base/certificate.pem" -o "$BATS_FILE_TMPDIR/certificate.pem"
  curl -fsSL "$base/signature.bin" -o "$BATS_FILE_TMPDIR/signature.bin"
}

setup() {
  TEST_HOME="$BATS_TEST_TMPDIR/home"
  XDG_DATA="$TEST_HOME/.local/share"
  PREFIX="$BATS_TEST_TMPDIR/kiro"
  BINDIR="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$TEST_HOME"
  export HOME="$TEST_HOME"
  export XDG_DATA_HOME="$XDG_DATA"
  # Keep xdg-mime and friends inside the fake HOME even if the ambient
  # session exports one.
  unset XDG_CONFIG_HOME
}

run_install() { # [extra script args...]
  run "$SCRIPT" \
    --tarball "$REAL_TARBALL" \
    --certificate "$BATS_FILE_TMPDIR/certificate.pem" \
    --signature "$BATS_FILE_TMPDIR/signature.bin" \
    --prefix "$PREFIX" \
    --bin-dir "$BINDIR" \
    "$@"
}

@test "install succeeds and \$bindir/kiro resolves to an executable" {
  run_install
  [ "$status" -eq 0 ]
  [ -x "$BINDIR/kiro" ]
  [ "$(readlink "$BINDIR/kiro")" = "$PREFIX/bin/kiro" ]
  [ -x "$PREFIX/bin/kiro" ]
  [ -f "$PREFIX/resources/app/resources/linux/code.png" ]
  [ -f "$XDG_DATA/applications/kiro.desktop" ]
  [ -f "$XDG_DATA/applications/kiro-url-handler.desktop" ]
}

@test "second run succeeds and is idempotent: one symlink, one kiro.desktop, .prev kept" {
  run_install
  [ "$status" -eq 0 ]
  run_install
  [ "$status" -eq 0 ]
  [ "$(find "$BINDIR" -maxdepth 1 -name kiro | wc -l)" -eq 1 ]
  [ -L "$BINDIR/kiro" ]
  [ "$(find "$XDG_DATA/applications" -maxdepth 1 -name kiro.desktop | wc -l)" -eq 1 ]
  [ -f "$XDG_DATA/applications/kiro-url-handler.desktop" ]
  [ -d "$PREFIX.prev" ]
  [ -x "$PREFIX.prev/bin/kiro" ]
  [ -x "$PREFIX/bin/kiro" ]
}

@test "corrupted tarball fails verification and leaves the prefix untouched" {
  CORRUPT="$BATS_TEST_TMPDIR/kiro-ide-1.6.42-stable-linux-x64.tar.gz"
  cp "$REAL_TARBALL" "$CORRUPT"
  printf 'x' >> "$CORRUPT"
  run "$SCRIPT" \
    --tarball "$CORRUPT" \
    --certificate "$BATS_FILE_TMPDIR/certificate.pem" \
    --signature "$BATS_FILE_TMPDIR/signature.bin" \
    --prefix "$PREFIX" \
    --bin-dir "$BINDIR"
  [ "$status" -ne 0 ]
  [[ "$output" == *"signature verification FAILED"* ]]
  [ ! -e "$PREFIX" ]
  [ ! -e "$BINDIR/kiro" ]
}

@test "no file under the fake HOME contains the literal \$HOME" {
  run_install
  [ "$status" -eq 0 ]
  ! grep -rIqF '$HOME' "$TEST_HOME"
}

@test "fake HOME has no .bashrc written" {
  run_install
  [ "$status" -eq 0 ]
  [ ! -e "$TEST_HOME/.bashrc" ]
}

@test "a look-alike certificate (Amazon subject, DigiCert-named issuer) is rejected by the pin" {
  local d="$BATS_TEST_TMPDIR/spoof"
  mkdir -p "$d"
  # Fake "DigiCert" CA, then a leaf with the real subject text, signed by it.
  openssl req -x509 -newkey rsa:2048 -nodes -days 30 -keyout "$d/ca.key" -out "$d/ca.pem" \
    -subj "/O=DigiCert, Inc./CN=DigiCert Trusted G4 Code Signing RSA4096 SHA384 2021 CA1" 2>/dev/null
  openssl req -newkey rsa:2048 -nodes -keyout "$d/leaf.key" -out "$d/leaf.csr" \
    -subj "/O=Amazon.com, Inc./OU=AWS Kiro/CN=Amazon.com, Inc." 2>/dev/null
  openssl x509 -req -in "$d/leaf.csr" -CA "$d/ca.pem" -CAkey "$d/ca.key" -CAcreateserial \
    -days 30 -out "$d/leaf.pem" 2>/dev/null
  # A small "tarball" with the expected name, validly signed by the fake leaf.
  local tb="$d/kiro-ide-1.6.42-stable-linux-x64.tar.gz"
  tar -czf "$tb" -C "$d" ca.pem
  openssl dgst -sha256 -sign "$d/leaf.key" -out "$d/sig.bin" "$tb"
  run "$SCRIPT" --tarball "$tb" --certificate "$d/leaf.pem" --signature "$d/sig.bin" \
    --prefix "$PREFIX" --bin-dir "$BINDIR" --no-desktop
  [ "$status" -ne 0 ]
  [[ "$output" == *"does not match the pinned"* ]]
  [ ! -e "$PREFIX" ]
}
