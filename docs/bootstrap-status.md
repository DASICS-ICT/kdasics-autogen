# Bootstrap status and reproducibility contract

Last updated: 2026-08-10.

This document records only repository-level inputs, expected behavior, and
repeatable commands. Resolved host paths, user or host identity, timestamped
output directories, ignored logs, and sibling-worktree dirtiness are local
execution evidence and must not be committed.

## Repository boundary

The tracked repository is `kdasics-autogen/`. IDLC and PDG are Git submodules;
SVF and vcpkg are nested submodules. Linux, rootfs, OpenSBI, QEMU-DASICS, and
installed toolchains are deliberately outside the repository.

A supported sibling layout is:

```text
<workspace>/
├── kdasics-autogen/
├── toolchains/
│   ├── llvm-10.0.1/
│   ├── cmake-3.18.4/
│   └── python-2.7.18/
├── linux/
├── rootfs/
├── opensbi/
└── qemu-dasics/
```

Scripts derive `<workspace>` from the repository parent. Tool locations can be
overridden without editing tracked files:

- `KDASICS_LLVM10_ROOT`
- `KDASICS_CMAKE_BIN`
- `KDASICS_PYTHON2_BIN`
- `KDASICS_PYTHON3_BIN`

Clone the tracked sources with:

```sh
git clone --recurse-submodules https://github.com/DASICS-ICT/kdasics-autogen.git
cd kdasics-autogen
```

`versions.env` is the authoritative source and integration commit manifest.
The current pins are:

| component | commit |
| --- | --- |
| IDLC | `1c95c3dfe107948d70ce041ccb61c5a627db40d1` |
| IDLC vcpkg | `ec6fe06e8da05a8157dc8581fa96b36b571c1bd5` |
| PDG | `37cb64afb6605cf866a7473416554b3ae945da59` |
| SVF | `a03400ec8cf4c367ed5b5e9586bc0679486a1d43` |

The Linux, rootfs, OpenSBI, and QEMU-DASICS pins are also in `versions.env`.
`check-env.sh integration` reports the state of those optional sibling
worktrees but never modifies, stages, or cleans them.

## PDG baseline

PDG's `Kdasics` history separates four changes after upstream `dev_ksplit`:

1. `7e0db0c` `build: use DASICS SVF fork`
2. `dcf0ccf` `pdg: avoid leaking ConstantExpr instructions`
3. `e5d6e94` `pdg: skip tree nodes without debug types`
4. `37cb64a` `pdg: add verifier-safe NesCheck analysis mode`

The fixed LLVM 10.0.1 and CMake 3.18.4 build the pinned PDG/SVF. The tracked
upstream dummy fixture passes boundary, shared-data, DataAccessAnalysis, and
IDL generation. `-nescheck-analysis-only` avoids the known invalid signature
and instrumentation rewrite, and its output passes LLVM verification.

This mode also skips NesCheck's CCured pointer-classification loop. The emitted
IDL is therefore not evidence of singleton, sequence, or wild-pointer
classification. Decoupling read-only pointer classification from IR
instrumentation is tracked as Step 1 of
[`docs/design-principles.md`](design-principles.md).

## IDLC host build

IDLC `fb5fd25` adds the validated Python 3 parser-generation path without
changing `idl.peg`, AST/PGraph, name binding, or backend generation. `1c95c3d`
explicitly instantiates eight existing AST `clone<T>` specializations so fixed
Clang 10 emits the required symbols; it does not change clone behavior or IDL
semantics.

The pinned 2020 vcpkg and Abseil sources depend on historical transitive
includes and an older `SIGSTKSZ` type. The repository keeps all dependency
versions fixed and handles modern-host compatibility as follows:

- `scripts/bootstrap-idlc-deps.sh` builds the vcpkg tool and ports with fixed
  Clang 10 and the scoped compatibility include;
- `overlays/vcpkg/abseil/` preserves the pinned Abseil source and applies two
  explicit host-compatibility patches;
- compatibility flags are cleared before IDLC itself is compiled;
- the vcpkg submodule remains unmodified.

Dependency manifests and raw build logs are written below ignored `out/` and
may contain resolved host paths. They are diagnostic artifacts, not tracked
repository inputs.

## Python 2/3 parser oracle

The committed generator produces byte-identical parser sources under CPython
2.7.18 and the tested Python 3 interpreters from the unchanged grammar:

| output | lines | bytes | SHA-256 |
| --- | ---: | ---: | --- |
| `parser.h` | 37 | 841 | `dc01a41ce48f52c83b73ab03dfe98f0ebc310c6ba609fa3479466b807ce8f7bd` |
| `parser.cpp` | 15237 | 494648 | `60bb1d1905eb58d33d9f77af24dbffa170943775f7f0f2b1808eea3796a53a2d` |

The source-pinned Python 2 oracle and expected hashes are documented in
`tests/fixtures/idlc-parser-oracle/`. This proves equality for the pinned IDLC
grammar and generated C++ parser; it does not claim that every optional Vembyr
generator is Python 3 compatible.

## Original LVD glue baseline

`scripts/check-baseline.sh` performs the complete repository baseline:

1. check the tracked repository for host-specific path or identity leaks;
2. verify and build pinned PDG/SVF with LLVM 10;
3. analyze the fixed upstream dummy bitcode and verify the output IR;
4. build IDLC with the pinned dependency and host toolchain;
5. generate the scalar fixture's five LVD files;
6. preserve raw dummy IDL, apply one reviewed callback-name normalization to a
   copy, and generate/verify dummy LVD glue;
7. verify optional sibling integration commits without modifying their state.

Raw dummy IDL SHA-256 is
`da12bd770d9e968d639f0948f88107ecf3d447800733859f673da4fe81b00615`.
It names the `alloc_netdev_mqs` callback type `setup`, while the analyzed
callback definition and ops field use `dummy_setup`; unmodified IDLC therefore
rejects the raw file during name binding.

KSplit's published MSR flow likewise patches generated IDL before invoking
IDLC. The tracked `idlc-normalization.patch` performs only this callback-type
binding. It does not modify access annotations, object sizes, projections, or
function signatures.

The normalized IDL SHA-256 is
`703458bcf204ff3d725ab46164d28dc71f6d87fcf07f1f4f93906b5bb4808400`.
Expected hashes for `client.c`, `server.c`, `common.c`, `common.h`, and
`trampolines.lds.S` are tracked in
`tests/fixtures/upstream-dummy/lvd-output.sha256`.

Run:

```sh
./scripts/check-repository-portability.sh
./scripts/check-env.sh all
./scripts/check-baseline.sh
```

Generated files and logs remain under ignored `build/` and `out/`. A failed
stage preserves its diagnostics there and stops; scripts never hide invalid IR
with `-disable-verify`.

## Scope boundary

Passing this baseline proves that the pinned KSplit frontend and existing LVD
IDLC backend run reproducibly. The generated code still uses LVD/FIPC
marshal/shadow semantics; it is not DASICS glue or DASICS isolation evidence.
The next development stage is the separate DASICS Policy IR/backend MVP.
