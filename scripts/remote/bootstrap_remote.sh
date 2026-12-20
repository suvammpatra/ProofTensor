#!/usr/bin/env bash
# ProofTensor: prepare a remote x86-64 Linux machine and bootstrap the pinned Rattle compiler.
#
# Usage:  bash scripts/remote/bootstrap_remote.sh PHASE...
#
# Phases, in order (`all` runs every one):
#   system     apt packages, plus Bazelisk installed as /usr/local/bin/bazel after a SHA-256 check (uses sudo)
#   fetch      clone upstream Rattle to $RATTLE_ROOT and check out the pinned commit, detached
#   rust       rustup (installer SHA-256 checked) and the pinned nightly with the musl target
#   preflight  check hardware, tools and pin; exits 1 on any FAIL
#   bootstrap  preflight, then upstream's ./bootstrap.sh, recorded by scripts/capture.sh (4 to 6 hours)
#   outside    upstream's own check of the external-module example: `bazel build --nobuild :program`
#   smoke      upstream README's two first commands: prove and run `cat`, and run a crate's tests
#
# Environment: RATTLE_ROOT (default $HOME/prooftensor-work/rattle), EVIDENCE_DIR (see capture.sh).
# Upstream files are never edited. bootstrap.sh writes only to rattle/build/, which upstream's .gitignore lists.
# Run the long phases inside tmux, so that a dropped SSH session doesn't end them.

set -euo pipefail
export LC_ALL=C

project=$(cd "$(dirname "$0")/../.." && pwd)
source "$project/config/upstream.env"
RATTLE_ROOT=${RATTLE_ROOT:-$HOME/prooftensor-work/rattle}
export RATTLE_ROOT
capture=$project/scripts/capture.sh

say() { printf '\n==== %s\n' "$*"; }
die() { echo "error: $*" >&2; exit 1; }

