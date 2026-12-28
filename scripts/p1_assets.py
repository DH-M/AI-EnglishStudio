#!/usr/bin/env python3
"""Stage approved built-in files only; validate both the actual Release .app and the final IPA."""
import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import stat
import subprocess
import sys
from tempfile import NamedTemporaryFile
import unicodedata
import zipfile

ROOT = Path(__file__).resolve().parents[1]
MIB = 1024 * 1024
LEGAL_FILE = "GRDB-LICENSE.txt"
# Exact bytes from GRDB.swift 8ba1bc9a96afc731a000fd4136dd13a5a46297bd/LICENSE.
LEGAL_SHA256 = "9853f9dce81365fcc1d9b46004633354450164b8d17904e92e80c444545f7e87"
AUDIO = {".m4a", ".aac", ".caf", ".wav", ".mp3", ".aif", ".aiff", ".flac", ".opus", ".mp4"}
PRIVATE = {".db", ".sqlite", ".sqlite3", ".swift", ".p8", ".p12", ".pem", ".key", ".xcresult", ".xctest"}

def key(s):
    return unicodedata.normalize("NFC", s).casefold()

def unique(pairs):
    out = {}
    for k,v in pairs:
        if k in out:
            raise ValueError("duplicate JSON key")
        out[k] = v
    return out

def approvals(path):
    doc = json.loads(path.read_bytes(), object_pairs_hook=unique)
    files = doc["files"]
    if set(doc) != {"schema","files"} or type(doc["schema"]) is not int or doc["schema"] != 1 or type(files) is not dict or not files:
        raise ValueError("invalid asset approvals")
    for name,digest in files.items():
        if (not all(re.fullmatch(r"[a-z0-9][a-z0-9._-]*", part) for part in name.split("/")) or
            PurePosixPath(name).suffix not in {".png",".json",".m4a"} or
            not re.fullmatch(r"[0-9a-f]{64}",digest)):
            raise ValueError("invalid asset name or digest")
    if len(files) != len({key(name) for name in files}):
        raise ValueError("case or normalization collision in approvals")
    return files

STARTER = "starter-en"
STARTER_MANIFEST = STARTER + "/manifest.json"
APPROVALS_P3 = "config/p3-course-assets.json"
APPROVALS_P41 = "config/p41-room-assets.json"
P41_LINES = {"p41-room/"+name+".m4a" for name in ("welcome","room","help","look","desk","book","cup")}

APPROVALS_P420 = "config/p420-listening-assets.json"
P420_SAM_LINES = {"p420-listening/"+name+".m4a" for name in (
    "find-book", "yes-book", "thats-a-book", "thats-a-cup", "thats-a-desk", "put-book", "book-is-on-desk", "on-desk",
)}
P420_KRISTIN_WORDS = {"p420-listening/word-"+name+"-kristin-r2-v1.m4a" for name in ("book", "cup", "desk")}
P420_LINES = P420_SAM_LINES | P420_KRISTIN_WORDS

