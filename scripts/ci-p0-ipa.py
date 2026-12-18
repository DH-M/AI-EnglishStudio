#!/usr/bin/env python3
"""Build an unsigned IPA from the already-verified Release-iphoneos product."""
from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import plistlib
import re
import stat
import subprocess
import sys
import tempfile
import zipfile

REPO = "DH-M/AI-EnglishStudio"
REF = "refs/heads/spike/p0-ios"
APP = "EnglishStudioSpike.app"
APP_EXECUTABLE = "EnglishStudioSpike"
IPA = "AI-English-Studio-P0-unsigned.ipa"
BUNDLE = "com.dhm.aienglishstudio.spike"
ARCHIVE_ROOT = f"Payload/{APP}"
SENSITIVE_PARTS = {"__macosx", "_codesignature", "sc_info", "coderesources", ".ds_store"}
SENSITIVE_EXTENSIONS = {
    ".mobileprovision", ".provisionprofile", ".p12", ".pfx", ".cer", ".crt",
    ".der", ".pem", ".key", ".p8", ".p7b", ".jks", ".entitlements",
}
MACHO_MAGICS = set(map(bytes.fromhex, (
    "feedface", "cefaedfe", "feedfacf", "cffaedfe",
    "cafebabe", "bebafeca", "cafebabf", "bfbafeca",
)))


class PackageError(RuntimeError):
    pass


def digest(stream) -> str:
    return hashlib.file_digest(stream, "sha256").hexdigest()


def check_path(parts: tuple[str, ...]) -> None:
    for p in parts:
        if (
            not p or p in {".", ".."} or any(c in p for c in "\\:\0")
            or p != p.strip() or p.casefold() in SENSITIVE_PARTS
            or PurePosixPath(p.casefold()).suffix in SENSITIVE_EXTENSIONS
        ):
            raise PackageError("unexpected or signing-related file in the app / IPA")


def app_tree(app: Path) -> tuple[dict[str, str], list[Path]]:
    if not app.is_dir() or app.is_symlink():
        raise PackageError("Release-iphoneos app not found")
    entries, code, seen = {}, [], set()
    for path in sorted(app.rglob("*")):
        parts = path.relative_to(app).parts
        check_path(parts)
        name = f"{ARCHIVE_ROOT}/" + "/".join(parts)
        if name.casefold() in seen:
            raise PackageError("case-insensitive duplicate in the app")
        seen.add(name.casefold())
        mode = path.lstat().st_mode
        if stat.S_ISDIR(mode):
            continue
        if not stat.S_ISREG(mode):
            raise PackageError("app contains a symbolic link or special file")
        with path.open("rb") as stream:
            if stream.read(4) in MACHO_MAGICS:
                code.append(path)
            stream.seek(0)
            entries[name] = digest(stream)
    if not {f"{ARCHIVE_ROOT}/Info.plist", f"{ARCHIVE_ROOT}/{APP_EXECUTABLE}"} <= entries.keys():
        raise PackageError("app is missing Info.plist or executable")
    if app / APP_EXECUTABLE not in code:
        raise PackageError("app executable is not a Mach-O binary")
    return entries, code


def check_archive(ipa: Path, entries: dict[str, str]) -> None:
    seen, actual = set(), {}
    with zipfile.ZipFile(ipa) as archive:
        for entry in archive.infolist():
            name = entry.filename
            parts = tuple(name.removesuffix("/").split("/"))
            check_path(parts)
            is_dir = entry.is_dir()
            mode = stat.S_IFMT(entry.external_attr >> 16)
            if (
                name.casefold() in seen or entry.flag_bits & 1
                or mode not in {0, stat.S_IFDIR if is_dir else stat.S_IFREG}
                or (parts[:2] != ("Payload", APP) and not (is_dir and parts == ("Payload",)))
            ):
                raise PackageError("unexpected, duplicate, encrypted or special IPA entry")
            seen.add(name.casefold())
            if not is_dir:
                if name not in entries:
                    raise PackageError("IPA includes a file not in the verified app")
                with archive.open(entry) as stream:
                    actual[name] = digest(stream)
        if actual != entries or archive.testzip() is not None:
            raise PackageError("IPA payload differs from the built app or failed CRC validation")


def run(*args: str, checked=True) -> subprocess.CompletedProcess:
    try:
        result = subprocess.run(
            args, stdin=subprocess.DEVNULL, capture_output=True, text=True,
            timeout=45, check=False, env=os.environ | {"LC_ALL": "C"},
        )
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise PackageError(f"unable to run {Path(args[0]).name}") from exc
    if checked and result.returncode != 0:
        raise PackageError(f"{Path(args[0]).name} failed during packaging (exit {result.returncode})")
    return result


def signing_state(result: subprocess.CompletedProcess) -> str:
    # Read-only codesign inspection. A linker-produced ad-hoc code directory has
    # no Apple certificate or team; no signing command is ever invoked.
    output = result.stdout + "\n" + result.stderr
    if result.returncode == 1 and re.search(r": code object is not signed at all\s*$", output):
        return "unsigned"
    if (
        result.returncode == 0 and re.search(r"^Signature=adhoc$", output, re.M)
        and not re.search(r"^Authority=", output, re.M)
        and all(t.strip().lower() == "not set" for t in re.findall(r"^TeamIdentifier=(.+)$", output, re.M))
    ):
        return "linker-ad-hoc"
    raise PackageError("unexpected, Apple-signed or unidentifiable code signature")


