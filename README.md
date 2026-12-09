# kdasics-autogen

This repository is the reproducible KSplit-to-DASICS glue-generation workspace.
The current milestone is only to reproduce the unmodified KSplit analysis and
IDLC paths. It does **not** contain a DASICS backend yet.

## Pinned source components

- `components/idlc`: upstream KSplit IDL/PGraph frontend and LVD glue backend.
- `components/pdg`: KSplit static analyses; DASICS changes are developed on
  its `Kdasics` branch as small, independently reviewed commits.
- `components/pdg/SVF`: PDG's pinned pointer-analysis dependency.

The exact commits are recorded in `versions.env` and checked before every
baseline run. Clone them with:

```sh
git clone --recurse-submodules https://github.com/DASICS-ICT/kdasics-autogen.git
```

## Workspace layout

The repository supports the following checkout layout without depending on a
particular host path or user account:

```text
<workspace>/
├── kdasics-autogen/       # this repository
├── toolchains/
│   ├── llvm-10.0.1/       # fixed host LLVM used for BC and PDG
│   └── cmake-3.18.4/      # fixed host CMake; avoids PATH/tool conflicts
├── linux/                 # DASICS Linux integration worktree
├── rootfs/                # integration rootfs worktree
├── opensbi/               # integration OpenSBI worktree
└── qemu-dasics/           # integration QEMU worktree
```

Linux, rootfs, OpenSBI, QEMU, and the LLVM installation are deliberately not
submodules of this repository. The first four have independent histories; the
LLVM tree is a generated installation. Scripts resolve them relative to this
repository and accept `KDASICS_LLVM10_ROOT` or `KDASICS_CMAKE_BIN` when the
tools live elsewhere. The Python interpreters can likewise be selected with
`KDASICS_PYTHON2_BIN` and `KDASICS_PYTHON3_BIN`.

Resolved host paths, user names, host names, integration worktree dirtiness,
and timestamped `out/` directories are runtime evidence only. They are ignored
and must not be committed. Run `scripts/check-repository-portability.sh` before
committing to detect common leaks of host-specific identity or paths.

## Baseline scope

The baseline contains two independent golden paths:

1. LLVM 10.0.1 + clean PDG/SVF analyze the pinned upstream `dummy` bitcode and
   produce the original KSplit `kernel.idl`.
2. Clean IDLC compiles `tests/fixtures/idlc-scalar/foo.idl` and produces
   `client.c`, `server.c`, `common.c`, `common.h`, and `trampolines.lds.S`.

The dummy bitcode is tracked under `tests/fixtures/upstream-dummy/` with public
source provenance and SHA-256 hashes. It is an x86 upstream control fixture;
future RISC-V LKM input generation must use the same fixed LLVM 10.0.1 but is a
separate regression.

The dummy run explicitly selects `-nescheck-analysis-only`. This keeps the
prerequisite PDG, shared-data, data-access, and atomic-region analyses and emits
their KSplit IDL without running NesCheck's invalid whole-module signature and
instrumentation rewrite. This mode also skips NesCheck's own CCured pointer
classification loop, so the resulting IDL is not evidence of singleton,
sequence, or wild-pointer classification. For DASICS backend development,
NesCheck's read-only pointer classification must be decoupled from IR
instrumentation rather than skipped; see
[`docs/design-principles.md`](docs/design-principles.md).

## Current bootstrap status

As of 2026-08-10, the complete pinned baseline passes. PDG produces a
verifier-clean analysis-only result and a deterministic upstream dummy
`kernel.idl`; IDLC commit `1c95c3d` builds with fixed Clang 10 and Python 3,
and generates both the scalar fixture and the original five-file LVD glue for
dummy. Python 2.7.18, Python 3.12.3 and Python 3.13.13 still produce
byte-identical parser sources.

The raw dummy IDL is intentionally preserved. Like the KSplit artifact's MSR
end-to-end flow, it needs one explicit domain-knowledge patch before IDLC: the
`alloc_netdev_mqs` callback type named `setup` is bound to the analyzed
`dummy_setup` callback. `scripts/run-idlc-dummy.sh` applies only that hashed
patch to a copy, preserves raw and normalized IDL, and verifies deterministic
hashes for all five generated files. This is not presented as zero-intervention
PDG-to-IDLC generation.

The exact commits, reproducibility contract, and Python 2/3
differential-validation results are recorded in
[`docs/bootstrap-status.md`](docs/bootstrap-status.md).

## Run

First inspect all source, toolchain, fixture, and integration versions:

```sh
./scripts/check-repository-portability.sh
./scripts/check-env.sh all
```

Run the complete baseline:

```sh
./scripts/check-baseline.sh
```

Or run the stages explicitly:

```sh
./scripts/check-env.sh analysis
./scripts/build-pdg.sh
./scripts/run-upstream-dummy.sh out/upstream-dummy/manual

./scripts/build-python2-oracle.sh
./scripts/check-env.sh idlc
./scripts/check-idlc-parser-equivalence.sh
./scripts/build-idlc.sh
./scripts/run-idlc-smoke.sh
./scripts/run-idlc-dummy.sh out/upstream-dummy/manual
```

Generated files and raw logs live only under ignored `build/` or `out/`
directories. Analysis stages never discard stderr and never pass
`-disable-verify`.

## Failure policy

These scripts do not patch sources, switch branches, install packages, or
silently accept invalid LLVM IR. On the first failure:

1. stop the run;
2. preserve the output directory and stage logs;
3. report the exact command, component commits, and stderr;
4. decide on a fix only after review.

In particular, unresolved KSplit IDL such as an unknown pointer or array size
must not be converted into a guessed DASICS memory interval. That behavior
belongs to the later MVP design and must fail closed.

## Current boundary

Passing this baseline proves only that the pinned KSplit frontend and existing
LVD IDLC backend run reproducibly. It does not prove DASICS policy generation,
glue correctness, LKM isolation, or QEMU behavior.

The aligned architecture principles, threat model, boundary rules, and roadmap
for the DASICS backend are documented in
[`docs/design-principles.md`](docs/design-principles.md).
