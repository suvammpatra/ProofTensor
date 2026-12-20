# ProofTensor

An independent research implementation of formally verified quantized matrix multiplication, written in Anthropic's [Rattle](https://github.com/anthropics/rattle) language with proofs in its AnTT proof assistant.

The first milestone is an integer-exact dot product D(A, B) = Σ A[i]·B[i] with these properties:

- inputs are symmetric INT8 values in [−127, 127];
- the dimension is at most K = 133,144;
- the accumulator is `i32`, and the compiler makes its overflow freedom a proof obligation.

## Status

| Stage | State |
|---|---|
| 0. Repository findings and feasibility | Done. See [docs/STAGE0_REPOSITORY_FINDINGS.md](docs/STAGE0_REPOSITORY_FINDINGS.md). |
| 1. Remote setup strategy, scripts, evidence capture | Done, tested locally as far as a laptop allows. See [docs/REMOTE_SETUP.md](docs/REMOTE_SETUP.md). |
| **2. Remote bootstrap of the Rattle compiler, plus upstream's smoke tests** | **Next. Not started.** |
| 3. ProofTensor Bazel module, then the dot-product crate | Not started |

**Nothing in this repository has been compiled, tested or proved with Rattle yet.** Claims will be made only from records in [`evidence/`](evidence/).

## Layout

| Path | Contents |
|---|---|
| [`config/upstream.env`](config/upstream.env) | Pins: the upstream commit, Rust, Bazel and Bazelisk. The single source of truth. |
| [`scripts/remote/bootstrap_remote.sh`](scripts/remote/bootstrap_remote.sh) | Prepares a remote machine and bootstraps the compiler, in phases |
| [`scripts/capture.sh`](scripts/capture.sh) | Runs one command and keeps an auditable record of it |
| [`scripts/check_policy.sh`](scripts/check_policy.sh) | Refuses anything that would skip or weaken proof checking |
| [`scripts/verify_handoff.sh`](scripts/verify_handoff.sh) | Checks this repository's structure, scripts and docs before a handoff |
| [`docs/`](docs/) | Findings, decisions, setup, and the evidence format |
| [`evidence/`](evidence/) | Records of actual runs. Never edited. |

Upstream Rattle is not part of this repository. It is checked out, unmodified, at the pinned commit beside it: `$HOME/prooftensor-work/rattle` on the remote machine.

## Rules this project holds to

- Upstream Rattle is never modified.
- No `proved = False`, `unproved`, `axioms`, `--unproved`, `checked=take` or `--output_groups`. `check_policy.sh` enforces this.
- Contracts are never weakened to make a build pass.
- Compiler success, test success and proof success are recorded and reported separately. See [docs/EVIDENCE_CAPTURE.md](docs/EVIDENCE_CAPTURE.md).
- Proof-checker output is kept as printed. Unresolved proof obligations are documented, not hidden.
- Python stays outside the trusted proof boundary.

## Decisions

See [docs/DECISIONS.md](docs/DECISIONS.md).
