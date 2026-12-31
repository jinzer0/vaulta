"""Emit only fixed stages or source-defined test IDs for verify.sh failures."""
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

    yield from libtest_failures(lines, names)


def ignored_test_names(path):
    return re.findall(r'(?m)^#\[test\]\s+#\[ignore(?: = "[^"\n]*")?\]\s+fn (\w+)\(',
                      path.read_text(), re.ASCII)


def loopback_git_failures(lines):
    targets = (
        ("crates/ssh-agent/tests/interop.rs", ("git_remote",)),
        ("crates/vault-cli/tests/ssh.rs", ("vault_git_remote", "vault_certificate_after_reopen")),
    )
    names = {}
    for source, allowed in targets:
        for name in ignored_test_names(Path(source)):
            if name in allowed:
                names[f"test {name} ... FAILED"] = name

    result = (r"test result: FAILED\. [0-9]+ passed; [1-9][0-9]* failed; "
              r"[0-9]+ ignored; [0-9]+ measured; [0-9]+ filtered out"
              r"(?:; finished in [0-9]+\.[0-9]{2}s)?\Z")
    start = 0
    for index, line in enumerate(lines):
        if not line.startswith("test result: "):
            continue
        report = lines[start:index + 1]
        start = index + 1
        for failure in libtest_failures(report, names, result):
            diagnostic = vault_git_diagnostic(report, failure.removeprefix("FAIL "))
            if diagnostic:
                failure += f" [{diagnostic}]"
            yield failure


def vault_git_diagnostic(lines, test):
    labels_by_test = {
        "vault_git_remote": ("setup", "commit signing", "read HEAD", "approved remote",
                             "lock during approval", "locked remote", "reopen vault", "reopened remote"),
        "vault_certificate_after_reopen": (
            "setup", "commit signing", "certificate authority",
            "valid certificate import", "valid certificate reopen", "valid certificate metadata",
            "valid certificate list", "valid certificate remote", "expired certificate import",
            "expired certificate reopen", "expired certificate metadata", "expired certificate list",
            "expired certificate remote",
        ),
    }
    labels = labels_by_test.get(test)
    if labels is None:
        return None
    phases = {f"Vaulta Git fixture phase: {label}": label for label in labels}
    reasons = {f"Vaulta Git fixture reason: {label}": label for label in
               ("child timeout", "unexpected approval", "approval mismatch", "child exit mismatch")}
    in_test = False
    in_stderr = False
    phase = None
    reason = None
    for line in lines:
        if line.startswith("---- ") or line == "failures:":
            in_test = line == f"---- {test} stdout ----"
            in_stderr = False
        elif in_test and line == "    stderr:":
            in_stderr = True
        elif in_stderr and line.startswith("    "):
            message = line.lstrip(" ")
            if message in phases:
                phase = phases[message]
                reason = None
            else:
                detail = message.removeprefix("assertion `left == right` failed: ")
                reason = reasons.get(detail, reason)
    if phase and reason:
        return f"{phase} / {reason}"
    return phase


def libtest_failures(lines, names, failed_result=r"test result: FAILED\."):
    result = re.compile(failed_result)
    failed = {}
    summary = None
    for line in lines:
        if line in names:
            name = names[line]
            failed["    " + name] = name
            summary = None
        elif line == "failures:":
            summary = []
        elif line.startswith("test result: "):
            if summary and result.match(line):
                for name in summary:
                    yield f"FAIL {name}"
            failed.clear()
            summary = None
        elif summary is not None and line in failed:
            summary.append(failed[line])
        elif line and not line.startswith("    "):
            summary = None


def final_stage(lines, prefix, stages):
    # Only the EXIT trap's final, complete record identifies the failed stage.
    if len(lines) < 2 or lines[-1]:
        return None
    return next((stage for stage in stages if lines[-2] == f"{prefix}: {stage}"), None)


def writer_failures(lines):
    stage = final_stage(lines, "KDBX stage", (
        "setup", "MacPass signature", "MacPass version", "KeePassKit version",
        "MacPass probe build", "KeePassXC lookup", "KeePassXC version", "matrix", "external tests",
    ))
    if not stage:
        return
    yield f"FAIL KDBX {stage}"
    if stage == "external tests":
        ignored = ignored_test_names(Path("crates/vault-core/tests/external.rs"))
        yield from libtest_failures(lines, {f"test {name} ... FAILED": name for name in ignored})


def app_build_failures(lines):
    stage = final_stage(lines, "Vaulta app stage", (
        "Rust standard-library notice", "UniFFI bridge", "Rust helpers", "Swift application",
        "Bundle files", "Third-party notices", "Swift resources", "Ad-hoc signing",
        "Signature verification", "Bundle publication", "Staging cleanup",
    ))
    if stage:
        yield f"FAIL app bundle {stage}"


if __name__ == "__main__":
    parser = {"Rust": rust_failures, "release controls": release_failures,
              "KDBX writers": writer_failures, "loopback Git": loopback_git_failures,
              "UniFFI and app bundle": app_build_failures}[sys.argv[1]]
    lines = Path(sys.argv[2]).read_bytes().decode("utf-8", "replace").split("\n")
    for record in dict.fromkeys(parser(lines)):
        print(record)
