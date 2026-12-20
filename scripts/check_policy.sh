#!/usr/bin/env bash
# ProofTensor verification policy check.
#
# Usage: check_policy.sh [PROJECT_ROOT] [-- COMMAND ARGS...]
#
# Fails (exit 1) if the project or the given command could produce a build that skips or weakens proof checking:
#   - Bazel files:  proved = False, unproved = [...], unproved_tests = [...], axioms = [...]
#   - AnTT files:   an `axiom` declaration, or an import from Prim.Axiom
#   - Command:      --unproved, or --define checked=take (copies trusted, pre-packed proof results)
#   - .bazelrc and Bazel files also: --output_groups (rattle/README.md builds "code" without proofs),
#                   --nobuild, --build=false, --check_up_to_date (none of these runs the proof actions)
# Comments are ignored. It prints every hit with its file and line, and prints POLICY: CLEAN when there are none.
# It doesn't look for `?` holes: a build with a hole fails anyway, and .dev runs need them.

set -euo pipefail
export LC_ALL=C

root=${1:-$(cd "$(dirname "$0")/.." && pwd)}
[ "${1:-}" ] && shift || true
[ "${1:-}" = -- ] && shift || true

violations=0
report() { echo "POLICY VIOLATION: $*"; violations=$((violations + 1)); }

# The project's own sources only. Evidence, docs and Bazel's output links are excluded.
mapfile -d '' bazel_files < <(find "$root" \( -path "$root/evidence" -o -path "$root/docs" -o -name 'bazel-*' \) -prune -o \
  -type f \( -name 'BUILD' -o -name 'BUILD.bazel' -o -name '*.bzl' -o -name 'MODULE.bazel' -o -name '.bazelrc' -o -name '*.bazelrc' \) -print0)
mapfile -d '' antt_files < <(find "$root" \( -path "$root/evidence" -o -path "$root/docs" -o -name 'bazel-*' \) -prune -o \
  -type f -name '*.antt' -print0)

for f in "${bazel_files[@]}"; do
  # Strip `#` comments, then report each hit with its line number.
  while IFS= read -r hit; do
    report "${f#"$root"/}:$hit"
  done < <(sed 's/#.*$//' "$f" | grep -nE '\bproved[[:space:]]*=[[:space:]]*False\b|\bunproved(_tests)?[[:space:]]*=|\baxioms[[:space:]]*=|--unproved\b|checked=take|--output_groups|--nobuild|--build=(false|no|0)\b|--check_up_to_date' || true)
done

for f in "${antt_files[@]}"; do
  while IFS= read -r hit; do
    report "${f#"$root"/}:$hit"
  done < <(sed 's/--.*$//' "$f" | grep -nE '^[[:space:]]*((pub|abbrev|unfoldable)[[:space:]]+)*axiom\b|\bPrim\.Axiom\b' || true)
done

for word in "$@"; do
  case $word in
    --unproved | *checked=take* | --output_groups* | --nobuild | --build=* | --check_up_to_date) report "command uses '$word'" ;;
  esac
done

if [ "$violations" -eq 0 ]; then
  echo "POLICY: CLEAN (${#bazel_files[@]} Bazel files, ${#antt_files[@]} AnTT files scanned)"
else
  echo "POLICY: $violations violation(s)"
  exit 1
fi
