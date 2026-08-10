# Bootstrap status and cold-start handoff

Last updated: 2026-08-10 (Asia/Shanghai).

This document is the recovery point for the repository-organization and clean
KSplit baseline work. It records facts that must not be inferred from ignored
local `out/` logs alone.

## Repository boundary

`/data/lgf/kdasics/` is a workspace, not a Git repository. The tracked top-level
repository is `/data/lgf/kdasics/kdasics-autogen/`. IDLC and PDG are submodules;
Linux, rootfs, OpenSBI, QEMU-DASICS, LLVM, and CMake are sibling integration or
toolchain trees and are intentionally not top-level submodules.

Recover the tracked sources with:

```sh
git clone --recurse-submodules https://github.com/DASICS-ICT/kdasics-autogen.git
cd kdasics-autogen
./scripts/check-env.sh analysis
```

The authoritative commit pins are in `versions.env`.

## Completed PDG baseline

PDG uses the pushed `Kdasics` branch at
`37cb64afb6605cf866a7473416554b3ae945da59`. Its commits after upstream
`dev_ksplit` are deliberately separated:

1. `7e0db0c` `build: use DASICS SVF fork`
2. `dcf0ccf` `pdg: avoid leaking ConstantExpr instructions`
3. `e5d6e94` `pdg: skip tree nodes without debug types`
4. `37cb64a` `pdg: add verifier-safe NesCheck analysis mode`

The fixed LLVM 10.0.1 and CMake 3.18.4 build the pinned PDG/SVF. The tracked
upstream dummy fixture passes boundary, shared-data, DataAccessAnalysis and IDL
generation. `-nescheck-analysis-only` avoids the known invalid signature and
instrumentation rewrite, and the resulting bitcode passes LLVM verification.
It also skips NesCheck's CCured pointer-classification loop; do not treat this
IDL as singleton/sequence/wild-pointer evidence.

The last successful local single-path evidence was written to ignored directory
`out/regression/nescheck-analysis-only-pass/`. Recreate it with:

```sh
./scripts/build-pdg.sh
./scripts/run-upstream-dummy.sh
```

## IDLC Python oracle and stopping point

IDLC now uses the pushed `Kdasics` commit
`fb5fd25f1b3fa3f2e8c432124dae5fe6a76bf975`
(`build: support Python 3 parser generation`). This commit only changes CMake
interpreter selection and the Vembyr modules used to generate untracked
`parser.h` and `parser.cpp`; it does not change `idl.peg`, AST/PGraph, name
binding, backend generation, or the known `void` parsing behavior.

The last complete orchestration attempt before the oracle was installed is the
local ignored directory
`out/baseline/20260810-172538/`: PDG passed, then `check-idlc-env` failed only on
the missing `python2` command.

Public-history review found no prior Python 3 migration in either the DASICS
fork or the KSplit official branches. A source-pinned CPython 2.7.18 oracle is
installed only under the workspace toolchain directory;
`scripts/build-python2-oracle.sh` recreates it without changing the host Python
configuration.

## Python 2/3 differential result

The committed `Kdasics` generator produces byte-identical parser sources under
Python 2.7.18, Python 3.12.3 and Python 3.13.13 from the unchanged grammar:

- `parser.h`: 37 lines, 841 bytes,
  `dc01a41ce48f52c83b73ab03dfe98f0ebc310c6ba609fa3479466b807ce8f7bd`
- `parser.cpp`: 15237 lines, 494648 bytes,
  `60bb1d1905eb58d33d9f77af24dbffa170943775f7f0f2b1808eea3796a53a2d`

The result was independently reproduced with Python 3.12.3 and Python 3.13.13.
The exact source provenance, audit patch, expected hashes and repeatable command
are tracked in `tests/fixtures/idlc-parser-oracle/` and
`scripts/check-idlc-parser-equivalence.sh`.

This closes the parser-source oracle check, but not the full migration. The
formal commit also changes regex literals to raw strings; Python 3.12 and 3.13
complete without the earlier `SyntaxWarning` messages.

The first clean build attempt stopped before IDLC compilation while bootstrapping
the pinned 2020 vcpkg with host GCC 14.2.0. Its `strings.h` assumes
`std::uint64_t` is available through transitive includes, so vcpkg itself fails
to compile and no `vcpkg` executable is produced. Raw evidence is in ignored
`out/idlc-python3-migration/vcpkg-gcc14-bootstrap-failure.log`, SHA-256
`8a65818405e6eeb769dab49f6c9d44c187bb64db29eae8162dd426d41b3ce15c`.

The approved retry explicitly selected pinned Clang 10.0.1 and CMake 3.18.4;
`CMakeCache.txt` confirms the exact Clang path. It fails at the same declaration
because Clang still consumes the current host libstdc++ headers. Evidence is
`out/idlc-python3-migration/vcpkg-clang10-bootstrap.log`, SHA-256
`84c70e2567df8809e58275777b41c294b63158db54683e9b25bd9e39d0d1090a`.
This narrows the cause to the pinned vcpkg source relying on a historical
transitive include, not the selected compiler and not the Python 3 parser.

The audit established that the actual build-path migration is small:
approximately five files and 70 logical lines. For the legacy dirty grammar,
the Python 3 output was also byte-identical to its historical Python 2 output.

## Preserved integration trees

The sibling repositories were not modified by this bootstrap work. Their
current state is:

- Linux `503b5c678b41`: existing modified `dasics_defconfig` and untracked
  `scripts/dtc/fdtoverlay`.
- rootfs `14cf828fbb8c`: four existing untracked entries (`.checkpatch-camelcase.git.`,
  `apps/dasics-test/cdma/`, `apps/dasics-test/e1000/backend.c`, `make.log`).
- OpenSBI `a8a311a24046`: existing untracked `XSTop_pci.dtb`.
- QEMU-DASICS `8c1345e7b5c7`: existing untracked `build-smolagents/`.

Preserve these dirty states. Do not clean, reset, or commit them as part of the
glue-generation repository.

## Unique next step

After user confirmation, add a narrowly scoped bootstrap compatibility flag
(`CXXFLAGS=-include cstdint`) only while compiling the vcpkg executable with
pinned Clang 10. Keep that flag out of vcpkg ports and IDLC, verify compiler and
cache provenance, then complete the clean IDLC build and full LVD fixture
regression. Do not upgrade the vcpkg pin or modify the known IDLC `void`
behavior as part of this environment fix. DASICS backend development remains
out of scope until that baseline passes.
