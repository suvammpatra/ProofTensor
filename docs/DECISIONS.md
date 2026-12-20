# Decisions

Each entry records what was decided, by whom, and why. Later entries never silently replace earlier ones.

| # | Date | Decision | By | Reason |
|---|---|---|---|---|
| D1 | 2026-12-20 | Pin upstream Rattle at `3237c1496bb7566637d2bacf51c67d8c984d4e56`, unmodified | Proposed in stage 0, confirmed by the project owner | The only upstream commit. All versions in `config/upstream.env` derive from it. |
| D2 | 2026-12-20 | Bootstrap the compiler only on a remote x86-64 Linux machine (AVX2, ≥ 32 GiB, ~12 cores), never on the 16 GB laptop | Project owner | Upstream needs 32 GiB and 4 to 6 hours. See `REMOTE_SETUP.md`. |
| D3 | 2026-12-20 | Inputs are symmetric INT8: every element in [−127, 127], with −128 excluded by an explicit precondition | Project owner | It makes `K · 127²` the exact worst case. With −128 allowed, the worst product is 16,384 and K would drop to 131,071. |
| D4 | 2026-12-20 | Maximum dimension K = 133,144, and INT32 accumulator safety is a formally checked requirement | Project owner | 133,144 × 16,129 = 2,147,479,576 ≤ 2³¹ − 1, while 133,145 × 16,129 = 2,147,495,705 exceeds it. **Hand arithmetic only. It counts once AnTT checks it.** |
| D5 | 2026-12-20 | Every claimed result is backed by a `scripts/capture.sh` record, classified by exit status alone | Engineering | Keeps compiler, test and proof success apart, and keeps the raw checker output. See `EVIDENCE_CAPTURE.md`. |

| D6 | 2026-12-20 | The accumulator is `i32`. INT32 overflow prevention is a compiler-enforced proof obligation, not a separate theorem. | Project owner | Rattle attaches a non-overflow goal to every `+`, `*` and `as` (`GUIDE.md`, "Operators need proofs"), and nothing checks them at run time. So the dot-product crate cannot build unless each accumulation step is proved to stay in range. That is D4 made obligatory. The rejected alternative was an `i64` accumulator plus a separate theorem that the result fits in `i32`. |
| D7 | 2026-12-20 | The next milestone is a successful remote bootstrap plus upstream's official smoke tests. No dot-product, GEMM or ProofTensor Rattle code comes before it. | Project owner | Every later claim depends on a working, recorded toolchain |
| D8 | 2026-12-20 | The project owner runs all Git commands. Tools and agents run none in this repository and change no Git configuration. Git is never initialised or changed inside the upstream Rattle checkout. | Project owner | Ownership of the history |

## Open, to settle when implementing

- **How the `i32` obligation is met (D6).** The expected shape: cast each element with `as i32` before multiplying, since an `i8 × i8` product can overflow `i8`. Then carry `|acc| ≤ i · 127²` in the loop invariant, so that each `acc + p` goal follows from `i < K ≤ 133,144`. The goal names and facts come from the compiler's output, not from guesses.
- **How K appears in the contract.** For example `requires { length a.now ≡ length b.now }` and `requires { length a.now ≤ 133144 }`, with element bounds stated over `List ℤ`. The exact AnTT names come from the generated goals, not from guesses.
