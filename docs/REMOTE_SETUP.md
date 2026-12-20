# Remote setup and compiler bootstrap

Status: **prepared, not run.** None of the remote phases has been run on any machine yet. §9 lists what was tested on the development laptop, and how.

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

The chosen target is **Ubuntu 24.04 LTS, x86-64 with AVX2, 16 or more vCPU, 64 GB RAM.**

| | Required | Chosen target | Why |
|---|---|---|---|
| CPU | x86-64 with AVX2 | 16+ vCPU | Rattle supports x86-64 Linux only. Upstream's 4 to 6 hours is measured on 12 cores. 16 vCPU is often 8 physical cores with SMT, so expect the long end of that range or more. |
| Memory | 32 GiB | 64 GB | Stage 1 runs one job per 4.3 GB of `MemAvailable`, capped at `nproc`. 64 GB gives about 14 parallel jobs. Upstream's optional recheck needs 33 GB, or 41 GB with `KERNEL=both`. |
| Disk | 40 GB free | **100 GB, to choose when creating the VM** | Upstream gives 10 GB for using Rattle and 100 GB for its full test suite. The checkout alone is about 1 GB. |
| OS | Bash ≥ 4.4, GNU coreutils ≥ 8.31 | Ubuntu 24.04 (Bash 5.2, coreutils 9.4) | The `system` phase uses `apt-get` |
| Network out | GitHub, `static.rust-lang.org`, crates.io, the Bazel Central Registry, `releases.bazel.build` | | Cargo fetches AnTT's crates, and Bazel fetches modules and its Rust toolchains |
| Network in | SSH (port 22) from your laptop | | Nothing else needs to be open |
| User | A normal user with `sudo` (the default `ubuntu` user on most clouds) | | Only the `system` phase uses `sudo`, and Bazel shouldn't run as root |

The VM is idle after the bootstrap. Stop it between sessions: `build/rattle` and the evidence stay on its disk.

## 3. Layout on the remote machine

```
$HOME/prooftensor-work/
├── rattle/          upstream checkout at the pin (RATTLE_ROOT). Never edited.
│   └── rattle/build/rattle      the bootstrapped compiler (an ignored output folder of upstream)
└── ProofTensor/     this project
    └── evidence/    records written by capture.sh
```

Later, the ProofTensor Bazel module will name upstream with `local_path_override(module_name = "rattle", path = "../rattle/rattle")`, which is the pattern of `rattle/tests/outside`. Because that path is relative, the module works on any machine with this layout. `@rattle//:bootstrapped` copies `rattle/build/rattle`, so the module picks up the compiler with no other setting.

## 4. SSH access

Run these on the laptop, in PowerShell or WSL. Windows 11 ships OpenSSH.

```sh
ssh-keygen -t ed25519 -f ~/.ssh/prooftensor_remote -C prooftensor-remote
```

Give the contents of `~/.ssh/prooftensor_remote.pub` to the cloud provider when you create the VM. Then add this to `~/.ssh/config`, so that every command below can say just `prooftensor`. Replace `HOST` with the VM's public IP or name, and `ubuntu` with its user if it differs.

```
Host prooftensor
    HostName HOST
    User ubuntu
    IdentityFile ~/.ssh/prooftensor_remote
    ServerAliveInterval 60
    ServerAliveCountMax 10
```

Test it, and look at the machine before installing anything:

```sh
ssh prooftensor 'uname -m; grep -m1 -o -w avx2 /proc/cpuinfo; nproc; free -g | head -2; df -h ~ | tail -1; . /etc/os-release; echo $PRETTY_NAME'
```

Expected output: `x86_64`, `avx2`, at least `16`, about 62 GiB total, at least 100 GB available, and `Ubuntu 24.04…`.

## 5. Procedure

### 5.1 Check the project on the laptop

From WSL. The check reads files only and runs no Git command.

```sh
bash /mnt/e/ProofTensor/scripts/verify_handoff.sh        # must end with "verify_handoff: 0 fail"
```

### 5.2 Put the project on the remote machine

Pick one.

**A. Clone from GitHub** (on the remote machine). The repository is `https://github.com/suvammpatra/ProofTensor.git`. If it is private, the machine needs read access first. Use `gh auth login`, an HTTPS token, or a read-only deploy key.

```sh
mkdir -p ~/prooftensor-work
git clone https://github.com/suvammpatra/ProofTensor.git ~/prooftensor-work/ProofTensor
```

**B. Copy from the laptop with rsync** (from WSL on the laptop, with `rsync` on both ends). Run records and the index are left out, so a copy from the laptop can never overwrite records made on the remote machine.

```sh
ssh prooftensor 'mkdir -p ~/prooftensor-work'
rsync -av --exclude 'evidence/runs/' --exclude 'evidence/INDEX.tsv' \
  /mnt/e/ProofTensor/ prooftensor:prooftensor-work/ProofTensor/
```

Then, on the remote machine:

```sh
bash ~/prooftensor-work/ProofTensor/scripts/verify_handoff.sh   # must end with "verify_handoff: 0 fail"
```