def rules(root):
    baseline = approvals(root/"config/p1-course-assets.json")
    # The CLI always requires the P3 inventory. Keeping the pure rule helpers
    # usable with P1-only test trees also verifies the untouched P1 contract.
    p3_rules = root/APPROVALS_P3
    if not p3_rules.exists():
        return baseline
    starter = approvals(p3_rules)
    if STARTER_MANIFEST not in starter or not set(starter).isdisjoint(baseline):
        raise ValueError("missing starter approval or colliding baseline asset")
    if any(name != STARTER_MANIFEST and not re.fullmatch(
        r"starter-en/assets/(?:images/[a-z0-9][a-z0-9_-]*\.png|audio/[a-z0-9][a-z0-9_-]*\.m4a)", name
    ) for name in starter):
        raise ValueError("non-course file in starter approvals")
    p41_path = root/APPROVALS_P41
    if not p41_path.exists():
        return baseline | starter  # independent P1/P3 unit-test fixture
    room = approvals(p41_path)
    if set(room) != P41_LINES:
        raise ValueError("incorrect P4.1 approved resource set")
    prior = baseline | starter | room
    p420_path = root/APPROVALS_P420
    if not p420_path.exists():
        return prior  # isolated tests of earlier releases
    listening = approvals(p420_path)
    if set(listening) != P420_LINES:
        raise ValueError("incorrect P4.2.0 approved resource set")
    historical = prior | listening
    # Old release fixtures still exercise exactly their historical allowlist.
    # On a production checkout main() always requires this reviewed config.
    path = root/"config/p42-formal-assets.json"
    if not path.exists():
        return historical
    formal = approvals(path)
    manifests={"p42-formal/course.json","p42-formal/course-v2.json"}
    if not manifests.issubset(formal) or any(
        name not in manifests and not re.fullmatch(
            r"p42-formal/audio/[a-z0-9][a-z0-9-]*\.m4a", name
        ) for name in formal
    ):
        raise ValueError("invalid formal course approvals")
    if set(formal) & set(historical):
        raise ValueError("formal course path collides with historical approvals")
    existing=historical | formal
    feature=root/"config/p43-speaking-assets.json"
    if feature.exists():
        from p43_assets import approved_files
        added={p.removeprefix("Courses/"):hash_bytes(data) for p,data in approved_files(root).items()
               if p.startswith("Courses/p43-speaking/")}
        if not added or added != approvals(feature) or set(added) & set(existing):
            raise ValueError("offline speaking manifest differs from file approvals")
        return existing | added
    if (root/"ios/Resources/Courses/p43-speaking").exists() or (root/"config/phase15-gates.json").exists():
        raise ValueError("offline speaking approvals missing")
    return existing

def verify_starter_index(allowed, data):
    if STARTER_MANIFEST not in allowed:
        return
    doc = json.loads(data, object_pairs_hook=unique)
    entries = doc["assets"]
    if type(entries) is not list or not entries:
        raise ValueError("empty starter media index")
    declared = {}
    for item in entries:
        path = STARTER + "/" + item["path"]
        if path in declared or path == STARTER_MANIFEST:
            raise ValueError("duplicate starter media path")
        declared[path] = item["sha256"]
    expected = {p: h for p, h in allowed.items() if p.startswith(STARTER+"/") and p != STARTER_MANIFEST}
    if declared != expected:
        raise ValueError("starter index differs from reviewed asset approvals")

def regular(path, directory=False):
    st = path.lstat()
    if (getattr(st,"st_file_attributes",0) & getattr(stat,"FILE_ATTRIBUTE_REPARSE_POINT",1024)
        or not (stat.S_ISDIR if directory else stat.S_ISREG)(st.st_mode) or (not directory and st.st_nlink != 1)):
        raise ValueError("link or unexpected file type")
    return st.st_size

def safe_dir(root, suffix):
    here = root
    for part in suffix.split("/"):
        here = here / part
        regular(here, True)
    return here

def entries(folder):
    regular(folder, True)
    stack = [folder]
    seen = set()
    while stack:
        parent = stack.pop()
        for path in parent.iterdir():
            rel = path.relative_to(folder).as_posix()
            if key(rel) in seen:
                raise ValueError("case or normalization collision")
            seen.add(key(rel))
            if path.is_dir():
                regular(path, True)
                stack.append(path)
                yield rel, path, True
            else:
                regular(path)
                yield rel, path, False

def hash_bytes(data):
    return hashlib.sha256(data).hexdigest()

def verified(path, digest):
    if regular(path) > 8 * MIB:
        raise ValueError("fixture exceeds the size limit")
    data = path.read_bytes()
    if hash_bytes(data) != digest:
        raise ValueError("course asset hash mismatch")
    return data

def expected_dirs(allowed):
    return {p.as_posix() for name in allowed for p in PurePosixPath(name).parents if p.as_posix() != "."}

