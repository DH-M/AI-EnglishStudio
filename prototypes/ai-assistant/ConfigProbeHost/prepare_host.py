"""Offline, additive staging only. No credentials, network, build, signing or installation."""
import argparse
import hashlib
import json
import os
import stat
from pathlib import Path
import re
import subprocess
import tempfile

HOST_DIR = Path(os.path.abspath(__file__)).parent  # Keep lexical components until reparse checks.
REPO = HOST_DIR.parents[2]
PACKAGE = "prototypes/ai-assistant/"
HOST = PACKAGE + "ConfigProbeHost/"
PIN = "4f0bc9b374c6f673f01d1a256664df7667f352ca"
IMPLEMENTS = (
    "AI08ConfigPanel", "AI08ConfigPrototypeRoot", "AI08ConfigStore", "AI08Credentials",
    "AI08DeepSeekProvider", "AI08DeepSeekSSE", "AI08DeepSeekTransport", "AI08Provider",
)
UNIT = "Tests/AI08CoreTests/AI08DeepSeekTests.swift"
PACKAGE_FILES = ("Package.swift", *(f"Sources/AI08Core/{x}.swift" for x in IMPLEMENTS), UNIT)
HOST_FILES = ("project.yml", "App/AI08ConfigProbeApp.swift", "UITests/AI08ColdStartUITests.swift")

def need(ok, msg):
    if not ok:
        raise ValueError(msg)

def git(*args):
    # Verified owner-selected checkout only; do not edit global Git settings.
    return subprocess.check_output(["git","-c",f"safe.directory={REPO.as_posix()}","-C",str(REPO),*args])

def pinned(rev):
    need(re.fullmatch(r"[0-9a-f]{40}",rev) and git("rev-parse","--verify",f"{rev}^{{commit}}").decode().strip()==rev,
         "Missing exact local commit (never fetch automatically).")
    return rev

def blob(rev, name):
    return git("cat-file","blob",f"{rev}:{name}")

def digest(data):
    return hashlib.sha256(data).hexdigest()

def plain(path, want_dir):
    info = path.lstat()
    need(not stat.S_ISLNK(info.st_mode) and
         not (getattr(info,"st_file_attributes",0) & stat.FILE_ATTRIBUTE_REPARSE_POINT),
         "Links and reparse points are not permitted in host inputs")
    need((stat.S_ISDIR if want_dir else stat.S_ISREG)(info.st_mode), "Unexpected host input type")
    return info

def validated(root, relative):
    rel = Path(relative)
    need(not rel.is_absolute() and bool(rel.parts) and ".." not in rel.parts, "Relative input required")
    p = root / rel
    for parent in reversed(p.parents):
        plain(parent, True)
    st = plain(p, False)
    need(st.st_size <= 256 * 1024 and p.resolve(strict=True) == p and p.is_relative_to(root),
         "Input outside lexical checkout or over size")
    return p, st

def local_inputs(root, names):
    # Check the entire small inventory BEFORE opening any file. Revalidate identity
    # on the opened handle before reading, rather than relying only on path spelling.
    checked = {name:validated(root, name) for name in names}
    out = {}
    for name,(path,expected) in checked.items():
        flags = os.O_RDONLY | getattr(os,"O_NOFOLLOW",0) | getattr(os,"O_BINARY",0)
        with os.fdopen(os.open(path,flags),"rb") as f:
            actual = os.fstat(f.fileno()); _, latest = validated(root,name)
            need(stat.S_ISREG(actual.st_mode) and os.path.samestat(actual,expected) and os.path.samestat(actual,latest),
                 "Host input changed after validation")
            body = f.read(256 * 1024 + 1); need(len(body)<=256*1024, "Host input too large")
            out[name] = body
    return out

def inputs(host_sha=None):
    for directory in reversed((HOST_DIR, *HOST_DIR.parents)):
        plain(directory, True)
    pinned(PIN)
    tracked = set(git("ls-tree","-r","--name-only",PIN,"--",PACKAGE).decode().splitlines())
    expected = {PACKAGE + n for n in PACKAGE_FILES} | {PACKAGE+"Verification/check_ai02.py"}
    need(tracked == expected,"Unexpected frozen package inventory")
    pkg = {n:blob(PIN,PACKAGE+n) for n in PACKAGE_FILES}
    if host_sha:
        pinned(host_sha)
        git("merge-base","--is-ancestor",PIN,host_sha)
        need(git("rev-parse","HEAD").decode().strip()==host_sha, "Use an isolated checkout of the exact host commit")
        git("diff","--quiet",host_sha,"--",HOST)
        git("diff","--cached","--quiet",host_sha,"--",HOST)
        need(not git("ls-files","--others","--exclude-standard","--",HOST).strip(), "Untracked files in frozen host directory")
        need(local_inputs(HOST_DIR,("prepare_host.py",))["prepare_host.py"] == blob(host_sha,HOST+"prepare_host.py"),
             "Executed staging script differs byte-for-byte from the host commit")
        host = {n:blob(host_sha,HOST+n) for n in HOST_FILES}
    else:
        host = local_inputs(HOST_DIR,HOST_FILES)
    return pkg, host

