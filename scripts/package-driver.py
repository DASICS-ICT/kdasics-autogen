#!/usr/bin/env python3
"""Generic KDASICS driver packager.

Combines PDG analysis outputs, Clang JSON AST metadata (ops-table initializers,
callback C return/parameter typedefs, mutable driver globals), and a minimal
declarative policy file, then invokes `idlc --dasics` and prepares Kbuild for
separate compilation and linking of the unmodified driver + trusted glue.
"""
import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys

sys.dont_write_bytecode = True


def read_lines(path: Path):
    if not path.is_file():
        return []
    return [line.strip() for line in path.read_text().splitlines() if line.strip()]


def unwrap_expr(node):
    while node.get("kind") in {"ImplicitCastExpr", "ParenExpr"} or (
        node.get("kind") == "UnaryOperator" and node.get("opcode") == "&"
    ):
        inner = node.get("inner", [])
        if len(inner) != 1:
            break
        node = inner[0]
    return node


def extract_initializer_value(expr, driver_funcs):
    node = unwrap_expr(expr)
    kind = node.get("kind")
    if kind == "DeclRefExpr":
        decl = node.get("referencedDecl", {})
        name = decl.get("name", "")
        if decl.get("kind") == "FunctionDecl":
            return ("callback" if name in driver_funcs else "kernel"), name
        return "literal", name
    if kind == "StringLiteral":
        return "literal", node["value"]
    if kind == "IntegerLiteral":
        return "literal", str(node["value"])
    if kind == "CharacterLiteral":
        return "literal", str(node["value"])
    if kind == "CXXBoolLiteralExpr":
        return "literal", "true" if node.get("value") else "false"
    raise ValueError(f"unsupported ops-table field initializer kind: {kind}")


def collect_direct_callees(ast):
    callees = set()

    def walk(node):
        if isinstance(node, dict):
            if node.get("kind") == "CallExpr":
                inner = node.get("inner", [])
                if inner:
                    fn = unwrap_expr(inner[0])
                    if fn.get("kind") == "DeclRefExpr":
                        decl = fn.get("referencedDecl", {})
                        if decl.get("kind") == "FunctionDecl":
                            callees.add(decl.get("name", ""))
            for child in node.get("inner", []):
                walk(child)

    walk(ast)
    return callees


def extract_helper_decls(helpers_c: Path, imported_funcs: set):
    if not helpers_c.is_file():
        return []
    text = helpers_c.read_text()
    decls = []
    # Match top-level C function definitions in kdasics_kernel_helpers.c
    pattern = re.compile(
        r"^([A-Za-z_][\w\s\*]*?)\b(kdasics_\w+)\s*\(([^)]*)\)\s*\{", re.M
    )
    for m in pattern.finditer(text):
        ret_ty = " ".join(m.group(1).split())
        name = m.group(2)
        params = " ".join(m.group(3).split())
        if name in imported_funcs:
            decls.append(f"extern {ret_ty} {name}({params});")
    return decls


