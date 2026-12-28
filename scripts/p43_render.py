#!/usr/bin/env python3
"""Authoring convenience for the 52 new P4.3 lines. Never downloads models or changes bundled assets.

Example: python scripts/p43_render.py --tool-dir <pinned Piper+Sam dir> --kristin-dir <pinned Kristin dir>
 --ffmpeg <path/to/ffmpeg> --output <NEW scratch directory>. Check generated audio independently before adoption.
Piper sampling is not guaranteed bit-reproducible. Only the explicitly accepted SHA256 in the whitelist ships.
"""
import argparse, json, subprocess, sys
from pathlib import Path

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    for name in ("tool-dir","kristin-dir","ffmpeg","output"):
        parser.add_argument("--"+name,type=Path,required=True)
    args=parser.parse_args()
    scripts=Path(__file__).resolve().parent
    edition=json.loads((scripts/"p43_asset_edition.json").read_bytes())
    if edition["edition"]!=1: raise ValueError("unrecognized edition")
    args.output.mkdir(parents=True,exist_ok=False)
    for voice,expected in [("Sam",46),("Kristin",6)]:
        selected=[a for a in edition["lines"] if a["origin"]=="piper-offline" and a["voice"]==voice]
        if len(selected)!=expected: raise ValueError("unexpected render scope")
        # Render punctuation equivalently, without trimming a longer sentence or changing a word.
        lines={a["id"].lower():a["text"].replace("…","...").replace("’","'") for a in selected}
        inputs=args.output/(voice+"-input.json")
        inputs.write_text(json.dumps(lines,indent=2)+"\n",encoding="utf-8")
        cmd=[sys.executable,"-B",str(scripts/"p42_render_sam.py"),"--voice",voice,"--tool-dir",str(args.tool_dir),
             "--ffmpeg",str(args.ffmpeg),"--script",str(inputs),"--output",str(args.output/voice)]
        if voice=="Kristin":cmd+=["--kristin-dir",str(args.kristin_dir)]
        subprocess.run(cmd,check=True)
    print("52 new educational utterances rendered to SCRATCH; no reviewed hashes or app files were replaced.")

if __name__=="__main__":main()
