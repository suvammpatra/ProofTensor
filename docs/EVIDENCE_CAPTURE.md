# How build, test and proof results are captured

Status: **mechanism in place and tested locally; no Rattle result has been captured yet.**

The rule for this project: a claim of compiling, testing or proving is made only with a record of an actual run behind it. [`scripts/capture.sh`](../scripts/capture.sh) makes those records. [`scripts/check_policy.sh`](../scripts/check_policy.sh) refuses builds that could skip or weaken proof checking.

## 1. Three kinds of success, kept apart

| Claim | The only evidence that counts | Does not count |
|---|---|---|
| **Compiler success**: the toolchain works | `kind=bootstrap` with exit 0, then the `kind=smoke` records of upstream's own examples with exit 0 | Anything printed during the run |
| **Test success**: tests pass | `kind=test`: `bazel test …`, exit 0 | A test run says nothing about contracts |
| **Proof success**: every proof checked | `kind=verdict`: `bazel build //PKG:TARGET`, exit 0, with policy `CLEAN` and upstream `PINNED-CLEAN` | A `.dev` run, of any exit status. `rattle build --unproved`. A `NAME.verdict` file that exists after a failed build (upstream warns these can be stale). |

For a crate with proofs, Rattle has no compile-only step that we may use. `bazel build` compiles and proves together, and fails unless every proof checks (`rattle/docs/GUIDE.md`, "Setting up a crate"). The ways to compile without proofs (`proved = False`, `rattle build --unproved`, `--output_groups=code`) are exactly what the policy forbids. So for ProofTensor code, compiler success and proof success arrive as one verdict record, and the distinction matters for the toolchain stage and for tests.

## 2. How one run is recorded

```sh
bash scripts/capture.sh --kind KIND --label LABEL [--cwd DIR] [--fresh] [--collect PATH]... -- COMMAND...
```

Each run gets a new folder, `evidence/runs/<UTC time>_<kind>_<label>/`. An existing folder is never reused or overwritten:

| File | Contents |
|---|---|
| `command.txt` | Working folder and exact argv |
| `environment.txt` | Kernel, OS, CPU, cores, AVX2, memory, disk, and the versions of Bash, coreutils, gcc, git, rustup, the pinned rustc and Bazel. Also the SHA-256 of `build/rattle`. |
| `upstream.txt` | Upstream HEAD against the pin, and the full `git status --porcelain`, untracked files included, in a `[before]` and an `[after]` section. Each state is `PINNED-CLEAN`, `MODIFIED`, `OFF-PIN` or `ABSENT`. |
| `project.sha256` | SHA-256 of every project file at the time of the run, so a record names the exact sources it checked |
| `policy.txt` | Verdict runs only: the output of `check_policy.sh` |
| `clean.log`, `clean_exit_code` | With `--fresh`: `bazel clean` before the run |
| `output.log` | The command's stdout and stderr, **combined, unedited and unfiltered**. Proof-checker messages are kept exactly as printed. |
| `resources.txt` | `/usr/bin/time -v`: wall time and peak memory |
| `exit_code` | The command's own exit status, taken from `PIPESTATUS`, so `tee` can't mask it |
| `result.txt` | The classification and what it was derived from |
| `collected/` | With `--collect`, files such as `bazel-bin/dot/dot.verdict.axioms`, with their SHA-256. Copied only after exit 0. |

Each run also appends one line to `evidence/INDEX.tsv`. `capture.sh` exits with the command's own status.

## 3. Classification

The classification comes **only from the exit status**, never from searching the output for words like "success".

| Kind | Exit 0 | Otherwise |
|---|---|---|
| `bootstrap` | `BOOTSTRAP COMPLETED (build/rattle produced; no theorem covers this binary)` | `BOOTSTRAP FAILED` |
| `smoke` | `UPSTREAM SMOKE PASSED` | `UPSTREAM SMOKE FAILED` |
| `dev` | `NO VERDICT` | `NO VERDICT`. A `.dev` run lists open goals and never proves anything. |
| `test` | `TESTS PASSED (test result, not a proof claim)` | `TESTS FAILED` |
| `verdict` | `PROOFS CHECKED (bazel build exited 0)`, but only with policy `CLEAN` and upstream `PINNED-CLEAN`. Otherwise `NOT A VERIFICATION RESULT (…)`. | `NOT VERIFIED (bazel build exited N)` |
| `antt` | `ANTT ACCEPTED (standalone check)` | 1 `REFUSED`, 2 `WRONG CALL`, 3 `LIMIT MET (says nothing against the text)`, as in AnTT's exit statuses |

For `bootstrap`, `smoke`, `test` and `verdict`, an exit 0 counts only if upstream was `PINNED-CLEAN` **both before and after** the run. Otherwise the result is `NOT VALID (exit 0, but upstream was … before and … after)`. This catches a command that modifies upstream as it runs, for example Bazel rewriting `rattle/MODULE.bazel.lock`. `INDEX.tsv` has an `upstream_before` and an `upstream_after` column.

