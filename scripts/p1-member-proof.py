#!/usr/bin/env python3
"""Exercise real generated compilation memberships, isolated from the release checkout."""
import collections
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from p1_assets import stage

ROOT = Path(__file__).resolve().parents[1]
APP_SOURCE = Path("ios/ResourcesSupport/BundledFixtureProbe.swift")
TEST_SOURCE = Path("ios/ResourceTests/CourseFixtureTests.swift")

def canonical_file(root, relative):
    """Resolve only within the canonical root; never traverse a source link."""
    if relative.anchor:
        raise RuntimeError("absolute source")
    cursor = root
    for part in relative.parts:
        if part == "..":
            if cursor == root:
                raise RuntimeError("source escapes root")
            cursor = cursor.parent
        else:
            cursor = cursor / part
            if cursor.is_symlink() or getattr(cursor, "is_junction", lambda: False)():
                raise RuntimeError("unexpected source link")
    canon = (root / relative).resolve(strict=True)
    if not canon.is_relative_to(root) or not canon.is_file():
        raise RuntimeError("unexpected source input")
    return canon


def memberships(gen, folder):
    # macOS can spell the temporary root /var/... or /private/var/....
    # Compare canonical paths, not mixed lexical/canonical representations.
    folder = folder.resolve(strict=True)
    subprocess.run([gen,"generate","--spec","ios/project.yml"],cwd=folder,check=True,
                   stdout=subprocess.DEVNULL)
    files = list((folder/"ios").glob("*.xcodeproj/project.pbxproj"))
    if len(files) != 1:
        raise RuntimeError("ambiguous generated project")
    doc = json.loads(subprocess.check_output(["plutil","-convert","json","-o","-",str(files[0])]))
    objects = doc["objects"]
    parent = {}
    for gid,group in objects.items():
        for child in group.get("children",[]):
            if child in parent and parent[child] != gid:
                raise RuntimeError("ambiguous PBX source group")
            parent[child] = gid

    def resolved(ref_id):
        pieces = []
        seen = set()
        while ref_id:
            if ref_id in seen:
                raise RuntimeError("cyclic PBX source group")
            seen.add(ref_id)
            ref = objects[ref_id]
            if ref.get("path"):
                pieces.insert(0,ref["path"])
            tree = ref.get("sourceTree","<group>")
            if tree == "SOURCE_ROOT":
                break
            if tree != "<group>":
                raise RuntimeError("unexpected PBX source tree")
            ref_id = parent.get(ref_id)
        path = Path("ios").joinpath(*pieces)
        canon = canonical_file(folder, path)
        allowed = folder / ("packages/CourseAssistantKit/Tests/CourseAssistantKitTests" if kind == "assistantTests" else "ios")
        if not canon.is_relative_to(allowed):
            raise RuntimeError("unexpected target source scope")
        return canon.relative_to(folder).as_posix()

    out, names = {}, {}
    for target in (objects[t] for t in objects[doc["rootObject"]]["targets"]):
        types = {"com.apple.product-type.application":"app","com.apple.product-type.bundle.unit-test":"test",
                 "com.apple.product-type.bundle.ui-testing":"ui"}
        kind = types.get(target["productType"])
        if kind == "test" and target["name"] == "CourseAssistantKitAcceptanceTests": kind="assistantTests"
        if not kind or kind in out:
            raise RuntimeError("unexpected target")
        names[kind] = target["name"]
        result = collections.Counter()
        for pid in target["buildPhases"]:
            phase = objects[pid]
            if phase["isa"] != "PBXSourcesBuildPhase":
                continue
            for file in phase["files"]:
                result[resolved(objects[file]["fileRef"])] += 1
        out[kind] = result
    if not {"app","test","ui","assistantTests"} == set(out) or names["test"] != names["app"]+"Tests" or ("ui" in out and names["ui"] != "EnglishStudioShellUITests"):
        raise RuntimeError("missing expected targets")
    return out

def need(value, msg):
    if not value:
        raise RuntimeError(msg)

def main():
    if len(sys.argv) != 2:
        sys.exit("usage: p1-member-proof.py <pinned XcodeGen binary>")
    gen = str(Path(sys.argv[1]).resolve(strict=True))
    with tempfile.TemporaryDirectory(prefix="p1-generated-members-") as scratch:
        repo = Path(scratch).resolve(strict=True)
        # Copy tracked inputs only: no private recordings, project cache or simulator data.
        raw = subprocess.check_output(["git","ls-files","-z","--","ios/","packages/","config/"],cwd=ROOT)
        for record in raw.split(b"\0"):
            if not record:
                continue
            rel = Path(record.decode("utf-8"))
            src = canonical_file(ROOT, rel)
            dst = repo/rel
            dst.parent.mkdir(parents=True,exist_ok=True)
            shutil.copyfile(src,dst)
        stage(repo)
        app, test = repo/APP_SOURCE, repo/TEST_SOURCE
        code, cases = app.read_bytes(), test.read_bytes()
        need(b"BundledFixtureProbe.load()" in cases, "host test no longer references real source")
        before = memberships(gen,repo)
        need(before["app"][APP_SOURCE.as_posix()] == before["test"][TEST_SOURCE.as_posix()] == 1 and
             all(not group[APP_SOURCE.as_posix()] for g,group in before.items() if g!="app") and
             all(not group[TEST_SOURCE.as_posix()] for g,group in before.items() if g!="test"),"target ownership mismatch")
        app.unlink()
        test.unlink()
        empty = memberships(gen,repo)
        for group in empty.values():
            need(not group[APP_SOURCE.as_posix()] and not group[TEST_SOURCE.as_posix()],"deleted source still included")
        # Reintroduce the real files under different names and at a nested depth.
        # The exact unmodified bodies are executed by the normal pristine hosted test lane.
        moved = []
        for src, content in [(app,code),(test,cases)]:
            dest=src.parent/"P1MoveProof"/("Moved"+src.name)
            dest.parent.mkdir()
            dest.write_bytes(content)
            moved.append(dest)
        after=memberships(gen,repo)
        for kind, added in zip(["app","test"],moved):
            need(after[kind] == empty[kind] + collections.Counter({added.relative_to(repo).as_posix():1}), "moved source wrong owner")
        need(after["assistantTests"] == before["assistantTests"] == empty["assistantTests"], "assistant tests membership changed")
        if "ui" in after:
            need(after["ui"] == before["ui"] == empty["ui"], "app/unit fixture leaked into UI tests")
        moved[0].unlink()
        moved[1].unlink()
        need(memberships(gen,repo) == empty,"delete did not remove moved files")
        app.write_bytes(code)
        test.write_bytes(cases)
        need(memberships(gen,repo) == before,"restoration changed membership")
    print("Generated target membership validated: original, remove, move/add, remove, restore (5 states).")

if __name__=="__main__":
    main()
