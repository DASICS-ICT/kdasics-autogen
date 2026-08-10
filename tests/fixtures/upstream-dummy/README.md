# Upstream dummy fixture

The tracked LLVM bitcode and `liblcd_funcs.txt` are the fixed public KSplit
dummy control input. `manifest.sha256` covers those analysis inputs and
`SOURCE.md` records their provenance.

`run-upstream-dummy.sh` deterministically emits raw `kernel.idl` with SHA-256
`da12bd770d9e968d639f0948f88107ecf3d447800733859f673da4fe81b00615`.
The raw analysis names the `alloc_netdev_mqs` callback type `setup`, although
the callback definition and the `rtnl_link_ops.setup` field use
`dummy_setup`. IDLC therefore rejects the raw file during name binding.

KSplit's published MSR end-to-end flow likewise applies a reviewed manual IDL
patch before invoking IDLC. `idlc-normalization.patch` records the corresponding
single dummy correction: bind that argument to the already analyzed
`dummy_setup` callback type. It does not change access annotations, object
sizes, projections, or function signatures. `run-idlc-dummy.sh` preserves both
raw and normalized files and refuses unexpected raw hashes or fuzzy patching.

`lvd-output.sha256` pins the five original LVD backend outputs. These hashes are
a regression oracle for the current environment, not evidence that LVD glue is
appropriate for DASICS.
