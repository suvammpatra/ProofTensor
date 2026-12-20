# Stage 0: Repository findings and environment feasibility

Status: **inspection only.** Nothing has been compiled, tested or proved yet.

## 1. Upstream pin

| Item | Value |
|---|---|
| Repository | https://github.com/anthropics/rattle |
| Commit | `3237c1496bb7566637d2bacf51c67d8c984d4e56` ("Initial release", 2026-12-17) |
| Releases | None published (GitHub releases API returns `[]`), so there is no prebuilt `rattle` binary |
| Local clone | WSL `/root/src/rattle` (blobless clone, about 1 GB on disk, unmodified) |
| Bazel | `9.3.1` (from `rattle/.bazelversion`, also in `rattle/tests/outside/.bazelversion`) |
| Bazel module name | `rattle` (`module(name = "rattle")` in `rattle/MODULE.bazel`) |
| Rust toolchain used by AnTT | `nightly/2026-08-15` (pinned in `rattle/MODULE.bazel`) |

The pasted assignment doesn't give a commit, so this one becomes our pin. Upstream says it is "not maintained and not accepting contributions", so the pin should stay stable.

## 2. What was read

- `README.md`, `AGENTS.md`/`CLAUDE.md`. The repo tells agents to read `skills/rattle/SKILL.md` and `skills/antt/SKILL.md` before writing any `.rt` or `.antt` text.
- `skills/rattle/SKILL.md`, `skills/antt/SKILL.md` (both read in full).
- `rattle/README.md`, `rattle/docs/GUIDE.md` (both read in full).
- `rattle/docs/REFERENCE.md`: §A crate, §A rule's attributes, §A loop, §Axioms, §Operators need a proof.
- `rattle/tests/outside/` (all files).
- `compiler/proving/statements/README.md`: how signed parameters appear in clauses.

Not read yet, but needed later: `antt/docs/primer.md` §6.3 (arithmetic), `skills/rattle/references/{errors,lemmas}.md`, `rattle/compiler/proving/derivation/README.md` (goal and fact naming), `rattle/docs/THREAT_MODEL.md`.

## 3. External Bazel module (the official pattern)

`rattle/tests/outside/` is upstream's example of a separate module:

```
MODULE.bazel   bazel_dep(name = "rattle")
               local_path_override(module_name = "rattle", path = "../..")   # path to the rattle/ folder
BUILD.bazel    load("@rattle//bazel:rules.bzl", "rattle_binary")
               rattle_binary(name = "program", deps = ["@rattle//library/std"])
.bazelversion  9.3.1
.bazelrc       try-import %workspace%/../../user.bazelrc
src/main.rt    fn main() {}
```

Upstream's own check for this module is `bazel build --nobuild :program`. For a library crate, the rule is `rattle_library` from the same `rules.bzl`. Each Bazel package takes its own `src/`, `specs/` and `proofs/`.

## 4. Proof workflow (as documented upstream)

| Command (from our module root) | What it means |
|---|---|
| `bazel run //PKG:NAME.dev [-- --only PREFIX]` | Incremental check. Prints open goals and their facts. **Gives no verdict.** |
| `bazel build //PKG:NAME` | The verdict. Exit 0 means every proof checked. A passing build prints only the axioms it used. |
| `bazel run //PKG:NAME.tests.dev`, `bazel test ...` | Runs `#[test]` functions. That is test success, not proof success. |
| `rattle build --unproved ...` | Skips proofs. **Not usable for any claim** (assignment rule). |

Upstream says to go by Bazel's exit status, not by whether `NAME.verdict` exists, since a failed build can leave a stale one behind.

Rule attributes that must never appear in this project: `proved = False`, `unproved = [...]`, `axioms = [...]`. Any `?` hole left in a proof means the build fails.

## 5. Facts that shape the dot-product design