def read_courses(src, allowed):
    files = {}
    dirs = expected_dirs(allowed)
    for name,path,isdir in entries(src):
        if isdir and name in dirs:
            continue
        if isdir or name not in allowed:
            raise ValueError("unexpected file or directory in course assets")
        files[name] = verified(path,allowed[name])
    if set(files) != set(allowed):
        raise ValueError("required course assets are missing")
    verify_starter_index(allowed, files.get(STARTER_MANIFEST))
    return files

def stage(root):
    allowed = rules(root)
    files = read_courses(safe_dir(root, "ios/Resources/Courses"), allowed)
    dest = root/"ios/.p1-resource-stage"
    dest.mkdir(exist_ok=True)
    regular(dest, True)
    bundle = dest/"Courses"
    bundle.mkdir(exist_ok=True)
    regular(bundle, True)
    dirs = expected_dirs(allowed)
    # Never delete unknown local files or follow links. Clean CI starts empty.
    for name,_,isdir in entries(bundle):
        if (isdir and name not in dirs) or (not isdir and name not in files):
            raise ValueError("unexpected staged path; use a fresh disposable build directory")
    for name,data in files.items():
        dst = bundle/name
        dst.parent.mkdir(parents=True,exist_ok=True)
        if dst.exists() and verified_or_stale(dst,data):
            continue
        with NamedTemporaryFile(dir=dst.parent, prefix=".p1-stage-",delete=False) as tmp:
            temp = Path(tmp.name)
            tmp.write(data)
        try:
            os.replace(temp,dst)
        finally:
            temp.unlink(missing_ok=True)
    read_courses(bundle, allowed)
    return len(files)

def verified_or_stale(path, data):
    return regular(path) == len(data) and path.read_bytes() == data

def classify(rel, isdir, allowed):
    parts = rel.split("/")
    if (not parts or any(not p or p in {".",".."} or "\\" in p or ":" in p for p in parts)):
        raise ValueError("unsafe bundle path")
    if key(parts[0]) == "courses":
        if rel == "Courses" and isdir:
            return False
        local = "/".join(parts[1:])
        if parts[0] != "Courses" or local not in (expected_dirs(allowed) if isdir else allowed):
            raise ValueError("unapproved course payload")
        return not isdir
    for part in parts:
        lower = key(part)
        if (PurePosixPath(lower).suffix in AUDIO | PRIVATE or lower in {"recordings",".git","spiketests","resourcetests"}
            or lower.endswith(("-wal","-shm","-journal"))):
            raise ValueError("out-of-scope audio, test, or private file in app")
    return False

def verify_bundle(root, app):
    allowed = rules(root)
    found = set()
    legal = False
    for name,path,isdir in entries(app):
        if name == LEGAL_FILE and not isdir:
            verified(path,LEGAL_SHA256)
            legal = True
        if classify(name,isdir,allowed):
            rel = name.split("/",1)[1]
            data = verified(path,allowed[rel])
            if rel == STARTER_MANIFEST:
                verify_starter_index(allowed, data)
            found.add(rel)
    if not legal or found != set(allowed):
        raise ValueError("missing notice or built course assets")
    return len(found)

def verify_ipa(root, ipa):
    allowed = rules(root)
    seen, found, apps = set(),set(),set()
    legal = False
    with zipfile.ZipFile(ipa) as z:
        for info in z.infolist():
            name = info.filename.removesuffix("/")
            if key(name) in seen:
                raise ValueError("duplicate IPA path")
            seen.add(key(name))
            if name == "Payload" and info.is_dir():
                continue
            parts = name.split("/")
            if len(parts) < 2 or parts[0] != "Payload" or not re.fullmatch(r"[A-Za-z0-9_.-]+\.app",parts[1]):
                raise ValueError("unexpected IPA root")
            apps.add(parts[1])
            if len(parts) == 2 and info.is_dir():
                continue
            rel = "/".join(parts[2:])
            mode = stat.S_IFMT(info.external_attr >> 16)
            if info.flag_bits & 1 or mode not in (0, stat.S_IFDIR if info.is_dir() else stat.S_IFREG):
                raise ValueError("unexpected encrypted or special IPA member")
            if rel == LEGAL_FILE and not info.is_dir():
                if info.file_size != 1062 or hash_bytes(z.read(info)) != LEGAL_SHA256:
                    raise ValueError("incorrect bundled notice")
                legal = True
            if classify(rel,info.is_dir(),allowed):
                local = "/".join(parts[3:])
                if info.file_size > 8 * MIB:
                    raise ValueError("unexpected IPA course asset size")
                data = z.read(info)
                if hash_bytes(data) != allowed[local]:
                    raise ValueError("unexpected IPA course asset bytes")
                if local == STARTER_MANIFEST:
                    verify_starter_index(allowed, data)
                found.add(local)
    if not legal or len(apps) != 1 or found != set(allowed):
        raise ValueError("unexpected app or missing course assets in IPA")
    return len(found)

