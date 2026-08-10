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

## IDLC stopping point

IDLC remains the clean upstream `dev_ksplit` commit
`44d5db644de06dfee512172263febec22634119a`; no compatibility or DASICS backend
changes have been copied from the legacy dirty workspace. Its CMake build runs
the Python-2-only Vembyr `peg.py` to generate untracked `parser.h` and
`parser.cpp`. The current host has no `python2`, so the complete baseline stops
before building or running IDLC.

The last complete orchestration attempt was local ignored directory
`out/baseline/20260810-172538/`: PDG passed, then `check-idlc-env` failed only on
the missing `python2` command.

Public-history review found no Python 3 migration in either the DASICS fork or
the KSplit official branches. Even the 2026 `ksplit-auto` branch still searches
for `python2/python2.7`.

## Python 2/3 differential plan

Do not alias `python2` to Python 3 and do not accept merely successful parser
generation. Before modifying IDLC:

1. obtain a pinned, isolated Python 2.7.18 oracle;
2. generate `parser.cpp` and `parser.h` from the clean pinned `idl.peg`;
3. port only the Python modules used by the C++/header generation path on a new
   IDLC `Kdasics` branch;
4. generate the same files under pinned Python 3;
5. require byte-for-byte equality and matching SHA-256 hashes;
6. build IDLC and compare all generated LVD files for scalar, upstream dummy,
   representative projection/array/callback fixtures, and negative syntax
   tests;
7. keep `idl.peg`, AST/PGraph, name binding, and backend code unchanged in the
   Python compatibility commit.

A non-repository experiment in `/tmp/idlc-python3-audit-20260810/` established
that the actual build-path migration is small: approximately five files and 70
logical lines. Python 3.12 and 3.13 produced identical current parser sources;
for the legacy dirty grammar, the Python 3 output was byte-identical to its
historical Python 2 output. This is encouraging but is not the required oracle
comparison for the current clean grammar.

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

Create a reproducible isolated Python 2.7.18 oracle and save the clean
`idl.peg -> parser.{h,cpp}` hashes. If and only if the Python 3 port produces
byte-identical files, create the IDLC `Kdasics` compatibility commit and run the
full LVD IDLC regression. DASICS backend development remains out of scope until
that baseline passes.
