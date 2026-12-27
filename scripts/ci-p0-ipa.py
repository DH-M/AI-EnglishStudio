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

from p1_ci_context import CONFIG, REPO, authorized_event

REF = CONFIG["candidateRef"]
APP_EXECUTABLE = CONFIG["product"]
APP = APP_EXECUTABLE + ".app"
IPA = CONFIG["ipa"]
BUNDLE = CONFIG["bundle"]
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


def main(argv=()) -> None:
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_bytes())
    experience = list(argv) == ["--experience"]
    if argv and not experience:
        raise PackageError("unknown packaging mode")
    from p1_ci_context import p42_mode
    if sys.platform != "darwin" or (experience and not (p42_mode(os.environ,event)=="experience" and
            os.environ.get("GITHUB_JOB")=="experience")) or (not experience and not authorized_event(os.environ, event, package=True)):
        raise PackageError("no authorized exact packaging event")
    # Verify directly from official run/job/artifact metadata again at packaging;
    # the Linux preflight result is not a local-file authorization bypass.
    from p42_build import verify_from_environment, VerificationError
    try:
        if experience:
            from phase12_focused import verify_experience
            verification = verify_experience()  # re-fetch and validate the official proof immediately before packaging
        else:
            verification = verify_from_environment()
    except (VerificationError, OSError, ValueError, KeyError, TypeError, AttributeError, zipfile.BadZipFile) as exc:
        raise PackageError("trusted same-SHA verification unavailable; refused") from exc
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
    app = root / CONFIG["deviceDerived"] / "Build" / "Products" / "Release-iphoneos" / APP
    entries, code = app_tree(app)
    with (app / "Info.plist").open("rb") as f:
        info = plistlib.load(f)
    minimum = info.get("MinimumOSVersion")
    if (
        info.get("DTPlatformName") != "iphoneos" or info.get("CFBundleIdentifier") != BUNDLE
        or info.get("CFBundleExecutable") != APP_EXECUTABLE
        or minimum != CONFIG["minimumOS"] or info.get("CFBundleVersion") != CONFIG["build"]
        or info.get("CFBundleShortVersionString") != CONFIG["version"]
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
        filename = "AI-English-Studio-Course-AI-Experience-unsigned.ipa" if experience else IPA
        archive = validated / filename
        run("/usr/bin/ditto", "-c", "-k", "--norsrc", "--keepParent", str(payload), str(archive))
        check_archive(archive, entries)
        run(sys.executable, "scripts/p1-assets.py", "verify-ipa", str(archive))
        with archive.open("rb") as f:
            checksum = digest(f)
        (validated / f"{filename}.sha256").write_text(f"{checksum}  {filename}\n", encoding="ascii")
        from course_ai_identity import validate_ipa
        from p1_assets import rules
        identity=validate_ipa(archive,sha,rules(Path(__file__).resolve().parents[1]))
        if identity!=json.loads((root/CONFIG["evidence"]/"course-ai-device.json").read_bytes()):
            raise PackageError("signed, mixed-source or non-course output; refused")
        # Separate builds may have different Mach-O UUIDs. Bind the actual C binary
        # to its device output; all source, package, resource and toolchain identities must match B.
        if experience:
            from p42_build import check_course_identity
            check_course_identity(identity,sha,len(rules(Path(__file__).resolve().parents[1])))
            if states!={"unsigned"} or sdk!="18.5":
                raise PackageError("expected unsigned experience package and pinned device SDK")
        else:
            full=verification["fullCourseIdentity"]
            if {k:v for k,v in full.items() if k!="executableSha256"}!={k:v for k,v in identity.items() if k!="executableSha256"}:
                raise PackageError("official Full and Candidate package identity mismatch")
        manifest = {
            "hostKind":identity["hostKind"], "scheme":identity["scheme"], "sourceShort":identity["sourceShort"],
            "courseIdentity":identity, "executableSha256":identity["executableSha256"],
            "schemaVersion": 1, "sourceSha": sha, "repository": REPO, "ref": REF,
            "runId": run_id, "runAttempt": attempt, "filename": filename, "sha256": checksum,
            "sizeBytes": archive.stat().st_size, "bundleId": BUNDLE, "platform": "iphoneos",
            "architectures": ["arm64"], "minimumOSVersion": minimum,
            "signing": "linker-ad-hoc" if "linker-ad-hoc" in states else "unsigned",
            "requiresLocalSigning": True, "xcodeVersion": "16.4", "xcodeBuild": "16F6",
            "marketingVersion": info["CFBundleShortVersionString"], "buildNumber": info["CFBundleVersion"],
            "sdkVersion": sdk, "packageFiles": len(entries), "verification": verification,
        }
        if experience:
            from phase12_focused import unverified_inventory
            manifest.update({"artifactKind":"focused-experience-only","formalCandidate":False,"fullVerified":False,
                             "notVerified":verification["notVerified"],"notVerifiedInventory":unverified_inventory(),"includedReleaseChecks":["iphoneos device identity",
                             "ARM64 executable, no Apple signature/profile","resource bytes and inventory","IPA CRC and SHA256"]})
        (validated / "package.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
        (validated / "BUILD-AND-INSTALL.txt").write_text(
            (("EXPERIENCE ONLY, NOT A FULL-VERIFIED CANDIDATE. Not verified: "
              + "; ".join(verification["notVerified"]) + "\n") if experience else "AI English Studio unsigned iPhoneOS candidate\n")
            + f"Source SHA: {sha}\nPackaging Run: {run_id} (attempt {attempt})\n"
            + ("Focused" if experience else "Full") + f" Verification Run: {verification['runId']} (attempt {verification['runAttempt']})\n"
            f"Bundle: {BUNDLE}; {manifest['marketingVersion']} ({manifest['buildNumber']}); ARM64\n"
            f"SHA-256: {checksum}\n"
            "Verify the checksum before local signing. Use the same existing local signing identity for an upgrade.\n"
            "Do not uninstall or erase existing learning data. No signing or physical-device test occurred in CI.\n",
            encoding="utf-8")
        out = root / ("course-ai-experience-ipa" if experience else CONFIG["ipaDirectory"])
        if out.exists():
            raise PackageError("refusing to replace previously published IPA artifacts")
        validated.rename(out)
    print("Verified unsigned arm64 iPhone IPA; local signing is required. No device was connected.")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (PackageError, KeyError, OSError, ValueError, RuntimeError, zipfile.BadZipFile) as exc:
        message = str(exc) if isinstance(exc, PackageError) else "invalid build product or runner evidence"
        print(f"Unsigned IPA packaging failed: {message}", file=sys.stderr)
        raise SystemExit(1)