def check(pkg, host):
    def unique(pairs):
        result={}
        for k,v in pairs:
            need(k not in result,"Duplicate project setting")
            result[k]=v
        return result
    spec=json.loads(host["project.yml"],object_pairs_hook=unique)
    need(set(spec)=={"name","options","configs","packages","settings","targets","schemes"},"Unexpected project overrides")
    need(spec["packages"] == {"FrozenAI02":{"path":"../FrozenAI02"}},"Only local frozen package allowed")
    options=spec["options"]
    need(options["minimumXcodeGenVersion"]=="2.44.1" and options["xcodeVersion"]=="16.4" and
         options["deploymentTarget"]=={"iOS":"17.0"},"Toolchain baseline mismatch")
    settings=spec["settings"]["base"]
    need(settings["CODE_SIGNING_ALLOWED"]=="NO" and settings["CODE_SIGNING_REQUIRED"]=="NO","Signing must remain disabled")
    need(settings["AI08_PROBE_BUNDLE_ID"]=="com.dhm.aienglishstudio.spike.ai08probe","Unexpected test bundle ID")
    need(set(spec["settings"])=={"base","configs"} and set(settings)=={
        "AI08_PROBE_BUNDLE_ID","SDKROOT","SUPPORTED_PLATFORMS","IPHONEOS_DEPLOYMENT_TARGET","SWIFT_VERSION",
        "TARGETED_DEVICE_FAMILY","CODE_SIGNING_ALLOWED","CODE_SIGNING_REQUIRED","GENERATE_INFOPLIST_FILE",
        "CLANG_ENABLE_MODULES","CURRENT_PROJECT_VERSION","MARKETING_VERSION"},"Unexpected top-level build setting")
    need(spec["settings"]["configs"]=={"Debug":{"SWIFT_OPTIMIZATION_LEVEL":"-Onone","ENABLE_TESTABILITY":"YES",
         "ONLY_ACTIVE_ARCH[sdk=iphonesimulator*]":"YES"},
         "Release":{"SWIFT_COMPILATION_MODE":"wholemodule"}},"Unexpected configuration override")
    targets=spec["targets"]; app=targets["AI08ConfigProbe"]
    expected_ids={"AI08ConfigProbe":"$(AI08_PROBE_BUNDLE_ID)","AI08ConfigProbeTests":"$(AI08_PROBE_BUNDLE_ID).tests",
                  "AI08ConfigProbeUITests":"$(AI08_PROBE_BUNDLE_ID).uitests"}
    expected_target_keys={
        "AI08ConfigProbe":{"PRODUCT_BUNDLE_IDENTIFIER","PRODUCT_NAME","SUPPORTS_MACCATALYST","INFOPLIST_KEY_CFBundleDisplayName",
                           "INFOPLIST_KEY_UIApplicationSceneManifest_Generation","INFOPLIST_KEY_UILaunchScreen_Generation"},
        "AI08ConfigProbeTests":{"PRODUCT_BUNDLE_IDENTIFIER","PRODUCT_NAME"},
        "AI08ConfigProbeUITests":{"PRODUCT_BUNDLE_IDENTIFIER","TEST_TARGET_NAME","PRODUCT_NAME"},
    }
    for name,target in targets.items():
        need(name in expected_ids and set(target)=={"type","platform","sources","dependencies","settings"},
             "Unexpected target or target-level overrides")
        scope=target["settings"]
        need(set(scope)=={"base"} and set(scope["base"])==expected_target_keys[name] and
             scope["base"]["PRODUCT_BUNDLE_IDENTIFIER"]==expected_ids[name] and scope["base"]["PRODUCT_NAME"]=="$(TARGET_NAME)",
             "Target must inherit disabled signing and use its exact isolated bundle ID")
    need(targets["AI08ConfigProbeUITests"]["settings"]["base"]["TEST_TARGET_NAME"]=="AI08ConfigProbe",
         "UI test host must be the isolated probe")
    need(set(targets)=={"AI08ConfigProbe","AI08ConfigProbeTests","AI08ConfigProbeUITests"},"Unexpected targets")
    need(app["sources"]==[{"path":"App"}] and app["dependencies"]==[{"package":"FrozenAI02","product":"AI08Core"}],
         "Unexpected app source or dependency")
    unit=targets["AI08ConfigProbeTests"]; ui=targets["AI08ConfigProbeUITests"]
    need(unit["sources"]==[{"path":"../FrozenAI02/"+UNIT}] and unit["dependencies"]==app["dependencies"],"Unit source not frozen")
    need(ui["sources"]==[{"path":"UITests"}] and ui["dependencies"]==[{"target":"AI08ConfigProbe"}],"Unexpected UI source")
    need(spec["schemes"]["AI08ConfigProbe"]["build"]["targets"]=={"AI08ConfigProbe":"all", "AI08ConfigProbeTests":["test"], "AI08ConfigProbeUITests":["test"]}, "Build-for-testing membership mismatch")
    need(spec["schemes"]["AI08ConfigProbe"]["test"]["targets"]==["AI08ConfigProbeTests","AI08ConfigProbeUITests"],"Test scheme mismatch")
    need(all(not set(t).intersection({"preBuildScripts","postBuildScripts","buildRules","entitlements","info"})
             for t in targets.values()),"Unexpected script, entitlement or plist")
    for prohibited in ["NSAppTransportSecurity","NSAllowsArbitraryLoads","NSMicrophone","NSSpeechRecognition",
                       "CODE_SIGN_ENTITLEMENTS","DEVELOPMENT_TEAM","PROVISIONING_PROFILE","CODE_SIGN_STYLE"]:
        need(prohibited not in str(spec),f"Disallowed setting: {prohibited}")
    manifest=pkg["Package.swift"].decode()
    need("url:" not in manifest and ".package(" not in manifest and ".plugin(" not in manifest and ".binaryTarget(" not in manifest,
         "Remote package/plugin is not permitted")
    need(len(re.findall(rb"\bfunc test[A-Za-z0-9_]+\(",pkg[UNIT]))==13,"Expected 13 frozen synthetic XCTest cases")
    shim=host["App/AI08ConfigProbeApp.swift"].decode()
    need(re.findall(r"(?m)^import (\w+)$",shim.replace("\r\n","\n"))==["SwiftUI","AI08Core"] and
         "WindowGroup { AI08ConfigPrototypeRoot() }" in shim,"Unexpected host entry")
    smoke=host["UITests/AI08ColdStartUITests.swift"].decode()
    need(len(re.findall(r"\bfunc test[A-Za-z0-9_]+\(",smoke))==1 and ".typeText(" not in smoke and ".screenshot(" not in smoke,
         "Smoke must not enter credentials or take screenshots")

