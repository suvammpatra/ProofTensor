#!/usr/bin/env bash
# ProofTensor evidence capture. Runs one command and keeps an auditable record of it.
#
# Usage:
#   capture.sh --kind KIND --label LABEL [--cwd DIR] [--fresh] [--collect PATH]... -- COMMAND [ARGS...]
#
# KIND decides how the exit status is classified. The classification comes from the exit status alone,
# never from what the output says:
#   bootstrap  rattle/bootstrap.sh
#   smoke      an upstream example program or test, run to validate the toolchain
#   dev        `bazel run //PKG:NAME.dev`: lists open goals and gives NO verdict, whatever its exit status
#   verdict    `bazel build //PKG:NAME`: the proof verdict. Also runs scripts/check_policy.sh first.
#   test       `bazel test ...`: test success only
#   antt       standalone `antt check`: 0 accepted, 1 refused, 2 wrong call, 3 limit met
#   other      anything else
#
# --fresh      (verdict and test only) run `bazel clean` first, so the log shows the proofs being checked
#              rather than Bazel reusing a result that is already up to date
# --collect    a file to copy into the record after a successful run, relative to --cwd
#              (for example bazel-bin/dot/dot.verdict.axioms). Never collected after a failure,
#              since upstream says a failed build can leave a stale verdict behind.
#
# Environment:
#   EVIDENCE_DIR  where records go (default: PROJECT/evidence/runs)
#   RATTLE_ROOT   the pinned upstream checkout (default: $HOME/prooftensor-work/rattle)
#
# Each record is a folder EVIDENCE_DIR/<UTC time>_<kind>_<label>/ holding:
#   command.txt      working folder and exact argv
#   environment.txt  machine, OS and tool versions
#   upstream.txt     upstream commit against the pin, and `git status` (must be empty), both before and after the run
#   project.sha256   SHA-256 of every project source file at the time of the run
#   policy.txt       (verdict only) output of check_policy.sh
#   clean.log        (with --fresh) output of `bazel clean`
#   output.log       the command's stdout and stderr, combined and unedited
#   resources.txt    /usr/bin/time -v: wall time, peak memory
#   exit_code        the command's own exit status
#   result.txt       the classification and its inputs
#   collected/       files from --collect
# It also appends a line to EVIDENCE_DIR/../INDEX.tsv.
# The exit status of capture.sh is the command's.

set -euo pipefail
export LC_ALL=C

project=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=../config/upstream.env
source "$project/config/upstream.env"

kind="" label="" cwd=$PWD fresh="" collect=()
while [ $# -gt 0 ]; do
  case $1 in
    --kind) kind=$2; shift 2 ;;
    --label) label=$2; shift 2 ;;
    --cwd) cwd=$(cd "$2" && pwd); shift 2 ;;
    --fresh) fresh=yes; shift ;;
    --collect) collect+=("$2"); shift 2 ;;
    --) shift; break ;;
    *) echo "capture.sh: unknown option $1" >&2; exit 2 ;;
  esac