def git_audit(root):
    allowed = rules(root)
    good = ["ios/Resources/Courses/"+p for p in sorted(allowed)]
    # -z output has exact tracked spelling; even an accepted pathspec that matched
    # a different tracked member cannot make a missing fixture pass.
    result = subprocess.run(["git","ls-files","-z"],cwd=root,check=True,capture_output=True)
    tracked = {p.decode("utf-8") for p in result.stdout.split(b"\0") if p}
    if not set(good) <= tracked:
        raise ValueError("approved course assets are not all tracked")
    for path in tracked:
        path_parts = [key(p) for p in path.split("/")]
        if (path not in good and (PurePosixPath(path_parts[-1]).suffix in AUDIO or
                "recordings" in path_parts or PurePosixPath(path_parts[-1]).suffix in {".db",".sqlite",".sqlite3"})):
            raise ValueError("out-of-scope tracked media or private file")
    return len(good)

def ci_sentinel(root):
    if os.environ.get("GITHUB_ACTIONS") != "true":
        raise ValueError("use only on a clean CI checkout")
    count = git_audit(root)
    allowed = rules(root)
    needle = "ios/SpikeApp/excluded-p1-recording.m4a"
    if subprocess.run(["git","check-ignore","--no-index","-q","--",needle],cwd=root).returncode != 0:
        raise ValueError("private recordings must remain ignored")
    if subprocess.run(["git","ls-files","--",needle],cwd=root,capture_output=True,check=True).stdout:
        raise ValueError("private sentinel must not be tracked")
    ref = root / "ios/Resources/Courses/p1-probe/tone.m4a"
    data = verified(ref, allowed["p1-probe/tone.m4a"])
    safe_dir(root, "ios/SpikeApp")
    with (root/needle).open("xb") as out:
        out.write(data)
    return count

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="mode",required=True)
    sub.add_parser("stage")
    sub.add_parser("ci-sentinel")
    sub.add_parser("git-audit")
    for name in ["verify-bundle","verify-ipa"]:
        sub.add_parser(name).add_argument("path",type=Path)
    v = parser.parse_args()
    if not all((ROOT/path).is_file() for path in (APPROVALS_P3, APPROVALS_P41, APPROVALS_P420, "config/p42-formal-assets.json")):
        raise ValueError("reviewed P3, P4.1 and P4.2.0 asset approvals are required")
    # The offline Windows embeddable Python does not prepend the script folder to sys.path.
    import runpy
    audit = runpy.run_path(str(ROOT/"scripts/p42_course.py"))["audit"]
    audit(ROOT)  # Validates the actual local config, its approved bytes and all cross-release audio references.
    if v.mode in ("stage","ci-sentinel","git-audit"):
        n = {"stage":stage,"ci-sentinel":ci_sentinel,"git-audit":git_audit}[v.mode](ROOT)
    else:
        n = (verify_bundle if v.mode == "verify-bundle" else verify_ipa)(ROOT,v.path)
    print(f"Course {v.mode}: {n} approved course files verified.")

if __name__ == "__main__":
    try:
        main()
    except (ValueError,OSError,KeyError,TypeError,zipfile.BadZipFile):
        sys.exit("Course resource check failed: missing, changed, duplicate, or out-of-scope file. Check approvals and use a clean build.")