def temp_root(candidate=None):
    # tempfile.gettempdir() may probe directories by creating files. Resolve and validate
    # the chosen existing directory before any such probe or directory creation.
    default = (Path(os.environ.get("LOCALAPPDATA",os.environ.get("SystemRoot","C:/Windows")))/"Temp"
               if os.name == "nt" else Path("/tmp"))
    chosen = candidate if candidate is not None else next((os.environ[k] for k in ("TMPDIR","TEMP","TMP") if os.environ.get(k)),default)
    need(Path(chosen).is_absolute(), "Temporary root must be absolute")
    resolved=Path(chosen).resolve(strict=True)
    plain(resolved,True)
    rows=git("worktree","list","--porcelain","-z").split(b"\0")
    roots=[Path(os.fsdecode(row[len(b"worktree "):])).resolve() for row in rows if row.startswith(b"worktree ")]
    need(roots and not any(resolved==r or resolved.is_relative_to(r) for r in roots), "Temporary root is inside a Git worktree")
    return resolved

def stage(pkg,host,host_sha):
    parent=temp_root()
    start=Path(tempfile.mkdtemp(prefix="AIEnglishStudio-AI02-probe-",dir=parent)).resolve(strict=True)
    need(start.parent == parent, "Unexpected staging root")
    receipt={"ai02_commit":PIN,"host_commit":host_sha,"host_mode":"frozen" if host_sha else "working-tree-structure-preview",
             "build_performed":False,"inputs":{}}
    for label,files in [("FrozenAI02",pkg),("Host",host)]:
        for name,body in files.items():
            path=start/label/name
            path.parent.mkdir(parents=True,exist_ok=True)
            with path.open("xb") as f: f.write(body)
            need(path.read_bytes()==body, "Staged bytes differ from source")
            receipt["inputs"][f"{label}/{name}"]=digest(body)
    (start/"source-receipt.json").write_text(json.dumps(receipt,indent=2)+"\n",encoding="utf-8")
    return start

if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    mode=parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--check",action="store_true",help="Verify frozen package and local host layout without writing")
    mode.add_argument("--stage-preview",action="store_true",help="Stage working host + frozen code in a new OS-temp directory; not build evidence")
    mode.add_argument("--host-sha",help="Stage host from this exact authorized committed SHA, package from the pinned SHA")
    args=parser.parse_args()
    pkg,host=inputs(args.host_sha)
    check(pkg,host)
    if args.check: print(f"Structure OK: {len(pkg)} frozen package files, {len(host)} host files; 13 unit + 1 UI test declared. No build.")
    else: print(stage(pkg,host,args.host_sha))
