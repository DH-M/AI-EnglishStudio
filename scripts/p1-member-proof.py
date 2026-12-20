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

def memberships(gen, folder):
    subprocess.run([gen,"generate","--spec","ios/project.yml"],cwd=folder,check=True,
                   stdout=subprocess.DEVNULL)
    files = list((folder/"ios").glob("*.xcodeproj/project.pbxproj"))
    if len(files) != 1:
        raise RuntimeError("ambiguous generated project")
    doc = json.loads(subprocess.check_output(["plutil","-convert","json","-o","-",str(files[0])]))
    objects = doc["objects"]
    out = {}
    for target in (objects[t] for t in objects[doc["rootObject"]]["targets"]):
        types = {"com.apple.product-type.application":"app","com.apple.product-type.bundle.unit-test":"test"}
        kind = types.get(target["productType"])
        if not kind or kind in out:
            raise RuntimeError("unexpected target")
        result = collections.Counter()
        for pid in target["buildPhases"]:
            phase = objects[pid]
            if phase["isa"] != "PBXSourcesBuildPhase":
                continue
            for file in phase["files"]:
                ref = objects[objects[file]["fileRef"]]
                result[Path(ref.get("path") or ref["name"]).name] += 1
        out[kind] = result
    if set(out) != {"app","test"}:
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
        repo = Path(scratch)
        # Copy tracked inputs only: no private recordings, project cache or simulator data.
        raw = subprocess.check_output(["git","ls-files","-z","--","ios/","packages/","config/"],cwd=ROOT)
        for record in raw.split(b"\0"):
            if not record:
                continue
            rel = Path(record.decode("utf-8"))
            src = ROOT/rel
            if src.is_symlink() or not src.is_file() or not src.resolve().is_relative_to(ROOT):
                raise RuntimeError("unexpected source input")
            dst = repo/rel
            dst.parent.mkdir(parents=True,exist_ok=True)
            shutil.copyfile(src,dst)
        stage(repo)
        app, test = repo/APP_SOURCE, repo/TEST_SOURCE
        code, cases = app.read_bytes(), test.read_bytes()
        need(b"BundledFixtureProbe.load()" in cases, "host test no longer references real source")
        before = memberships(gen,repo)
        need(before["app"][app.name] == 1 and before["test"][app.name] == 0 and
             before["test"][test.name] == 1 and before["app"][test.name] == 0,"target ownership mismatch")
        app.unlink()
        test.unlink()
        empty = memberships(gen,repo)
        for group in empty.values():
            need(not group[app.name] and not group[test.name],"deleted source still included")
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
            need(after[kind] == empty[kind] + collections.Counter({added.name:1}), "moved source wrong owner")
        moved[0].unlink()
        moved[1].unlink()
        need(memberships(gen,repo) == empty,"delete did not remove moved files")
        app.write_bytes(code)
        test.write_bytes(cases)
        need(memberships(gen,repo) == before,"restoration changed membership")
    print("Generated target membership validated: original, remove, move/add, remove, restore (5 states).")

if __name__=="__main__":
    main()
