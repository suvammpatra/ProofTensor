#!/usr/bin/env bash
# ProofTensor: checks the repository's structure, scripts and documentation before a handoff.
#
# Usage: bash scripts/verify_handoff.sh
#
# It reads files only. It runs no Git command and builds nothing. Exit 0 means no FAIL.
# Run it on the laptop before copying, and again on the remote machine after copying.

set -uo pipefail
export LC_ALL=C.UTF-8 2> /dev/null || export LC_ALL=C

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 2
fail=0
pass() { echo "  PASS  $*"; }
bad() { echo "  FAIL  $*"; fail=$((fail + 1)); }
note() { echo "  NOTE  $*"; }

echo "== Structure"
for f in README.md .gitignore .gitattributes config/upstream.env \
  scripts/capture.sh scripts/check_policy.sh scripts/verify_handoff.sh scripts/remote/bootstrap_remote.sh \
  docs/STAGE0_REPOSITORY_FINDINGS.md docs/REMOTE_SETUP.md docs/EVIDENCE_CAPTURE.md docs/DECISIONS.md evidence/README.md; do
  [ -f "$f" ] && pass "$f" || bad "$f missing"
done
# Upstream must stay outside this repository.
[ ! -e rattle ] && [ ! -e antt ] && [ ! -e x86-model ] && pass "no upstream checkout inside the project" || bad "an upstream folder is inside the project"
# The project must not contain code ahead of the milestone (D7).
found=$(find . \( -path ./evidence -o -name 'bazel-*' -o -path ./.git \) -prune -o -type f \( -name '*.rt' -o -name '*.antt' -o -name 'BUILD.bazel' -o -name 'MODULE.bazel' \) -print)
[ -z "$found" ] && pass "no Rattle, AnTT or Bazel sources yet (milestone D7)" || note "Rattle/AnTT/Bazel sources present: $found"
[ -d .git ] && note ".git exists (not inspected: this script runs no Git command)" || note "no .git folder yet"

echo "== Text files"
mapfile -d '' texts < <(find . \( -path ./.git -o -name 'bazel-*' \) -prune -o -type f -print0)
crlf=0 bom=0
for f in "${texts[@]}"; do
  grep -Iq . "$f" 2> /dev/null || continue # binary or empty
  if grep -q $'\r' "$f"; then bad "CR line endings: $f"; crlf=1; fi
  if [ "$(head -c 3 "$f" | od -An -tx1 | tr -d ' \n')" = efbbbf ]; then bad "UTF-8 BOM: $f"; bom=1; fi
done
[ $crlf -eq 0 ] && pass "LF line endings in all ${#texts[@]} files"
[ $bom -eq 0 ] && pass "no UTF-8 BOM"

echo "== Scripts"
for f in scripts/*.sh scripts/remote/*.sh; do
  [ "$(head -n 1 "$f")" = "#!/usr/bin/env bash" ] || bad "$f: no bash shebang"
  bash -n "$f" && pass "syntax: $f" || bad "syntax: $f"
done
if bash scripts/check_policy.sh "$root" > /tmp/prooftensor-policy.$$ 2>&1; then pass "$(tail -n 1 /tmp/prooftensor-policy.$$)"; else bad "policy:"; cat /tmp/prooftensor-policy.$$; fi
rm -f /tmp/prooftensor-policy.$$

echo "== Pins (config/upstream.env)"
(
  set -e
  source config/upstream.env
  ok=0
  [[ $RATTLE_COMMIT =~ ^[0-9a-f]{40}$ ]] || { echo "  FAIL  RATTLE_COMMIT is not a full SHA-1"; ok=1; }
  [[ $BAZELISK_SHA256 =~ ^[0-9a-f]{64}$ ]] || { echo "  FAIL  BAZELISK_SHA256 is not a SHA-256"; ok=1; }
  [[ $BAZELISK_URL == *"/$BAZELISK_VERSION/"* ]] || { echo "  FAIL  BAZELISK_URL does not name $BAZELISK_VERSION"; ok=1; }
  [[ $RUST_CHANNEL =~ ^nightly-[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || { echo "  FAIL  RUST_CHANNEL looks wrong"; ok=1; }
  [[ $BAZEL_VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "  FAIL  BAZEL_VERSION looks wrong"; ok=1; }
  for v in MIN_MEM_GIB_FAIL MIN_MEM_GIB_WARN MIN_CORES_WARN MIN_DISK_GB_FAIL MIN_DISK_GB_WARN; do
    [[ ${!v} =~ ^[0-9]+$ ]] || { echo "  FAIL  $v is not a number"; ok=1; }
  done
  [ $ok -eq 0 ] && echo "  PASS  pins well-formed: rattle ${RATTLE_COMMIT:0:12}, $RUST_CHANNEL, bazel $BAZEL_VERSION, bazelisk $BAZELISK_VERSION"
  exit $ok
) || fail=$((fail + 1))
# The commit in the docs must be the pinned one.
source config/upstream.env
before=$fail
for d in README.md docs/*.md; do
  while read -r sha; do
    [ "$sha" = "$RATTLE_COMMIT" ] || bad "$d names commit $sha, not the pin"
  done < <(grep -oE '\b[0-9a-f]{40}\b' "$d" | sort -u)
done
[ $fail -eq $before ] && pass "every full commit hash in the docs is the pin"

echo "== Documentation links"
links=0 before=$fail
for d in README.md docs/*.md evidence/README.md; do
  dir=$(dirname "$d")
  while read -r target; do
    target=${target%%#*}
    [ -z "$target" ] && continue
    links=$((links + 1))
    [ -e "$dir/$target" ] || bad "$d links to missing $target"
  done < <(grep -oE '\]\([^)]+\)' "$d" | sed -E 's/^\]\((.*)\)$/\1/' | grep -vE '^(https?:|mailto:)')
done
[ $fail -eq $before ] && pass "all $links relative links resolve"

echo "== Evidence"
records=$(find evidence -mindepth 2 -maxdepth 2 -type d -path 'evidence/runs/*' 2> /dev/null | wc -l)
if [ "$records" -eq 0 ]; then note "no run records yet"; else
  for r in evidence/runs/*/; do
    for f in command.txt environment.txt upstream.txt output.log exit_code result.txt; do
      [ -f "$r$f" ] || bad "$r is missing $f"
    done
  done
  pass "$records run records, each complete"
fi

echo
echo "verify_handoff: $fail fail"
[ $fail -eq 0 ]
