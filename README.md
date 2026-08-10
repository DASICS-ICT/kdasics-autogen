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

`/data/lgf/kdasics/` is a local workspace, not a Git repository:

```text
/data/lgf/kdasics/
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
tools live elsewhere.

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
sequence, or wild-pointer classification.

## Current bootstrap status

As of 2026-08-10, the pinned PDG path builds and the upstream dummy analysis
passes, including LLVM verification of the analysis-only output. IDLC commit
`fb5fd25` on `Kdasics` uses Python 3 for parser generation; Python 2.7.18,
Python 3.12.3 and Python 3.13.13 produce byte-identical parser sources. The
clean IDLC build is currently blocked before IDLC compilation by the pinned
2020 vcpkg relying on a transitive `<cstdint>` include that is absent with the
current host standard-library headers. The same failure occurs with host GCC 14
and pinned Clang 10, so the repository does not yet claim a complete
glue-generation baseline.

The exact commits, preserved integration dirty states, completed evidence, and
the Python 2/3 differential-validation results are recorded in
[`docs/bootstrap-status.md`](docs/bootstrap-status.md).

## Run

First inspect all source, toolchain, fixture, and integration versions:

```sh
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
./scripts/run-upstream-dummy.sh

./scripts/build-python2-oracle.sh
./scripts/check-env.sh idlc
./scripts/check-idlc-parser-equivalence.sh
./scripts/build-idlc.sh
./scripts/run-idlc-smoke.sh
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
glue correctness, LKM isolation, or QEMU behavior. MVP development begins only
after this environment is reviewed and declared ready.
