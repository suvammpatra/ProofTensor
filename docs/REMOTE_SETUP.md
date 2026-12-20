# Remote setup and compiler bootstrap

Status: **prepared, not run.** None of the remote phases below has been run yet. §8 lists what was tested on the development laptop, and how.

The Rattle compiler must be bootstrapped from source. There is no prebuilt release, and upstream needs 32 GiB and 4 to 6 hours for this step, which rules out the 16 GB development laptop. This document gives the exact procedure for a remote machine. Each step is one phase of [`scripts/remote/bootstrap_remote.sh`](../scripts/remote/bootstrap_remote.sh), and every long-running step is recorded by [`scripts/capture.sh`](../scripts/capture.sh) (see [EVIDENCE_CAPTURE.md](EVIDENCE_CAPTURE.md)).

## 1. Pins

All of these are in [`config/upstream.env`](../config/upstream.env), which every script reads.

| What | Value | Where it comes from |
|---|---|---|
| Rattle commit | `3237c1496bb7566637d2bacf51c67d8c984d4e56` | The only commit upstream ("Initial release", 2026-12-17) |
| Rust toolchain | `nightly-2026-08-15`, with `clippy`, `rustfmt` and target `x86_64-unknown-linux-musl` | `antt/rust-toolchain.toml` at the pin. The `rust` phase refuses to continue if the file says otherwise. |
| Bazel | `9.3.1` | `rattle/.bazelversion` and `rattle/tests/outside/.bazelversion` at the pin. Bazelisk downloads it. |
| Bazelisk | `v1.31.0`, SHA-256 `37c6c243…4ce1` | GitHub's published digest for `bazelisk-linux-amd64`, re-verified by downloading and hashing it on 2026-12-20 |
| rustup installer | The current `rustup-init` | Checked against `rustup-init.sha256` from the same server. rustup's own version isn't pinned, but each record captures it. |

## 2. The machine

| | Minimum | Recommended | Why |
|---|---|---|---|
| CPU | x86-64 with AVX2 | 12 or more cores | Rattle supports x86-64 Linux only, and upstream's 4 to 6 hours is measured on 12 cores |
| Memory | 32 GiB | 64 GiB | 32 GiB for the bootstrap. Upstream's optional independent recheck needs 33 GB, or 41 GB with `KERNEL=both` (`rattle/bootstrap/recheck/README.md`). |
| Disk | 40 GB free | 100 GB free | Upstream gives 10 GB for using Rattle and 100 GB for its full test suite |
| OS | Linux with Bash ≥ 4.4 and GNU coreutils ≥ 8.31 | Ubuntu 24.04 LTS | The `system` phase uses `apt-get`. On another distribution, install the same packages by hand. |
| Network | GitHub, `static.rust-lang.org`, crates.io, the Bazel Central Registry, `releases.bazel.build` | | Cargo fetches AnTT's crates, and Bazel fetches modules and its Rust toolchains |
| User | A normal user with `sudo` | | Only the `system` phase uses `sudo` |

A cloud VM of 16 vCPU and 64 GiB fits the recommended column. Stop it when it isn't in use: the outputs stay on its disk.

## 3. Layout on the remote machine

```
$HOME/prooftensor-work/
├── rattle/          upstream checkout at the pin (RATTLE_ROOT). Never edited.
│   └── rattle/build/rattle      the bootstrapped compiler (an ignored output folder of upstream)
└── ProofTensor/     this project
    └── evidence/    records written by capture.sh
```

Later, the ProofTensor Bazel module will name upstream with `local_path_override(module_name = "rattle", path = "../rattle/rattle")`, which is the pattern of `rattle/tests/outside`. Because that path is relative, the module works on any machine with this layout. `@rattle//:bootstrapped` copies `rattle/build/rattle`, so the module picks up the compiler with no other setting.

## 4. Procedure

### 4.1 Copy the project over

First check the project on the laptop, from WSL. The check reads files only and runs no Git command.

