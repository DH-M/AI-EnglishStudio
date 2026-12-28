"""Package and recheck the *unsigned* P4.3 experience, never a Full candidate.

Both Mac preflight and build authorization remain external, exact and manual. The
packaging action fetches the signed-in Actions evidence again rather than
trusting a local caller's JSON, an old Full record or a host-supplied binary.
"""
from __future__ import annotations

import argparse
import io
import json
import os
from pathlib import Path
import runpy
import stat
import subprocess
import sys
import tempfile
import zipfile

import phase15_ci as gate
from course_ai_identity import BUNDLE, PRODUCT, validate_device, validate_ipa
from p1_assets import rules
from p42_build import CONFIG, MAX_RECORD, REPO, ROOT, VerificationError, evidence, require, sha256, unique

NAME="AI-English-Studio-MyRoom-P43-Experience-unsigned.ipa"
KIND="p43-offline-speaking-experience"
LEGACY_ASSET_SHA="8ded9575cb064fb139ead12121cb44c6c974cb1e298a8acb8b2ef915053ac9c9"
WARNING="EXPERIENCE ONLY, NOT A FULL-VERIFIED CANDIDATE."


def check_assets(all_files,added):
    old={n:h for n,h in all_files.items() if not n.startswith("p43-speaking/")}
    new={n:h for n,h in all_files.items() if n.startswith("p43-speaking/")}
    require(len(old)==109 and sha256(gate.canonical(old))==LEGACY_ASSET_SHA,"legacy 109 media identities changed")
    require(added and "Courses/p43-speaking/manifest.json" in added and
            all(n.startswith("Courses/p43-speaking/") and isinstance(b,bytes) for n,b in added.items()),
            "P4.3 approved manifest/assets missing")
    expected={n.removeprefix("Courses/"):sha256(b) for n,b in added.items()}
    require(new==expected,"P4.3 bundle allowlist differs from validated speaking asset bytes")


def assets():
    # Imported only when the real stage manifest is present and audited.
    from p43_assets import approved_files
    full=rules(ROOT);check_assets(full,approved_files(ROOT))
    return full


def device_path():
    return Path(os.environ["RUNNER_TEMP"])/CONFIG["deviceDerived"]/"Build"/"Products"/"Release-iphoneos"/(PRODUCT+".app")


def verify_device():
    gate.context(("experience","experience"))
    result=validate_device(device_path(),os.environ["GITHUB_SHA"],assets())
    gate.dump(evidence()/"p43-device.json",result)


def manifest(sha,run,proof,identity,data,s):
    return {"schema":"p43.experience.v1","artifactKind":KIND,"formalCandidate":False,"fullVerified":False,
            "requiresLocalSigning":True,"signing":"unsigned","platform":"iphoneos","architectures":["arm64"],
            "sourceSha":sha,"ref":gate.REF,"repository":REPO,"repositoryId":gate.REPO_ID,
            "runId":run,"runAttempt":1,"verification":proof,"courseIdentity":identity,
            "bundleId":BUNDLE,"version":CONFIG["version"],"build":CONFIG["build"],"hostKind":"course-ai",
            "filename":NAME,"sha256":sha256(data),"sizeBytes":len(data),"scopeDigest":s["scopeDigest"],
            "notVerified":gate.UNVERIFIED,"notVerifiedInventory":gate.inventory(s)}


