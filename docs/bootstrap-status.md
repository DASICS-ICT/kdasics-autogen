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

## IDLC Python oracle and stable host build

IDLC now uses pushed `Kdasics` commit
`1c95c3dfe107948d70ce041ccb61c5a627db40d1`. Its parent `fb5fd25` adds the
validated Python 3 parser-generation path without changing `idl.peg`,
AST/PGraph, name binding, or backend generation. `1c95c3d` explicitly
instantiates eight existing AST `clone<T>` specializations so fixed Clang 10
emits the same symbols that GCC emitted implicitly; it does not change clone
behavior or IDL semantics.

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

This closes the parser-source oracle check. The formal commit also changes
regex literals to raw strings; Python 3.12 and 3.13 complete without the
earlier `SyntaxWarning` messages.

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
This narrowed the cause to the pinned vcpkg source relying on a historical
transitive include, not the selected compiler and not the Python 3 parser.

The resolved build keeps the vcpkg commit and port versions pinned. Top-level
`scripts/bootstrap-idlc-deps.sh` uses fixed Clang 10/CMake 3.18.4, applies
`-include cstdint` only to the historical vcpkg tool and port builds, and
clears compatibility flags before compiling IDLC. A tracked overlay preserves
the 2020-03-03 Abseil input while fixing two modern-host issues: the changed
`SIGSTKSZ` type and a missing `<limits>` include. The vcpkg checkout remains
clean. The canonical dependency manifest for the committed overlay is
`out/idlc-deps/final-corrected-overlay-rebuilt/input-manifest.txt`, SHA-256
`57b62af7f9fe42e36e2d5b76f70a56c912c5928c5390279f15d05a933bf4e478`.
That run removed the previously installed Abseil package first, then applied
both tracked overlay patches and rebuilt/installed it from source; it did not
reuse the old package.

## Complete original LVD baseline

`scripts/check-baseline.sh` now runs the complete chain in one command:

1. verify and build pinned PDG/SVF with LLVM 10;
2. analyze the fixed upstream dummy bitcode and verify NesCheck output IR;
3. build IDLC with the pinned dependency/host toolchain;
4. generate the scalar fixture's five LVD files;
5. preserve raw dummy IDL, apply one reviewed callback-name normalization to a
   copy, and generate/verify dummy LVD glue;
6. verify the sibling Linux/rootfs/OpenSBI/QEMU commits while preserving their
   existing dirty files.

Raw dummy IDL SHA-256 is
`da12bd770d9e968d639f0948f88107ecf3d447800733859f673da4fe81b00615`.
It contains `rpc_ptr setup setup` for the `alloc_netdev_mqs` callback but only
defines `dummy_setup`; unmodified IDLC therefore correctly fails name binding.
This is not a Python or primitive-type problem. KSplit's published MSR flow
also explicitly patches generated IDL before invoking IDLC. The tracked dummy
normalization binds that one callback type to `dummy_setup`, preserves the raw
file, and makes no access/size annotation changes.

The complete local golden run is
`out/baseline/20260810-222550/`. Its normalized dummy input SHA-256 is
`703458bcf204ff3d725ab46164d28dc71f6d87fcf07f1f4f93906b5bb4808400`.
Generated hashes are tracked in
`tests/fixtures/upstream-dummy/lvd-output.sha256`; the run produced 7,694 lines
across `client.c`, `server.c`, `common.c`, `common.h`, and
`trampolines.lds.S`, with empty IDLC stderr and all five hashes passing.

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

The tracked environment baseline is ready. After the user reviews and declares
it ready for development, begin the separate DASICS MVP backend work; do not
treat the generated LVD marshal/shadow glue as DASICS glue.
