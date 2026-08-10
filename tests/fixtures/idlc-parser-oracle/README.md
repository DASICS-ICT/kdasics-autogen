# IDLC parser Python 2/3 oracle

This fixture makes the Python compatibility audit reproducible against the
IDLC `Kdasics` branch. The comparison input is IDLC commit
`fb5fd25f1b3fa3f2e8c432124dae5fe6a76bf975` and its unchanged `idl.peg`, SHA-256
`3ffd43e046b1b5088936c331630866685ebda3219f6581ad5383d8116c8ad213`.

The Python 2 oracle is CPython 2.7.18 built outside the repository with
`--disable-shared --without-ensurepip`. Its official source archive is:

- URL: `https://www.python.org/ftp/python/2.7.18/Python-2.7.18.tar.xz`
- SHA-256: `b62c0e7937551d0cc02b8fd5cb0f544f9405bafc9a54d3808ed4594812edef43`
- detached-signature SHA-256:
  `7b38ac082f25db8814f7cb2dbf2db60cb5b20f1e9281104e54adba2ea7b0b9b0`
- verified signer fingerprint:
  `C01E1CAD5EA2C4F0B8E3571504C367C218ADD4FF` (Benjamin Peterson's Python
  2.7 release key)

The observed local `python2.7` binary SHA-256 was
`ede08fc817cc7eaca49bdf2804fd6211270bdfa344bf6c781747a9830ca7442d`.
This binary hash is evidence for the 2026-08-10 run, not a portable build pin;
the source hash and version are the recovery inputs.

`vembyr-python3-audit.patch` preserves the pre-commit audit patch that was used
to establish the first oracle. The formal IDLC commit contains those mechanical
build-path changes plus raw regex strings to remove Python 3 warnings. The
comparison script now runs the committed generator directly under both Python
2 and Python 3.

Run:

```sh
./scripts/build-python2-oracle.sh
KDASICS_PYTHON3_BIN=/usr/bin/python3.12 \
    ./scripts/check-idlc-parser-equivalence.sh
```

The reference run used Python 2.7.18, Python 3.12.3, and Python 3.13.13.
Both Python 3 versions produced outputs byte-identical to Python 2:

| output | lines | bytes | SHA-256 |
| --- | ---: | ---: | --- |
| `parser.h` | 37 | 841 | `dc01a41ce48f52c83b73ab03dfe98f0ebc310c6ba609fa3479466b807ce8f7bd` |
| `parser.cpp` | 15237 | 494648 | `60bb1d1905eb58d33d9f77af24dbffa170943775f7f0f2b1808eea3796a53a2d` |

This proves equality for the pinned IDLC grammar and generated C++ parser. It
does not prove that every optional Vembyr generator or non-ASCII grammar path
is Python 3 compatible, nor does it replace the later full IDLC/LVD output
regression.
