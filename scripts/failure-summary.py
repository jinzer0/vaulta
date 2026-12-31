"""Emit only source-defined test IDs for recognized verify.sh failure records."""
import ast
from pathlib import Path
import re
import sys


def release_failures(lines):
    # Discovery imports test files as top-level modules. Read, never import them.
    headers = {}
    for path in Path("tests").glob("test_*.py"):
        if not re.fullmatch(r"test_\w+", path.stem, re.ASCII):
            continue
        for cls in ast.parse(path.read_bytes()).body:
            if not isinstance(cls, ast.ClassDef) or not cls.name.isascii():
                continue
            owner = f"{path.stem}.{cls.name}"
            for method in cls.body:
                if not isinstance(method, ast.FunctionDef) or not re.fullmatch(
                        r"test_\w+", method.name, re.ASCII):
                    continue
                name = f"{owner}.{method.name}"
                # unittest versions differ on whether the method is repeated.
                for location in (owner, name):
                    for kind in ("FAIL", "ERROR"):
                        headers[f"{kind}: {method.name} ({location})"] = f"{kind} {name}"

    for line in lines:
        # Drop any subtest parameters or message after the parent test ID.
        header, end, suffix = line.partition(")")
        if end and (not suffix or suffix.startswith((" (", " ["))):
            record = headers.get(header + end)
            if record:
                yield record


def rust_failures(lines):
    # Stable cargo test uses libtest text. Only recognize the workspace's
    # direct #[test] declarations and known module layouts.
    names = {}
    for pattern, prefix in (("tests/*.rs", ""), ("src/tests.rs", "tests::"),
                            ("src/main.rs", "tests::"), ("src/socket.rs", "socket::tests::")):
        for path in Path("crates").glob("*/" + pattern):
            for function in re.findall(r"(?m)^[ \t]*#\[test\]\s+fn (\w+)\(",
                                       path.read_text(), re.ASCII):
                name = prefix + function
                names[f"test {name} ... FAILED"] = name

    failed = {}
    summary = None
    for line in lines:
        if line in names:
            name = names[line]
            failed["    " + name] = name
        elif line == "failures:":
            summary = []
        elif line.startswith("test result: "):
            if summary and line.startswith("test result: FAILED."):
                for name in summary:
                    yield f"FAIL {name}"
            failed.clear()
            summary = None
        elif summary is not None and line in failed:
            summary.append(failed[line])
        elif line and not line.startswith("    "):
            summary = None


if __name__ == "__main__":
    parser = {"Rust": rust_failures, "release controls": release_failures}[sys.argv[1]]
    lines = Path(sys.argv[2]).read_bytes().decode("utf-8", "replace").split("\n")
    for record in dict.fromkeys(parser(lines)):
        print(record)