```sh
bash /mnt/e/ProofTensor/scripts/verify_handoff.sh        # must end with "verify_handoff: 0 fail"
```

Then copy it. If `rsync` is missing, install it with `sudo apt-get install rsync` on both ends. Run records and the index are left out, so a copy from the laptop can never overwrite records made on the remote machine. The `.git` folder goes along, so the remote copy carries the same commit.

```sh
rsync -av --exclude 'evidence/runs/' --exclude 'evidence/INDEX.tsv' \
  /mnt/e/ProofTensor/ USER@HOST:prooftensor-work/ProofTensor/
```

If you push the repository to a private Git host instead, clone it to `~/prooftensor-work/ProofTensor` on the remote machine.

On the remote machine, check the copy the same way:

```sh
bash ~/prooftensor-work/ProofTensor/scripts/verify_handoff.sh
```

### 4.2 Prepare the machine (about 10 to 20 minutes)

```sh
cd ~/prooftensor-work/ProofTensor
bash scripts/remote/bootstrap_remote.sh system fetch rust preflight
. "$HOME/.cargo/env"        # and add this line to ~/.bashrc
```

Go on only if the last line says `preflight: 0 fail`. Read any `WARN` lines.

### 4.3 Bootstrap (4 to 6 hours)

```sh
tmux new -s rattle
bash scripts/remote/bootstrap_remote.sh bootstrap
# detach: Ctrl-b d      reattach: tmux attach -t rattle
```

Upstream says a healthy run can be silent for an hour, and that it prints a harmless note that some functions aren't compiled. The last lines of a successful run are upstream's own:

```
Stages 4 and 5 are equal. The compiler is build/rattle, and no theorem covers it.
<sha256>  build/rattle
```

### 4.4 Validate the toolchain with upstream's own programs (about 10 minutes)

```sh
bash scripts/remote/bootstrap_remote.sh outside smoke
```

### 4.5 Bring the records back

```sh
rsync -av --ignore-existing USER@HOST:prooftensor-work/ProofTensor/evidence/runs/ /mnt/e/ProofTensor/evidence/runs/
rsync -av USER@HOST:prooftensor-work/ProofTensor/evidence/INDEX.tsv /mnt/e/ProofTensor/evidence/INDEX.tsv
```

`--ignore-existing` means a record that already exists on the laptop is never overwritten. Records are only ever added. The index is copied whole, since only the remote machine appends to it.

### 4.6 What closes the next milestone (D7)

All of these records, each with `upstream: PINNED-CLEAN`:

| Record label | Must read |
|---|---|
| `rattle-bootstrap` | `BOOTSTRAP COMPLETED` |
| `upstream-outside-nobuild` | `UPSTREAM SMOKE PASSED` |
| `upstream-cat` | `UPSTREAM SMOKE PASSED` |
| `upstream-stack-test` | `UPSTREAM SMOKE PASSED` |

Failed attempts stay in `evidence/` beside the successful ones.

## 5. What each phase runs

| Phase | Commands (in summary) | Recorded by capture.sh |
|---|---|---|
| `system` | `apt-get install build-essential ca-certificates coreutils curl diffutils file findutils gawk git grep procps sed tar time tmux unzip xz-utils zip`. Then download Bazelisk, check its SHA-256, and `install` it as `/usr/local/bin/bazel`. | No |
| `fetch` | `git clone --filter=blob:none --no-checkout` upstream, then `git checkout <pin>` (detached). Refuses if the checkout has local changes. | No |
| `rust` | `rustup-init -y --no-modify-path --default-toolchain none` (checksum checked), then `rustup toolchain install nightly-2026-08-15 --profile minimal --component clippy,rustfmt --target x86_64-unknown-linux-musl`, then upstream's own `(cd antt && rustup target add x86_64-unknown-linux-musl)` | No |
| `preflight` | Checks x86-64, AVX2, memory, cores, disk, Bash and coreutils versions, tools, the Bazelisk hash, the toolchain, the musl target, `rust-lld`, the pin, a clean upstream, and `x86-model/`. Exits 1 on any FAIL. | No |
| `bootstrap` | `preflight`, then in `rattle/`: `./bootstrap.sh`. Then checks that the upstream tree is still clean. | `kind=bootstrap` |
| `outside` | In `rattle/tests/outside`: `bazel build --nobuild :program`, which is upstream's own check that an outside module can use the rules | `kind=smoke` |
| `smoke` | In `rattle/`: `echo hello \| bazel run //tests/programs/cat` and `bazel test //tests/runner/stack:stack_test` (rattle/README.md, "Getting started") | `kind=smoke`, two records |