def derive_ast_policy(ast, pdg_dir: Path, helpers_c: Path):
    driver_funcs = set(read_lines(pdg_dir / "driver_funcs"))
    exported_funcs = set(read_lines(pdg_dir / "exported_funcs"))
    imported_funcs = set(read_lines(pdg_dir / "imported_funcs"))
    op_tags = set(read_lines(pdg_dir / "global_op_struct_names"))
    mutable_globals = set(read_lines(pdg_dir / "driver_globalvar_names"))

    decls = ast.get("inner", [])
    records = {
        n["name"]: n
        for n in decls
        if n.get("kind") == "RecordDecl"
        and n.get("completeDefinition")
        and n.get("name") in op_tags
    }
    direct_callees = collect_direct_callees(ast)

    lines = []
    ops_var_names = set()
    kernel_ops_funcs = set()

    # 1. Extract ops table definitions and their initializers
    for var in decls:
        if var.get("kind") != "VarDecl" or "init" not in var:
            continue
        qual = var.get("type", {}).get("qualType", "")
        desug = var.get("type", {}).get("desugaredQualType", qual)
        is_const = desug.startswith("const ")
        tag = desug.removeprefix("const ").removeprefix("struct ").strip()
        if tag not in op_tags or tag not in records:
            continue
        var_name = var["name"]
        ops_var_names.add(var_name)
        fields = [f for f in records[tag].get("inner", []) if f.get("kind") == "FieldDecl"]
        init_nodes = [c for c in var.get("inner", []) if c.get("kind") == "InitListExpr"]
        if not init_nodes:
            continue
        init = init_nodes[-1]
        values = init.get("inner", [])
        if len(fields) != len(values):
            raise ValueError(f"{var_name}: initializer length {len(values)} != record fields {len(fields)}")
        lines.append(f"ops_table {tag} {var_name} {'const' if is_const else 'mutable'}")
        for field, expr in zip(fields, values):
            if expr.get("kind") == "ImplicitValueInitExpr":
                continue
            fkind, val = extract_initializer_value(expr, driver_funcs)
            lines.append(f"ops_field {var_name} {field['name']} {fkind} {val}")
            if fkind == "kernel":
                kernel_ops_funcs.add(val)

    # 2. Skip client stubs for kernel functions that are only referenced in ops tables (never called directly)
    for kfn in sorted(kernel_ops_funcs):
        if kfn in imported_funcs and kfn not in direct_callees:
            lines.append(f"skip_client_stub {kfn}")

    # 3. Extract exact C return/param typedefs for callbacks and imported services
    fn_decls = {}
    for node in decls:
        if node.get("kind") == "FunctionDecl" and node.get("name"):
            name = node["name"]
            # Prefer definitions over forward declarations
            if name not in fn_decls or any(c.get("kind") == "CompoundStmt" for c in node.get("inner", [])):
                fn_decls[name] = node

    for fn_name in sorted(exported_funcs | imported_funcs):
        node = fn_decls.get(fn_name)
        if not node:
            continue
        ftype = node.get("type", {}).get("qualType", "")
        ret_str = ftype.split("(", 1)[0].strip()
        if ret_str and ret_str not in {"void", "int", "unsigned int", "long", "unsigned long", "u64", "s64", "bool"}:
            # Keep exact typedefs like netdev_tx_t, size_t, struct net_device *, etc.
            # Strip kernel address-space attributes like __percpu for standard C cast compatibility if needed
            lines.append(f"return_type {fn_name} {ret_str}")
        params = [c for c in node.get("inner", []) if c.get("kind") == "ParmVarDecl"]
        for idx, p in enumerate(params):
            ptype = p.get("type", {}).get("qualType", "")
            # Preserve const qualifiers / exact pointer types for C compilation with -Werror=incompatible-pointer-types
            if "const " in ptype or "[]" in ptype or "**" in ptype or "__percpu" in ptype:
                clean_ty = ptype.replace(" *[]", " **").replace("[]", " *").strip()
                lines.append(f"param_type {fn_name} {idx} {clean_ty}")

    # 4. Extract mutable driver globals (excluding ops tables and kernel module metadata)
    for var in decls:
        if var.get("kind") != "VarDecl":
            continue
        name = var.get("name", "")
        if name not in mutable_globals or name in ops_var_names:
            continue
        if name.startswith("__UNIQUE_ID_") or name.startswith("__param_"):
            continue
        qtype = var.get("type", {}).get("qualType", "")
        if qtype.startswith("const "):
            continue
        lines.append(f"global_var {name} sizeof({qtype}) rw")

    # 5. Helper forward declarations for redirected kdasics_* inline helpers
    for decl in extract_helper_decls(helpers_c, imported_funcs):
        lines.append(f"helper_decl {decl}")

    return lines


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--idlc", type=Path, required=True)
    parser.add_argument("--analysis", type=Path, required=True, help="output dir of scripts/analyze-driver.sh")
    parser.add_argument("--driver", type=Path, required=True, help="path to unmodified driver .c source")
    parser.add_argument("--policy", type=Path, required=True, help="minimal declarative policy file")
    parser.add_argument("--out", type=Path, required=True, help="fresh output directory")
    parser.add_argument("--module", required=True, help="isolated module name (e.g. dummy)")
    parser.add_argument("--service-base", required=True, help="base maincall service ID (e.g. 0x44550000)")
    parser.add_argument("--extra-glue-c", type=Path, action="append", default=[], help="extra trusted C files for glue")
    parser.add_argument("--extra-inc", type=Path, action="append", default=[], help="extra include dirs for Kbuild")
    parser.add_argument("--boundary-dir", type=Path, required=True, help="path to repo boundary/ directory")
    args = parser.parse_args()

    out = args.out.resolve()
    if out.exists():
        raise SystemExit(f"output directory already exists: {out}")
    out.mkdir(parents=True)

    pdg_dir = args.analysis.resolve() / "pdg"
    ast = json.loads((args.analysis.resolve() / "driver.ast.json").read_text())
    helpers_c = args.boundary_dir.resolve() / "kdasics_kernel_helpers.c"

    derived = derive_ast_policy(ast, pdg_dir, helpers_c)
    full_policy_lines = [
        f"module {args.module}",
        f"service_base {args.service_base}",
        "# --- User minimal policy ---",
        args.policy.read_text().strip(),
        "# --- Auto-derived from Clang AST & PDG ---",
        *derived,
    ]
    full_policy = out / "merged.policy"
    full_policy.write_text("\n".join(full_policy_lines) + "\n")

    gen_dir = out / "generated"
    subprocess.run(
        [str(args.idlc.resolve()), "--dasics", str(full_policy), str(pdg_dir / "kernel.idl"), str(gen_dir)],
        check=True,
    )

    # Prepare Kbuild directory with symlink to unmodified driver source (0 edits!)
    kbuild_dir = out / "module"
    kbuild_dir.mkdir()
    driver_src = args.driver.resolve()
    (kbuild_dir / "driver_orig.c").symlink_to(driver_src)
    for fname in ("dasics_abi.h", "dasics_gate.S", "dasics_client.c", "dasics_glue.c"):
        shutil.copyfile(gen_dir / fname, kbuild_dir / fname)

    glue_objs = ["dasics_glue.o"]
    if any(f.startswith("kdasics_") for f in read_lines(pdg_dir / "imported_funcs")):
        shutil.copyfile(helpers_c, kbuild_dir / "kdasics_kernel_helpers.c")
        glue_objs.append("kdasics_kernel_helpers.o")

    for extra in args.extra_glue_c:
        dest_name = extra.name
        shutil.copyfile(extra.resolve(), kbuild_dir / dest_name)
        glue_objs.append(Path(dest_name).with_suffix(".o").name)

    boundary_inc = args.boundary_dir.resolve() / "include"
    extra_inc_flags = " ".join(f"-I{p.resolve()}" for p in args.extra_inc)
    kbuild = [
        f"LINUXINCLUDE := -I{boundary_inc} $(LINUXINCLUDE)",
        f"obj-m := {args.module}.o {args.module}_glue.o",
        f"{args.module}-y := driver_orig.o dasics_client.o dasics_gate.o",
        f"{args.module}_glue-y := {' '.join(glue_objs)}",
        f"ccflags-y += -fPIC -fno-jump-tables -fno-asynchronous-unwind-tables -fno-unwind-tables {extra_inc_flags}".rstrip(),
        "CFLAGS_driver_orig.o := -D__KDASICS_ISOLATED__",
        "CFLAGS_dasics_glue.o := -Werror=incompatible-pointer-types",
    ]
    (kbuild_dir / "Kbuild").write_text("\n".join(kbuild) + "\n")
    print(f"[kdasics] packaged module build directory: {kbuild_dir}")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        raise SystemExit(f"package-driver failed: {exc}")