### 5.3 Prepare the machine (about 10 to 20 minutes)

```sh
ssh prooftensor
cd ~/prooftensor-work/ProofTensor
bash scripts/remote/bootstrap_remote.sh system fetch rust
echo '. "$HOME/.cargo/env"' >> ~/.bashrc && . "$HOME/.cargo/env"
bash scripts/remote/bootstrap_remote.sh preflight
```

Go on only if the last line says `preflight: 0 fail`. Read every `WARN` line. The user-namespace warning is explained in §7.

### 5.4 Bootstrap (4 to 6 hours or more)

```sh
tmux new -s rattle
cd ~/prooftensor-work/ProofTensor
bash scripts/remote/bootstrap_remote.sh bootstrap
# detach: Ctrl-b then d      reattach later: ssh prooftensor -t tmux attach -t rattle
```

To watch it from a second SSH session:

```sh
tail -f ~/prooftensor-work/ProofTensor/evidence/runs/*_bootstrap_rattle-bootstrap/output.log
free -g; uptime
```

Upstream says a healthy run can be silent for an hour, and that it prints a harmless note that some functions aren't compiled. The last lines of a successful run are upstream's own:

```
Stages 4 and 5 are equal. The compiler is build/rattle, and no theorem covers it.
<sha256>  build/rattle
```

### 5.5 Validate the toolchain with upstream's own programs (about 10 minutes)

```sh
bash scripts/remote/bootstrap_remote.sh outside smoke
cat ~/prooftensor-work/ProofTensor/evidence/INDEX.tsv
bash scripts/verify_handoff.sh
```

### 5.6 Bring the records back

From WSL on the laptop:

```sh
rsync -av --ignore-existing prooftensor:prooftensor-work/ProofTensor/evidence/runs/ /mnt/e/ProofTensor/evidence/runs/
rsync -av prooftensor:prooftensor-work/ProofTensor/evidence/INDEX.tsv /mnt/e/ProofTensor/evidence/INDEX.tsv
bash /mnt/e/ProofTensor/scripts/verify_handoff.sh
```

`--ignore-existing` means a record that already exists on the laptop is never overwritten. Records are only ever added. The index is copied whole, since only the remote machine appends to it. Committing the records is up to you.

### 5.7 What closes the milestone (D7)

All four of these records, each with `upstream_before: PINNED-CLEAN` and `upstream_after: PINNED-CLEAN`:

| Record label | Must read |
|---|---|
| `rattle-bootstrap` | `BOOTSTRAP COMPLETED` |
| `upstream-outside-nobuild` | `UPSTREAM SMOKE PASSED` |
| `upstream-cat` | `UPSTREAM SMOKE PASSED` |
| `upstream-stack-test` | `UPSTREAM SMOKE PASSED` |

Failed attempts stay in `evidence/` beside the successful ones.

## 6. What each phase runs

| Phase | Commands (in summary) | Recorded by capture.sh |
|---|---|---|
| `system` | `apt-get install build-essential ca-certificates coreutils curl diffutils file findutils gawk git grep procps sed tar time tmux unzip util-linux xz-utils zip`. Then download Bazelisk, check its SHA-256, and `install` it as `/usr/local/bin/bazel`. | No |
| `fetch` | `git clone --filter=blob:none --no-checkout` upstream, then `git checkout <pin>` (detached). On an existing checkout, it refuses if there are local changes. | No |
| `rust` | `rustup-init -y --no-modify-path --default-toolchain none` (checksum checked), then `rustup toolchain install nightly-2026-08-15 --profile minimal --component clippy,rustfmt --target x86_64-unknown-linux-musl`, then upstream's own `(cd antt && rustup target add x86_64-unknown-linux-musl)` | No |
| `preflight` | Checks x86-64, AVX2, memory, cores, disk, Bash and coreutils versions, tools, unprivileged user namespaces, the Bazelisk hash, the toolchain, the musl target, `rust-lld`, the pin, a clean upstream, and `x86-model/`. Exits 1 on any FAIL. | No |
| `bootstrap` | `preflight`, then in `rattle/`: `./bootstrap.sh`. Then checks that the upstream tree is still clean. | `kind=bootstrap` |
| `outside` | In `rattle/tests/outside`: `bazel build --nobuild :program`, which is upstream's own check that an outside module can use the rules | `kind=smoke` |
| `smoke` | In `rattle/`: `echo hello \| bazel run --lockfile_mode=error //tests/programs/cat` and `bazel test --lockfile_mode=error //tests/runner/stack:stack_test` (rattle/README.md, "Getting started") | `kind=smoke`, two records |

What `./bootstrap.sh` does (from its source): stage 0 has Cargo build AnTT for musl, linked by `rust-lld`, so no C compiler is needed. Stage 1 has AnTT compile a first compiler, with `JOBS` parallel jobs as in §2. Stages 2 to 5 rebuild the compiler with itself and require stages 4 and 5 to match byte for byte. It writes only under `rattle/build/`, which upstream's `.gitignore` lists. It doesn't use Bazel.