def package():
    require(sys.platform=="darwin","hosted macOS required")
    gate.context(("experience","experience"));s=gate.scope();gate.inventory(s)
    proof=gate.verify_experience(s)   # Official API + receipt recheck immediately before packaging.
    sha=os.environ["GITHUB_SHA"];run=int(os.environ["GITHUB_RUN_ID"])
    root=Path(os.environ["RUNNER_TEMP"])
    require(root.is_absolute() and root.is_dir() and not root.is_symlink(),"invalid runner temp")
    approved=assets();app=device_path()
    identity=validate_device(app,sha,approved)
    require(gate.canonical(identity)==gate.canonical(gate.load(evidence()/"p43-device.json")),"release app substituted after check")
    base=runpy.run_path(str(ROOT/"scripts/ci-p0-ipa.py"))
    entries,code=base["app_tree"](app)
    require(len(code)==1 and code[0]==app/PRODUCT and base["verify_macho"](code[0])=="unsigned","unexpected signed/additional Mach-O")
    require(base["signing_state"](base["run"]("codesign","--display","--verbose=4",str(app),checked=False))=="unsigned",
            "not an unsigned application")
    require(base["run"]("xcodebuild","-version").stdout.splitlines()==["Xcode 16.4","Build version 16F6"] and
            base["run"]("xcrun","--sdk","iphoneos","--show-sdk-version").stdout.strip()=="18.5","unpinned toolchain")
    with tempfile.TemporaryDirectory(prefix="p43-ipa-",dir=root) as td:
        stage=Path(td);payload=stage/"Payload";payload.mkdir()
        base["run"]("/usr/bin/ditto","--norsrc",str(app),str(payload/app.name))
        done=stage/"verified";done.mkdir();archive=done/NAME
        base["run"]("/usr/bin/ditto","-c","-k","--norsrc","--keepParent",str(payload),str(archive))
        base["check_archive"](archive,entries)
        base["run"](sys.executable,"scripts/p1-assets.py","verify-ipa",str(archive))
        require(validate_ipa(archive,sha,approved)==identity,"actual packaged binary differs from Release")
        raw=archive.read_bytes();m=manifest(sha,run,proof,identity,raw,s)
        gate.dump(done/"package.json",m)
        (done/(NAME+".sha256")).write_text(m["sha256"]+"  "+NAME+"\n",encoding="ascii")
        (done/"BUILD-AND-INSTALL.txt").write_text(WARNING+"\nSource: "+sha+"\nFocused run: "+str(proof["runId"])+
            "\nPackaging run: "+str(run)+"\nBundle: "+BUNDLE+"; "+CONFIG["version"]+" ("+CONFIG["build"]+")"+
            "\nSHA256: "+m["sha256"]+"\nNot verified: "+"; ".join(gate.UNVERIFIED)+
            "\nLocal owner signs with the existing identity. Do not uninstall or erase learning records.\n",encoding="utf8")
        out=root/"p43-experience-ipa";require(not out.exists(),"refusing to replace earlier package")
        done.rename(out)


def checked_zip(path,digest):
    require(gate.good_digest(digest),"expected externally obtained official artifact SHA256")
    with Path(path).open("rb") as f:
        import hashlib
        require(hashlib.file_digest(f,"sha256").hexdigest()==digest,"official archive digest mismatch")
    return zipfile.ZipFile(path)


def member(z,name,limit):
    rows=[i for i in z.infolist() if i.filename==name];require(len(rows)==1,"missing or duplicate member: "+name)
    i=rows[0];require(not i.flag_bits&1 and stat.S_IFMT(i.external_attr>>16) in (0,stat.S_IFREG) and
                      0<i.file_size<=limit,"invalid ZIP member: "+name)
    return z.read(i)