- **File layout** matches the assignment: `src/lib.rt` holds the code and contracts, `specs/Lib.antt` the mathematical spec, and `proofs/Lib.antt` plus `proofs/Invariants.antt` the proofs.
- **Signed integers are `ℤ` in clauses** (`statements/README.md` l.460), with operators `+ℤ`, `*ℤ`, `<ℤ`, `≤ℤ` and literals `pos n`. So a `&[i8]` is a `List ℤ`, and the spec `dot : List ℤ → List ℤ → ℤ` can be written by recursion.
- **Overflow is a compiler-generated proof obligation, with no runtime check.** Every `a + b`, `a * b` and `x as i32` produces a goal. If the accumulator is `i32`, the build *cannot* pass unless each step is proved not to overflow. That gives us requirement 6 (INT32 safety) as a real checked obligation, not just a side theorem.
- **Loops**: invariants and measures go in `proofs/Invariants.antt` as `loop-<var>` and `loop-<var>-measure`. A `while` loop in `#[total]` code needs a measure. That is our termination proof.
- **Tactics do no induction.** Lemmas such as `dot (xs ++ [x]) ... ≡ dot xs ... +ℤ x *ℤ y` must be stated and proved by hand, then added to `default_tactic`.
- `#![targets("x86_64-linux")]` avoids also having to prove goals for a 32-bit `usize`.
- **No upstream integer dot product exists.** The only dot products are floating-point ones in `examples/ray_tracer`. The closest templates are `REFERENCE.md §A loop` (`count_above`, an accumulator with an overflow half in its invariant) and the `find` index loop in `skills/rattle/SKILL.md`.
- Core has signed-integer lemmas in `library/core/specs/Lemmas/Numbers/Integers/Signed.antt` (ruleset `signed`).

## 6. The INT32 bound: arithmetic to be proved (not yet checked)

| Input range | Largest product magnitude | Largest K with K × p ≤ 2³¹ − 1 |
|---|---|---|
| Symmetric INT8, [−127, 127] | 127² = 16 129 | **133 144** (133 144 × 16 129 = 2 147 479 576; one more gives 2 147 495 705) |
| Full INT8, [−128, 127] | (−128)² = 16 384 | **131 071** (131 071 × 16 384 = 2 147 467 264; 131 072 × 16 384 = 2³¹) |

So "signed INT8-compatible" input and the `K · 127²` bound don't agree at −128. Either the precondition excludes −128 (symmetric quantization) or the dimension bound must be 131 071. The lower side is safe in both cases, since the most negative sum is −K·127·128 ≥ −2³¹. This choice is part of the contract and must be fixed explicitly, not weakened later.

These numbers are hand arithmetic. They count as proven only once AnTT checks the matching theorem.

## 7. Environment feasibility

| Requirement (upstream) | This machine (WSL2 Ubuntu) | Verdict |
|---|---|---|
| x86-64 Linux | Yes (WSL2 kernel 6.6, Ryzen 5 5600H, 12 threads) | OK |
| AVX2 | Present | OK |
| 16 GiB to *use* Rattle | WSL sees **7 GiB** (no `.wslconfig`, so the default is half the host's RAM) | **Not enough as configured** |
| 32 GiB + 4–6 h to *bootstrap* the compiler | 16 GiB host total | **Not possible locally** |
| ~10 GB disk | 953 GB free | OK |
| gcc, rustup, Bazelisk-as-`bazel` | None installed in WSL (only git) | Must install |

What this means:

1. **The compiler must be bootstrapped remotely** (x86-64 Linux, AVX2, ≥32 GiB, about 12 cores). Only then does `rattle/build/rattle` exist, and every Rattle-level proof (contracts, invariant, termination, operator overflow) needs it.
2. **Local Rattle checking is doubtful even with a remote-built compiler.** Upstream asks for 16 GiB, and the first build re-checks the whole logic and standard library. The host has 16 GiB in total. Raising WSL's limit in `.wslconfig` to ~13 GiB is the best case, and it is below the documented minimum.
3. **Standalone AnTT is feasible locally.** `cargo build --release -p antt` in `antt/` plus `antt check` can check the pure mathematics (spec lemmas, the K bound) independently of Rattle. That is real proof-checker output, but it is only AnTT-level and doesn't verify the Rattle code. It also won't be the same file as the crate's `specs/`, which imports `RattleGenerated.Prelude`.

## 8. Proposed next stages

1. Decide on the remote machine and the −128 question (§6).
2. Remote: install toolchain, run `rattle/bootstrap.sh`, then upstream's smoke test `echo hello | bazel run //tests/programs/cat`, and save the logs.
3. Create the ProofTensor Bazel module, copied from `tests/outside` with `local_path_override` pointing at the pinned `rattle/` folder. Check it with `bazel build --nobuild`.
4. Write the smallest crate: `dot` spec and a function with an `ensures` but no loop work yet. Run `.dev`, read the goals, and grow it one step at a time.
