"""Offline delivery audit for a limited experience IPA, never acceptable as Mode C."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import re
import stat
import zipfile

from course_ai_identity import BUNDLE, CONFIG, ROOT, validate_ipa
from p1_assets import rules, unique
from phase12_focused import SCHEMA, SHOTS, CASES, RUNNER, UNVERIFIED, unverified_inventory

FILENAME="AI-English-Studio-Course-AI-Experience-unsigned.ipa"


def audit(path, sha, outer_digest, focus_run, exp_run, receipt_digest, evidence_digest, assets):
    def check(value, msg):
        if not value: raise ValueError(msg)
    check(re.fullmatch("[a-f0-9]{40}",sha) and type(focus_run) is int and type(exp_run) is int
          and 0<focus_run<exp_run,"invalid source or run identities")
    check(all(re.fullmatch("[a-f0-9]{64}",x) for x in (outer_digest,receipt_digest,evidence_digest)),
          "use the three independently read official artifact digests")
    with Path(path).open("rb") as file: check(hashlib.file_digest(file,"sha256").hexdigest()==outer_digest,"outer digest mismatch")
    with zipfile.ZipFile(path) as z:
        expected={FILENAME,FILENAME+".sha256","package.json","BUILD-AND-INSTALL.txt"}
        check(len(z.infolist())==4 and set(z.namelist())==expected,"not the isolated experience delivery set")
        for i in z.infolist():
            check(not i.flag_bits&1 and stat.S_IFMT(i.external_attr>>16) in (0,stat.S_IFREG) and
                  0<i.file_size<=(256*1024*1024 if i.filename==FILENAME else 256*1024),"invalid delivery file")
        raw=z.read(FILENAME);digest=hashlib.sha256(raw).hexdigest()
        check(z.read(FILENAME+".sha256").decode("ascii").strip()==digest+"  "+FILENAME,"wrong IPA checksum")
        check(z.read("BUILD-AND-INSTALL.txt").startswith(b"EXPERIENCE ONLY, NOT A FULL-VERIFIED CANDIDATE."),"missing experience warning")
        row=json.loads(z.read("package.json"),object_pairs_hook=unique)
    identity=validate_ipa(io.BytesIO(raw),sha,assets)
    checks={"sourceSha":sha,"sourceShort":sha[:12],"courseIdentity":identity,"repository":"DH-M/AI-EnglishStudio",
            "ref":CONFIG["candidateRef"],"runId":str(exp_run),"runAttempt":"1","filename":FILENAME,
            "sha256":digest,"sizeBytes":len(raw),"bundleId":BUNDLE,"platform":"iphoneos","architectures":["arm64"],
            "minimumOSVersion":CONFIG["minimumOS"],"signing":"unsigned","requiresLocalSigning":True,
            "marketingVersion":CONFIG["version"],"buildNumber":CONFIG["build"],"sdkVersion":"18.5",
            "executableSha256":identity["executableSha256"],"packageFiles":identity["bundleFiles"],
            "artifactKind":"focused-experience-only","formalCandidate":False,"fullVerified":False,"notVerified":UNVERIFIED,"notVerifiedInventory":unverified_inventory()}
    check(all(row.get(k)==v for k,v in checks.items()),"experience manifest disagrees with actual app or scope")
    v=row.get("verification") or {}
    images=v.get("screenshots",{})
    expected={name:case for case,names in SHOTS.items() for name in names}
    check(v.get("scopeSchema")==SCHEMA and set(images)==set(expected) and
          all(images[n].get("case")==case and re.fullmatch("[0-9a-f]{64}",images[n].get("sha256",""))
              for n,case in expected.items()) and len({img["sha256"] for img in images.values()})==len(expected),
          "invalid focused screenshot inventory")
    check(v.get("mode")=="focused" and v.get("runId")==focus_run and v.get("runAttempt")==1 and v.get("sha")==sha
          and v.get("runner")==RUNNER and v.get("receiptDigest")=="sha256:"+receipt_digest and
          v.get("evidence",{}).get("digest")=="sha256:"+evidence_digest and v.get("cases")==sorted(CASES) and
          v.get("notVerified")==UNVERIFIED and "fullCourseIdentity" not in v,"not the expected scoped official proof")
    return {"artifactKind":"focused-experience-only","fullVerified":False,"sha":sha,"focusedRun":focus_run,
            "experienceRun":exp_run,"outerSha256":outer_digest,"ipaSha256":digest,"identity":identity,"notVerified":UNVERIFIED}


if __name__=="__main__":
    p=argparse.ArgumentParser();p.add_argument("download",type=Path)
    for k in ("sha","outer-digest","receipt-digest","evidence-digest"):p.add_argument("--"+k,required=True)
    for k in ("focused-run","experience-run"):p.add_argument("--"+k,type=int,required=True)
    a=p.parse_args()
    print(json.dumps(audit(a.download,a.sha,a.outer_digest,a.focused_run,a.experience_run,
                           a.receipt_digest,a.evidence_digest,rules(ROOT)),sort_keys=True))