### What a verdict run may be

`capture.sh` refuses (exit 2, nothing run) a `verdict` run unless it is exactly `bazel build` followed by `//` labels only. It allows no flags and no `.dev` target, because:

- `bazel build --output_groups=code` builds without proofs (upstream `rattle/README.md`, "Building without proofs").
- `--nobuild` and `--check_up_to_date` run no actions.
- A `.dev` target is only a script.

Any Bazel options therefore have to live in the project's `.bazelrc`, which `check_policy.sh` scans. A `test` run must be `bazel test …`.

### What the policy check refuses

In the project's Bazel files and `.bazelrc` (comments ignored): `proved = False`, `unproved =`, `unproved_tests =`, `axioms =`, `--unproved`, `checked=take`, `--output_groups`, `--nobuild`, `--build=false`, `--check_up_to_date`.

In `.antt` files: an `axiom` declaration, or any import from `Prim.Axiom`.

On the command line: the same flags.

`--define checked=take` is refused because it copies pre-packed proof results from `build/checked`, which upstream calls trusted (`bazel/checked.bzl`). The default, `checked=off`, checks the library's proofs afresh.

## 4. The record that will close the first milestone

The milestone is met only by all of the following:

1. A `verdict` record of `bazel build` on the dot-product crate, run with `--fresh` so that the log shows the proofs being checked rather than reused. It must read `PROOFS CHECKED`, with policy `CLEAN` and upstream `PINNED-CLEAN`, and the verdict must list no axioms. Upstream writes the list to `NAME.verdict.axioms` (`REFERENCE.md`, §Axioms) and prints it in the build output. Not yet seen: the file's exact form when there are none, and whether a `rattle_library` target writes one or only a binary or test harness does. The first real run settles this, and this section will then be updated.
2. **Negative controls**, following the `rattle` skill's advice: "break the body on purpose and check that the build refuses it". There must be separate `verdict` records, each reading `NOT VERIFIED`, for:
   - a body that computes the wrong value;
   - a precondition that lets `K` exceed 133,144, or lets an input reach −128, so that the `i32` overflow goal must fail.

   These show that the contract and the overflow bound actually constrain the code. Each mutation is made in a scratch copy, never in the committed sources.
3. The `project.sha256` of record 1 matches the sources delivered.

## 5. Where records live

`evidence/` is part of the project and is copied back from the remote machine (`REMOTE_SETUP.md` §4.5). Records are never edited. If a run was wrong, a new run replaces it, and the old record stays as history. Proof-checker output is therefore always quoted from `output.log`, never retyped.

## 6. What was tested on the laptop (2026-12-20)

Run in WSL2 against the pinned upstream clone. Bazel is not installed there, so these tests exercise the mechanism, not Rattle. Records were written to a scratch folder, not to `evidence/`. Tests made after the project was put under Git used a stub `git` on `PATH`, so they ran no Git command.

| Case | Command | Result |
|---|---|---|
| Plain run | `--kind other -- echo hello` | `EXIT 0`, all record files written, upstream `PINNED-CLEAN` |
| Fake verdict | `--kind verdict -- true` | Refused before running, exit 2 |
| Proofs skipped | `--kind verdict -- bazel build --output_groups=code //dot:dot` | Refused before running, exit 2 |
| Dev target | `--kind verdict -- bazel build //dot:dot.dev` | Refused before running, exit 2 |
| Verdict that cannot run | `--kind verdict -- bazel build //dot:dot` (no Bazel) | `NOT VERIFIED (bazel build exited 127)`, policy `CLEAN`, `output.log` holds the real error |
| Dev run | `--kind dev -- false` | `NO VERDICT (…; exit 1)` |
| AnTT limit | `--kind antt -- sh -c "exit 3"` | `ANTT LIMIT MET (…)` |
| Missing tools | `environment.txt` | `unavailable` for gcc, rustup and Bazel |
| Upstream unchanged (stub `git`) | `--kind smoke -- true` | `UPSTREAM SMOKE PASSED`, before and after both `PINNED-CLEAN` |
| Upstream changed during the run (stub `git` that reports ` M rattle/MODULE.bazel.lock` once the command has run) | `--kind smoke -- touch MARKER` | Exit 0, but `NOT VALID (… PINNED-CLEAN before and MODIFIED after …)`. The `[after]` section names the file. |
| Failing smoke (stub `git`) | `--kind smoke -- false` | `UPSTREAM SMOKE FAILED` |
| Policy, clean project | `check_policy.sh` | `POLICY: CLEAN`, exit 0 |
| Policy, fixture | A fixture with `proved = False`, `axioms = […]`, `from Prim.Axiom use lem`, `axiom cheat : ⊥`, plus the command `--define checked=take`. Also the same words inside comments. | All 5 violations found, both comments ignored, exit 1 |

Not covered by these tests: `--fresh`, `--collect` with a real file, and any run of real Bazel or `rattle`.