# Puts rustup's tools on PATH if they are installed.
load_cargo_env() { [ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env" || true; }

phase_system() {
  say "system: packages"
  command -v apt-get > /dev/null || die "this phase uses apt-get (Ubuntu 22.04 or 24.04); install the same packages by hand otherwise"
  # gcc: README's requirements and the C toolchain that rules_cc finds. time: peak memory in records.
  # tmux: keeps the bootstrap alive across SSH drops. gawk, diffutils, findutils, coreutils: bootstrap scripts.
  sudo apt-get update
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    build-essential ca-certificates coreutils curl diffutils file findutils gawk git grep procps sed tar time tmux unzip util-linux xz-utils zip

  say "system: Bazelisk $BAZELISK_VERSION as /usr/local/bin/bazel"
  local tmp
  tmp=$(mktemp -d)
  curl -fsSL -o "$tmp/bazelisk" "$BAZELISK_URL"
  echo "$BAZELISK_SHA256  $tmp/bazelisk" | sha256sum --check --strict || die "Bazelisk's SHA-256 does not match config/upstream.env"
  sudo install -m 755 "$tmp/bazelisk" /usr/local/bin/bazel
  rm -rf "$tmp"
  # Bazelisk fetches Bazel lazily, per the .bazelversion of the folder it runs in. Outside one it would
  # fetch the latest Bazel, so nothing is run here.
}

phase_fetch() {
  say "fetch: $RATTLE_REPO_URL at $RATTLE_COMMIT into $RATTLE_ROOT"
  local fresh=""
  if [ ! -d "$RATTLE_ROOT/.git" ]; then
    mkdir -p "$(dirname "$RATTLE_ROOT")"
    # Blobless: full history of commits and trees, file contents fetched on checkout.
    git clone --filter=blob:none --no-checkout "$RATTLE_REPO_URL" "$RATTLE_ROOT"
    fresh=yes
  fi
  git -C "$RATTLE_ROOT" fetch --quiet origin "$RATTLE_COMMIT" || true
  # A --no-checkout clone has an empty index, so `git status` lists every file as deleted. Only an
  # existing checkout can have local changes worth protecting.
  if [ -z "$fresh" ]; then
    [ -z "$(git -C "$RATTLE_ROOT" status --porcelain)" ] || die "$RATTLE_ROOT has local changes; refusing to touch it"
  fi
  git -C "$RATTLE_ROOT" -c advice.detachedHead=false checkout --quiet "$RATTLE_COMMIT"
  [ "$(git -C "$RATTLE_ROOT" rev-parse HEAD)" = "$RATTLE_COMMIT" ] || die "checkout did not reach the pinned commit"
  echo "HEAD: $(git -C "$RATTLE_ROOT" log -1 --format='%H %ci %s')"
}

phase_rust() {
  [ -d "$RATTLE_ROOT/antt" ] || die "run the fetch phase first"
  local file_channel
  file_channel=$(sed -nE 's/^channel *= *"([^"]+)".*/\1/p' "$RATTLE_ROOT/antt/rust-toolchain.toml")
  [ "$file_channel" = "$RUST_CHANNEL" ] || die "antt/rust-toolchain.toml says $file_channel, config/upstream.env says $RUST_CHANNEL"

  load_cargo_env
  if ! command -v rustup > /dev/null; then
    say "rust: rustup"
    local tmp
    tmp=$(mktemp -d)
    curl -fsSL -o "$tmp/rustup-init" https://static.rust-lang.org/rustup/dist/x86_64-unknown-linux-gnu/rustup-init
    curl -fsSL -o "$tmp/rustup-init.sha256" https://static.rust-lang.org/rustup/dist/x86_64-unknown-linux-gnu/rustup-init.sha256
    echo "$(cut -d' ' -f1 "$tmp/rustup-init.sha256")  $tmp/rustup-init" | sha256sum --check --strict || die "rustup-init's SHA-256 does not match"
    chmod +x "$tmp/rustup-init"
    "$tmp/rustup-init" -y --no-modify-path --default-toolchain none --profile minimal
    rm -rf "$tmp"
    load_cargo_env
  fi

  say "rust: $RUST_CHANNEL with $RUST_MUSL_TARGET"
  rustup toolchain install "$RUST_CHANNEL" --profile minimal --component clippy,rustfmt --target "$RUST_MUSL_TARGET"
  # Upstream's own command (rattle/README.md, "Building from source").
  (cd "$RATTLE_ROOT/antt" && rustup target add "$RUST_MUSL_TARGET")
  echo 'Add to your shell profile:  . "$HOME/.cargo/env"'
}

phase_preflight() {
  say "preflight"
  load_cargo_env
  local fail=0 warn=0
  pass() { echo "  PASS  $*"; }
  warn() { echo "  WARN  $*"; warn=$((warn + 1)); }
  bad() { echo "  FAIL  $*"; fail=$((fail + 1)); }
  at_least() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n 1)" = "$2" ]; } # at_least HAVE NEED

  [ "$(uname -m)" = x86_64 ] && pass "x86-64" || bad "architecture is $(uname -m); Rattle supports x86-64 Linux only"
  grep -qw avx2 /proc/cpuinfo && pass "AVX2" || bad "no AVX2 (rattle/README.md requires it)"

  local mem_gib cores disk_gb
  mem_gib=$(awk '/^MemTotal/ { printf "%d", $2 / 1048576 }' /proc/meminfo)
  if [ "$mem_gib" -lt "$MIN_MEM_GIB_FAIL" ]; then bad "memory ${mem_gib} GiB; the bootstrap needs 32 GiB"
  elif [ "$mem_gib" -lt "$MIN_MEM_GIB_WARN" ]; then warn "memory ${mem_gib} GiB, just under 32 GiB"
  else pass "memory ${mem_gib} GiB"; fi
  cores=$(nproc)
  [ "$cores" -ge "$MIN_CORES_WARN" ] && pass "$cores cores" || warn "$cores cores; upstream's 4 to 6 hours is measured on 12"

  mkdir -p "$(dirname "$RATTLE_ROOT")"
  disk_gb=$(df -BG --output=avail "$(dirname "$RATTLE_ROOT")" | tail -n 1 | tr -dc 0-9)
  if [ "$disk_gb" -lt "$MIN_DISK_GB_FAIL" ]; then bad "${disk_gb} GB free"
  elif [ "$disk_gb" -lt "$MIN_DISK_GB_WARN" ]; then warn "${disk_gb} GB free; upstream's full test run needs 100 GB"
  else pass "${disk_gb} GB free"; fi

  at_least "${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]}" 4.4 && pass "bash $BASH_VERSION" || bad "bash $BASH_VERSION; needs 4.4 or later"
  local cu
  cu=$(ls --version | head -n 1 | awk '{ print $NF }')
  at_least "$cu" 8.31 && pass "GNU coreutils $cu" || bad "coreutils $cu; needs 8.31 or later"
  for tool in git curl gcc awk sed find diff sha256sum tar unshare tmux /usr/bin/time; do
    command -v "$tool" > /dev/null && pass "$tool" || bad "$tool missing (system phase)"
  done
  [ "$(id -u)" -ne 0 ] && pass "not root" || warn "running as root; a normal user is recommended for Bazel"

  # Bazel's linux-sandbox needs unprivileged user namespaces, and Ubuntu 24.04 restricts them through
  # AppArmor by default. This is not needed for bootstrap.sh, which doesn't use Bazel. See REMOTE_SETUP.md §6.
  local userns_sysctl
  userns_sysctl=$(sysctl -n kernel.apparmor_restrict_unprivileged_userns 2> /dev/null || echo absent)
  if unshare --user --map-root-user true 2> /dev/null; then
    pass "unprivileged user namespaces work (apparmor_restrict_unprivileged_userns=$userns_sysctl)"
  else
    warn "unprivileged user namespaces are blocked (apparmor_restrict_unprivileged_userns=$userns_sysctl); Bazel's linux-sandbox may fail (REMOTE_SETUP.md §6)"
  fi

  if command -v bazel > /dev/null; then
    [ "$(sha256sum "$(command -v bazel)" | cut -d' ' -f1)" = "$BAZELISK_SHA256" ] && pass "bazel is the pinned Bazelisk" || warn "bazel on PATH is not the pinned Bazelisk"
  else bad "bazel missing (system phase)"; fi

  if command -v rustup > /dev/null; then
    rustup toolchain list | grep -q "^$RUST_CHANNEL" && pass "toolchain $RUST_CHANNEL" || bad "toolchain $RUST_CHANNEL missing (rust phase)"
    rustup target list --installed --toolchain "$RUST_CHANNEL" 2> /dev/null | grep -qx "$RUST_MUSL_TARGET" && pass "target $RUST_MUSL_TARGET" || bad "target $RUST_MUSL_TARGET missing (rust phase)"
    # bootstrap/for-musl.sh links with rust-lld, which the rustc component ships.
    ls "$(rustc "+$RUST_CHANNEL" --print sysroot 2> /dev/null)"/lib/rustlib/*/bin/rust-lld > /dev/null 2>&1 && pass "rust-lld" || bad "rust-lld not found in the $RUST_CHANNEL sysroot"
  else bad "rustup missing (rust phase)"; fi

  if [ -d "$RATTLE_ROOT/.git" ]; then
    [ "$(git -C "$RATTLE_ROOT" rev-parse HEAD)" = "$RATTLE_COMMIT" ] && pass "upstream at pinned commit" || bad "upstream HEAD is not $RATTLE_COMMIT"
    [ -z "$(git -C "$RATTLE_ROOT" status --porcelain)" ] && pass "upstream unmodified" || bad "upstream has local changes: $(git -C "$RATTLE_ROOT" status --porcelain | head -n 3 | tr '\n' ' ')"
    [ -d "$RATTLE_ROOT/x86-model/x86" ] && pass "x86-model present (bootstrap reads its AnTT files)" || bad "x86-model missing"
  else bad "no upstream checkout at $RATTLE_ROOT (fetch phase)"; fi
  [ -f "$RATTLE_ROOT/rattle/build/rattle" ] && echo "  NOTE  build/rattle already exists: $(sha256sum "$RATTLE_ROOT/rattle/build/rattle" | cut -d' ' -f1)"

  echo "preflight: $fail fail, $warn warn"
  [ "$fail" -eq 0 ]
}

phase_bootstrap() {
  phase_preflight || die "preflight failed; not starting a 4 to 6 hour bootstrap"
  [ -n "${TMUX:-}${STY:-}" ] || echo "warning: not inside tmux or screen; a dropped SSH session will end the bootstrap"
  say "bootstrap: rattle/bootstrap.sh (silent for an hour at a time is normal, per upstream)"
  bash "$capture" --kind bootstrap --label rattle-bootstrap --cwd "$RATTLE_ROOT/rattle" -- ./bootstrap.sh
  [ -z "$(git -C "$RATTLE_ROOT" status --porcelain)" ] || die "upstream tree changed during bootstrap"
}

phase_outside() {
  [ -f "$RATTLE_ROOT/rattle/build/rattle" ] || die "no build/rattle; run the bootstrap phase first"
  say "outside: upstream's external-module example"
  bash "$capture" --kind smoke --label upstream-outside-nobuild --cwd "$RATTLE_ROOT/rattle/tests/outside" -- bazel build --nobuild :program
}

phase_smoke() {
  [ -f "$RATTLE_ROOT/rattle/build/rattle" ] || die "no build/rattle; run the bootstrap phase first"
  say "smoke: the first two commands of rattle/README.md (the first build also checks the logic and std, about 5 minutes on 12 cores)"
  # rattle/MODULE.bazel.lock is an upstream file. Bazel's default --lockfile_mode=update could rewrite it,
  # which would modify upstream, so a lock that is out of date fails the run instead.
  bash "$capture" --kind smoke --label upstream-cat --cwd "$RATTLE_ROOT/rattle" -- bash -c 'echo hello | bazel run --lockfile_mode=error //tests/programs/cat'
  bash "$capture" --kind smoke --label upstream-stack-test --cwd "$RATTLE_ROOT/rattle" -- bazel test --lockfile_mode=error //tests/runner/stack:stack_test
}

[ $# -gt 0 ] || { sed -n '2,20p' "$0"; exit 2; }
for phase in "$@"; do
  case $phase in
    all) for p in system fetch rust preflight bootstrap outside smoke; do "phase_$p"; done ;;
    system | fetch | rust | preflight | bootstrap | outside | smoke) "phase_$phase" ;;
    *) die "unknown phase $phase" ;;
  esac
done