`--lockfile_mode=error` matters because `rattle/MODULE.bazel.lock` is a committed upstream file. Bazel's default mode can rewrite it, which would modify upstream. `tests/outside` doesn't need the flag, since upstream ignores the lock file there. `capture.sh` checks upstream both before and after every run, and a run that changed it reads `NOT VALID`.

## 7. Known risks and what to do

| Risk | Sign | What to do |
|---|---|---|
| **Bazel's sandbox on Ubuntu 24.04.** Ubuntu 24.04 restricts unprivileged user namespaces through AppArmor by default (`kernel.apparmor_restrict_unprivileged_userns=1`). Bazel's `linux-sandbox` needs them, and Launchpad lists `bazel.linux-sandbox` among the programs the restriction affects. Whether Bazel 9.3.1 falls back to another sandbox on its own is **not verified**. This affects `outside` and `smoke`, not `bootstrap.sh`. | A preflight `WARN` about user namespaces, or a Bazel error that mentions `linux-sandbox`, namespaces or `Operation not permitted` | Run the bootstrap anyway, since it doesn't use Bazel. If a smoke run then fails this way, the usual fix on a dedicated build VM is `sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0`, which lasts until reboot. It lowers a kernel hardening setting, so it is your decision, and goes in `DECISIONS.md` if made. Don't work around it with Bazel flags that turn the sandbox off. |
| **The upstream lock file is out of date for this machine** | A smoke run fails with a lockfile error | This would be a finding about upstream. Don't rerun without the flag, because that would modify upstream. Report it. |
| **Out of memory in stage 1** | The kernel kills processes; `dmesg` shows the OOM killer | `JOBS=8 bash scripts/remote/bootstrap_remote.sh bootstrap`. `bootstrap/steps.sh` reads `JOBS`. |
| **The bootstrap can't resume** | A failed or interrupted run | `bootstrap.sh` starts with `rm -rf build/stage{1..5}`, so rerun the phase from the start. Each attempt keeps its own record. |
| **SSH drops** | The terminal closes | Always run the long phases in `tmux`. The `bootstrap` phase warns if it isn't inside one. |
| **Network fetch fails** | Cargo or Bazel download errors | The outbound access in §2 is needed. Rerun the phase. |
| **Preflight FAIL** | `preflight: N fail` | Fix the line that it names. Never edit upstream to get past it. |

## 8. What a successful bootstrap does and does not mean

- It means that `build/rattle` exists and that stages 4 and 5 matched. It is a **compiler success** only. No ProofTensor proof is involved.
- Upstream states that no theorem covers the `rattle` binary itself: it statically links AnTT and musl, and the bootstrap builds it without checking proofs. AnTT is unverified, and the front end from source to MIR is trusted (`README.md`, `rattle/docs/THREAT_MODEL.md`). Every ProofTensor claim inherits this trusted base, and the final report has to say so.
- Upstream's independent recheck (`rattle/bootstrap/recheck/`) is optional, and planned only after the first milestone.

## 9. What was tested on the laptop (2026-12-20)

On WSL2 Ubuntu 24.04 (7 GiB visible to WSL, no Rust, gcc or Bazel), with upstream cloned at the pin in `/root/src/rattle`. Tests made after the project was put under Git used a stub `git` on `PATH`, so they ran no Git command.

| Test | Result |
|---|---|
| `bash -n` on all four scripts, line endings | Syntax OK, LF endings |
| `bootstrap_remote.sh preflight` | Exit 1, as expected. FAIL on memory (7 GiB), gcc, bazel, rustup. PASS on x86-64, AVX2, 12 cores, tools, user namespaces, pin, clean upstream, x86-model. WARN on running as root. The user-namespace PASS means little here, since WSL runs as root without AppArmor enforcement. |
| `bootstrap_remote.sh bootstrap` | Refused: "preflight failed; not starting a 4 to 6 hour bootstrap", exit 1 |
| `fetch` on a fresh `--no-checkout` clone (stub `git` whose status lists every file as deleted, as an empty index does) | Passes, exit 0. Before the fix, it would have refused with "has local changes". |
| `fetch` on an existing checkout with changes (stub) | Refused, exit 1 |
| Bazelisk v1.31.0 download and hash | Matches the pinned SHA-256 |
| `rustup-init.sha256` URL | Reachable |
| Smoke targets `//tests/programs/cat`, `//tests/runner/stack:stack_test` | Both exist at the pin |
| `capture.sh` and `check_policy.sh` | See [EVIDENCE_CAPTURE.md §6](EVIDENCE_CAPTURE.md#6-what-was-tested-on-the-laptop-2026-12-20) |
| `verify_handoff.sh` on the project | `verify_handoff: 0 fail` |
| `verify_handoff.sh` on a scratch copy with 4 planted defects (a CRLF file, a broken link, a wrong commit hash, `proved = False`) | All 4 reported, exit 1 |

The `system`, `fetch` (real), `rust`, `bootstrap`, `outside` and `smoke` phases have **not** run anywhere yet.