What `./bootstrap.sh` does (from its source): stage 0 has Cargo build AnTT for musl, linked by `rust-lld`, so no C compiler is needed. Stage 1 has AnTT compile a first compiler, running `JOBS` parallel jobs of up to 4 GiB each, where `JOBS` comes from `MemAvailable`. Stages 2 to 5 rebuild the compiler with itself and require stages 4 and 5 to match byte for byte. It writes only under `rattle/build/`, which upstream's `.gitignore` lists. That is why `git status` stays clean, and the `bootstrap` phase checks that it does.

## 6. When something fails

- **The bootstrap can't resume.** `bootstrap.sh` starts with `rm -rf build/stage{1..5}`, so a second attempt starts over. Each attempt gets its own record, and failed attempts are kept.
- **Out of memory in stage 1:** run with fewer jobs, as in `JOBS=4 bash scripts/remote/bootstrap_remote.sh bootstrap`. `bootstrap/steps.sh` reads `JOBS`, and `capture.sh` passes the environment through.
- **Preflight FAIL:** fix the line that it names. Never edit upstream to get past it.
- **A Bazel fetch fails:** the machine needs the network access listed in §2. Upstream's `.bazelrc` already turns network access off inside build actions.

## 7. What a successful bootstrap does and does not mean

- It means that `build/rattle` exists and that stages 4 and 5 matched. It is a **compiler success** only. No ProofTensor proof is involved.
- Upstream states that no theorem covers the `rattle` binary itself: it statically links AnTT and musl, and the bootstrap builds it without checking proofs. AnTT is unverified, and the front end from source to MIR is trusted (`README.md`, `rattle/docs/THREAT_MODEL.md`). Every ProofTensor claim inherits this trusted base, and the final report has to say so.
- Upstream's independent recheck (`rattle/bootstrap/recheck/`) is optional, and planned only after the first milestone.

## 8. What was tested on the laptop (2026-12-20)

On WSL2 Ubuntu 24.04 (7 GiB visible to WSL, no Rust, gcc or Bazel), with upstream cloned at the pin in `/root/src/rattle`:

| Test | Result |
|---|---|
| `bash -n` on all three scripts, `file` for line endings | Syntax OK, LF endings |
| `bootstrap_remote.sh preflight` | Exit 1, as expected. FAIL on memory (7 GiB), gcc, bazel, rustup. PASS on x86-64, AVX2, 12 cores, pin, clean upstream, x86-model. WARN on running as root. |
| `bootstrap_remote.sh bootstrap` | Refused: "preflight failed; not starting a 4 to 6 hour bootstrap", exit 1 |
| Bazelisk v1.31.0 download and hash | Matches the pinned SHA-256 |
| `rustup-init.sha256` URL | Reachable |
| `capture.sh` and `check_policy.sh` | See [EVIDENCE_CAPTURE.md §6](EVIDENCE_CAPTURE.md#6-what-was-tested-on-the-laptop-2026-12-20) |
| `verify_handoff.sh` on the project | `verify_handoff: 0 fail`: 13 files, LF endings, no BOM, policy clean, pins well-formed, 21 links resolve |
| `verify_handoff.sh` on a scratch copy with 4 planted defects (a CRLF file, a broken link, a wrong commit hash, `proved = False`) | All 4 reported, exit 1 |

The `system`, `fetch`, `rust`, `bootstrap`, `outside` and `smoke` phases have **not** run anywhere yet.