def audit(a):
    """Validate three official archives against independently obtained GitHub IDs/digests, offline."""
    s=gate.scope();gate.inventory(s)
    require(gate.good_sha(a.sha) and 0<a.focused_run<a.experience_run and
            a.receipt_id>0 and a.evidence_id>0 and a.receipt_id!=a.evidence_id,"invalid proof identities")
    support={"id":a.evidence_id,"digest":"sha256:"+a.evidence_digest}
    with checked_zip(a.focused_receipt,a.receipt_digest) as z:
        require(z.namelist()==["focused.json"],"unexpected scope receipt files")
        rec=json.loads(member(z,"focused.json",MAX_RECORD),object_pairs_hook=unique)
    gate.check_receipt(rec,s,a.sha,a.focused_run,support)
    with checked_zip(a.focused_evidence,a.evidence_digest) as z:
        require(any(n.startswith("AppTests.xcresult/") for n in z.namelist()),"xcresult bundle missing")
        def result(n):return json.loads(member(z,n,8*MAX_RECORD),object_pairs_hook=unique)
        udid=member(z,"simulator-id.txt",100).decode().strip()
        gate.verify_ios(result("focused-tree.json"),result("focused-summary.json"),udid,s)
        h=result("p43-host.json");raw_log=member(z,"grdb.log",16*MAX_RECORD)
        verify=runpy.run_path(str(ROOT/"scripts/p2-host-tests.py"))["verify"]
        require(verify(raw_log.decode("utf8"),s["host"])==result("grdb-tests.json") and
                h==rec["host"] and sha256(raw_log)==h["logSha256"] and gate.parse_process_witness(raw_log.decode("utf8"))==h["crossProcess"],"SwiftPM evidence changed")
        rr=result("p43-result.json")
        require(rr=={"cases":s["ios"],"host":h,"screenshots":rec["screenshots"]},"scoped reports disagree")
        for n,entry in rec["screenshots"].items():
            b=member(z,"p43-shots/"+n+".png",12_000_000);gate.legacy.verify_png(b)
            require(sha256(b)==entry["sha256"],"screenshot digest mismatch")
    proof={"scopeSchema":gate.SCHEMA,"mode":"focused","sha":a.sha,"runId":a.focused_run,"runAttempt":1,
           "runner":gate.RUNNER,"ref":gate.REF,"scopeDigest":s["scopeDigest"],"receiptId":a.receipt_id,
           "receiptDigest":"sha256:"+a.receipt_digest,"evidence":support,"cases":s["ios"],"host":rec["host"],
           "screenshots":rec["screenshots"],"notVerified":gate.UNVERIFIED}
    with checked_zip(a.delivery,a.outer_digest) as z:
        require(sorted(z.namelist())==sorted([NAME,NAME+".sha256","package.json","BUILD-AND-INSTALL.txt"]),"wrong experience ZIP files")
        raw=member(z,NAME,256*MAX_RECORD)
        require(member(z,NAME+".sha256",1024).decode("ascii").strip()==sha256(raw)+"  "+NAME,"checksum mismatch")
        require(member(z,"BUILD-AND-INSTALL.txt",MAX_RECORD).decode("utf8").startswith(WARNING),"scope warning missing")
        m=json.loads(member(z,"package.json",MAX_RECORD),object_pairs_hook=unique)
    identity=validate_ipa(io.BytesIO(raw),a.sha,assets())
    require(gate.canonical(m)==gate.canonical(manifest(a.sha,a.experience_run,proof,identity,raw,s)),
            "invalid package manifest, verification or validation scope")
    return {"identity":identity,"filename":NAME,"ipaSha256":sha256(raw),"sizeBytes":len(raw),"fullVerified":False}


if __name__=="__main__":
    ap=argparse.ArgumentParser();sub=ap.add_subparsers(dest="action",required=True)
    sub.add_parser("device-audit");sub.add_parser("package")
    p=sub.add_parser("audit")
    for k in ("delivery","sha","outer-digest","focused-evidence","evidence-digest","focused-receipt","receipt-digest"):
        p.add_argument("--"+k,required=True)
    for k in ("focused-run","experience-run","evidence-id","receipt-id"):p.add_argument("--"+k,type=int,required=True)
    args=ap.parse_args()
    try:
        if args.action=="audit":print(json.dumps(audit(args),sort_keys=True))
        elif args.action=="package":package()
        else:verify_device()
    except (OSError,ValueError,KeyError,TypeError,AttributeError,RuntimeError,zipfile.BadZipFile,subprocess.SubprocessError) as exc:
        print(str(exc) if isinstance(exc,VerificationError) else type(exc).__name__,file=sys.stderr);sys.exit(1)