def verify_macho(path: Path) -> str:
    arches = run("xcrun", "lipo", "-archs", str(path)).stdout.split()
    builds = run("xcrun", "vtool", "-show-build", str(path)).stdout
    if arches != ["arm64"] or re.findall(r"^\s*platform\s+(\w+)\s*$", builds, re.M) != ["IOS"]:
        raise PackageError("expected arm64 iPhoneOS Mach-O code, not a simulator or other platform")
    commands = run("xcrun", "otool", "-l", str(path)).stdout
    if any(int(x) != 0 for x in re.findall(r"^\s*cryptid\s+(\d+)\s*$", commands, re.M)):
        raise PackageError("encrypted Mach-O payload")
    return signing_state(run("codesign", "--display", "--verbose=4", str(path), checked=False))


def main() -> None:
    expected = {
        "GITHUB_ACTIONS": "true", "RUNNER_OS": "macOS", "RUNNER_ENVIRONMENT": "github-hosted",
        "GITHUB_REPOSITORY": REPO, "GITHUB_REF": REF, "GITHUB_JOB": "simulator",
    }
    if sys.platform != "darwin" or any(os.environ.get(k) != v for k, v in expected.items()):
        raise PackageError("IPA packaging is restricted to the authorized private GitHub macOS job")
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_bytes())
    if not (event.get("repository", {}).get("private") is True and (
        (os.environ.get("GITHUB_EVENT_NAME") == "push" and
         "[p0-ipa]" in (event.get("head_commit") or {}).get("message", "").casefold())
        or (os.environ.get("GITHUB_EVENT_NAME") == "workflow_dispatch" and
            (event.get("inputs") or {}).get("unsigned_ipa") in (True, "true"))
    )):
        raise PackageError("no matching opt-in to package this private build")
    sha = os.environ["GITHUB_SHA"]
    run_id, attempt = os.environ["GITHUB_RUN_ID"], os.environ["GITHUB_RUN_ATTEMPT"]
    if (
        not re.fullmatch("[0-9a-f]{40}", sha)
        or run("git", "rev-parse", "HEAD").stdout.strip() != sha
        or not all(re.fullmatch("[0-9]+", value) for value in (run_id, attempt))
    ):
        raise PackageError("could not attest the checked-out source commit")
    root = Path(os.environ["RUNNER_TEMP"])
    if not root.is_absolute() or not root.is_dir():
        raise PackageError("expected an isolated Actions temporary directory")
    app = root / "p0-device" / "Build" / "Products" / "Release-iphoneos" / APP
    entries, code = app_tree(app)
    with (app / "Info.plist").open("rb") as f:
        info = plistlib.load(f)
    minimum = info.get("MinimumOSVersion")
    if (
        info.get("DTPlatformName") != "iphoneos" or info.get("CFBundleIdentifier") != BUNDLE
        or info.get("CFBundleExecutable") != APP_EXECUTABLE
        or type(minimum) is not str or not re.fullmatch(r"\d+\.\d+(?:\.\d+)?", minimum)
    ):
        raise PackageError("app plist is not the expected unsigned iPhone project")
    states = {verify_macho(binary) for binary in code}
    signing_state(run("codesign", "--display", "--verbose=4", str(app), checked=False))
    sdk = run("xcrun", "--sdk", "iphoneos", "--show-sdk-version").stdout.strip()
    xcode = run("xcodebuild", "-version").stdout.splitlines()
    if xcode != ["Xcode 16.4", "Build version 16F6"] or not re.fullmatch(r"\d+\.\d+(?:\.\d+)?", sdk):
        raise PackageError("unexpected toolchain when packaging iPhoneOS app")

    with tempfile.TemporaryDirectory(prefix="p0-ipa-stage-", dir=root) as tmp:
        stage = Path(tmp)
        payload = stage / "Payload"
        payload.mkdir()
        run("/usr/bin/ditto", "--norsrc", str(app), str(payload / APP))
        validated = stage / "verified"
        validated.mkdir()
        archive = validated / IPA
        run("/usr/bin/ditto", "-c", "-k", "--norsrc", "--keepParent", str(payload), str(archive))
        check_archive(archive, entries)
        with archive.open("rb") as f:
            checksum = digest(f)
        (validated / f"{IPA}.sha256").write_text(f"{checksum}  {IPA}\n", encoding="ascii")
        manifest = {
            "schemaVersion": 1, "sourceSha": sha, "repository": REPO, "ref": REF,
            "runId": run_id, "runAttempt": attempt, "filename": IPA, "sha256": checksum,
            "sizeBytes": archive.stat().st_size, "bundleId": BUNDLE, "platform": "iphoneos",
            "architectures": ["arm64"], "minimumOSVersion": minimum,
            "signing": "linker-ad-hoc" if "linker-ad-hoc" in states else "unsigned",
            "requiresLocalSigning": True, "xcodeVersion": "16.4", "xcodeBuild": "16F6",
            "sdkVersion": sdk, "packageFiles": len(entries),
        }
        (validated / "package.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
        out = root / "p0-unsigned-ipa"
        if out.exists():
            raise PackageError("refusing to replace previously published IPA artifacts")
        validated.rename(out)
    print("Verified unsigned arm64 iPhone IPA; local signing is required. No device was connected.")


if __name__ == "__main__":
    try:
        main()
    except (PackageError, KeyError, OSError, ValueError, RuntimeError, zipfile.BadZipFile) as exc:
        message = str(exc) if isinstance(exc, PackageError) else "invalid build product or runner evidence"
        print(f"P0 IPA packaging failed: {message}", file=sys.stderr)
        raise SystemExit(1)