done
case $kind in bootstrap | smoke | dev | verdict | test | antt | other) ;; *) echo "capture.sh: --kind is required: bootstrap, smoke, dev, verdict, test, antt or other" >&2; exit 2 ;; esac
[[ $label =~ ^[A-Za-z0-9._-]+$ ]] || { echo "capture.sh: --label is required, made of letters, digits, '.', '_' or '-'" >&2; exit 2; }
[ $# -gt 0 ] || { echo "capture.sh: no command after --" >&2; exit 2; }
[ -z "$fresh" ] || [ "$kind" = verdict ] || [ "$kind" = test ] || { echo "capture.sh: --fresh is for verdict and test runs" >&2; exit 2; }
# Only a real `bazel build` can be classified as a proof verdict, and only `bazel test` as a test result.
# A verdict run takes no flags: `--output_groups=code` builds without proofs (rattle/README.md), `--nobuild`
# runs nothing, and a `.dev` target is only a script. Options belong in the project's .bazelrc, which
# check_policy.sh scans.
if [ "$kind" = verdict ]; then
  [ "$1" = bazel ] && [ "${2:-}" = build ] && [ $# -ge 3 ] || { echo "capture.sh: a verdict run must be 'bazel build //PKG:TARGET...'" >&2; exit 2; }
  for word in "${@:3}"; do
    [[ $word =~ ^//[A-Za-z0-9_/.-]*(:[A-Za-z0-9_.-]+)?$ && $word != *.dev ]] ||
      { echo "capture.sh: '$word' is not allowed in a verdict run: give only //labels, no flags and no .dev targets" >&2; exit 2; }
  done
fi
[ "$kind" != test ] || { [ "$1" = bazel ] && [ "${2:-}" = test ]; } || { echo "capture.sh: a test run must be 'bazel test TARGET...'" >&2; exit 2; }

rattle_root=${RATTLE_ROOT:-$HOME/prooftensor-work/rattle}
evidence=${EVIDENCE_DIR:-$project/evidence/runs}
started=$(date -u +%Y-%m-%dT%H:%M:%SZ)
run=$evidence/$(date -u -d "$started" +%Y%m%dT%H%M%SZ)_${kind}_${label}
mkdir -p "$evidence"
mkdir "$run" || { echo "capture.sh: $run already exists; records are never merged or overwritten" >&2; exit 2; }
echo "capture: recording into $run"

# ---- What is run, and where
{
  echo "cwd: $cwd"
  printf 'argv:'; printf ' %q' "$@"; echo
  echo "kind: $kind"
  echo "fresh: ${fresh:-no}"
} > "$run/command.txt"

# ---- The machine and tools
try() { command -v "$1" > /dev/null || { echo unavailable; return; }; "$@" 2>&1 | head -n 1 || true; }
{
  echo "captured_at: $started"
  echo "kernel: $(uname -srmo)"
  echo "os: $( (. /etc/os-release && echo "$PRETTY_NAME") 2>/dev/null || echo unknown)"
  echo "cpu: $(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2- | sed 's/^ *//')"
  echo "cores: $(nproc)"
  echo "avx2: $(grep -qw avx2 /proc/cpuinfo && echo yes || echo NO)"
  echo "mem_total_kib: $(awk '/^MemTotal/ { print $2 }' /proc/meminfo)"
  echo "mem_available_kib: $(awk '/^MemAvailable/ { print $2 }' /proc/meminfo)"
  echo "disk_free_at_cwd: $(df -h --output=avail "$cwd" | tail -n 1 | tr -d ' ')"
  echo "bash: $(try bash --version)"
  echo "coreutils: $(try ls --version)"
  echo "gcc: $(try gcc --version)"
  echo "git: $(try git --version)"
  echo "rustup: $(command -v rustup > /dev/null && try rustup --version || echo unavailable)"
  echo "rustc_pinned: $(command -v rustup > /dev/null && try rustc "+$RUST_CHANNEL" --version || echo unavailable)"
  echo "bazel: $(command -v bazel > /dev/null && (cd "$cwd" && try bazel --version) || echo unavailable)"
  echo "rattle_compiler: $( [ -f "$rattle_root/rattle/build/rattle" ] && sha256sum "$rattle_root/rattle/build/rattle" | cut -d' ' -f1 || echo absent)"
} > "$run/environment.txt"

# ---- Upstream: pinned and unmodified? Checked before the run and again after it.
# check_upstream WHEN: appends a section to upstream.txt and sets $checked_state.
check_upstream() {
  local head changes
  checked_state=ABSENT
  {
    echo "[$1]"
    if git -C "$rattle_root" rev-parse --git-dir > /dev/null 2>&1; then
      head=$(git -C "$rattle_root" rev-parse HEAD)
      echo "head_commit: $head"
      # Untracked files count as changes too. build/ and bazel-* are in upstream's .gitignore.
      changes=$(git -C "$rattle_root" status --porcelain)
      if [ "$head" != "$RATTLE_COMMIT" ]; then checked_state=OFF-PIN
      elif [ -n "$changes" ]; then checked_state=MODIFIED
      else checked_state=PINNED-CLEAN; fi
      echo "state: $checked_state"
      echo "git_status_porcelain:"
      echo "${changes:-  (empty)}"
    else
      echo "state: ABSENT (no git checkout there)"
    fi
  } >> "$run/upstream.txt"
}
printf 'rattle_root: %s\npinned_commit: %s\n' "$rattle_root" "$RATTLE_COMMIT" > "$run/upstream.txt"
check_upstream before
upstream_state=$checked_state

# ---- Project sources at the time of the run
(cd "$project" && find . \( -path ./evidence -o -name 'bazel-*' -o -path ./.git \) -prune -o -type f -print0 |
  sort -z | xargs -0 -r sha256sum) > "$run/project.sha256"

# ---- Policy (verdict runs)
policy=n/a
if [ "$kind" = verdict ]; then
  if bash "$project/scripts/check_policy.sh" "$project" -- "$@" > "$run/policy.txt" 2>&1; then policy=CLEAN; else policy=VIOLATION; fi
fi

# ---- Fresh: discard Bazel's cached results first
if [ "$fresh" ]; then
  set +e
  (cd "$cwd" && bazel clean) > "$run/clean.log" 2>&1
  echo $? > "$run/clean_exit_code"
  set -e
fi

# ---- The run itself. Output is kept as it is: no filtering, no timestamps added.
set +e
if [ -x /usr/bin/time ]; then
  (cd "$cwd" && /usr/bin/time -v -o "$run/resources.txt" "$@") 2>&1 | tee "$run/output.log"
else
  echo "/usr/bin/time not installed: no resource figures" > "$run/resources.txt"
  (cd "$cwd" && "$@") 2>&1 | tee "$run/output.log"
fi
status=${PIPESTATUS[0]}
set -e
finished=$(date -u +%Y-%m-%dT%H:%M:%SZ)
echo "$status" > "$run/exit_code"
check_upstream after
upstream_after=$checked_state

# ---- Files to keep, only from a successful run
if [ ${#collect[@]} -gt 0 ]; then
  mkdir -p "$run/collected"
  for path in "${collect[@]}"; do
    if [ "$status" -ne 0 ]; then echo "$path: not collected, since the run failed" >> "$run/collected/MISSING.txt"
    elif [ -f "$cwd/$path" ]; then cp -L "$cwd/$path" "$run/collected/"; sha256sum "$cwd/$path" >> "$run/collected/SHA256SUMS"
    else echo "$path: not found" >> "$run/collected/MISSING.txt"; fi
  done
fi

# ---- Classification, from the exit status only
case $kind in
  bootstrap) [ "$status" -eq 0 ] && verdict="BOOTSTRAP COMPLETED (build/rattle produced; no theorem covers this binary)" || verdict="BOOTSTRAP FAILED" ;;
  smoke) [ "$status" -eq 0 ] && verdict="UPSTREAM SMOKE PASSED" || verdict="UPSTREAM SMOKE FAILED" ;;
  dev) verdict="NO VERDICT (.dev run lists goals only; exit $status)" ;;
  test) [ "$status" -eq 0 ] && verdict="TESTS PASSED (test result, not a proof claim)" || verdict="TESTS FAILED" ;;
  antt) case $status in 0) verdict="ANTT ACCEPTED (standalone check)" ;; 1) verdict="ANTT REFUSED" ;; 2) verdict="ANTT WRONG CALL" ;; 3) verdict="ANTT LIMIT MET (says nothing against the text)" ;; *) verdict="ANTT EXIT $status" ;; esac ;;
  verdict)
    if [ "$policy" != CLEAN ]; then verdict="NOT A VERIFICATION RESULT (policy violation; see policy.txt)"
    elif [ "$upstream_state" != PINNED-CLEAN ]; then verdict="NOT A VERIFICATION RESULT (upstream is $upstream_state)"
    elif [ "$status" -eq 0 ]; then verdict="PROOFS CHECKED (bazel build exited 0)"
    else verdict="NOT VERIFIED (bazel build exited $status)"; fi ;;
  other) verdict="EXIT $status" ;;
esac
# A toolchain or proof result counts only if upstream was pinned and unmodified both before and after the run.
case $kind in
  bootstrap | smoke | test | verdict)
    if [ "$status" -eq 0 ] && { [ "$upstream_state" != PINNED-CLEAN ] || [ "$upstream_after" != PINNED-CLEAN ]; }; then
      verdict="NOT VALID (exit 0, but upstream was $upstream_state before and $upstream_after after; see upstream.txt)"
    fi ;;
esac
{
  echo "kind: $kind"
  echo "label: $label"
  echo "started: $started"
  echo "finished: $finished"
  echo "exit_code: $status"
  echo "upstream_before: $upstream_state"
  echo "upstream_after: $upstream_after"
  echo "policy: $policy"
  echo "result: $verdict"
} > "$run/result.txt"

index=$(dirname "$evidence")/INDEX.tsv
[ -f "$index" ] || printf 'started\tkind\tlabel\texit\tupstream_before\tupstream_after\tpolicy\tresult\trecord\n' > "$index"
printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$started" "$kind" "$label" "$status" "$upstream_state" "$upstream_after" "$policy" "$verdict" "${run#"$project"/}" >> "$index"

echo "capture: $verdict"
echo "capture: record in $run"
exit "$status"
