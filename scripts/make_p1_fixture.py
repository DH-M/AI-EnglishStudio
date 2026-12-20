#!/usr/bin/env python3
"""Optional reproduction outside the checkout. Never records a microphone or uses real media."""
import argparse
import binascii
import json
import math
from pathlib import Path
import struct
import subprocess
import zlib

def png():
    def chunk(name, body):
        return struct.pack(">I",len(body))+name+body+struct.pack(">I",binascii.crc32(name+body)&0xffffffff)
    size = 24
    raw = b"".join(b"\0" + b"".join(bytes((39,149,160)) if (x-11)**2+(y-11)**2 < 49 else bytes((226,238,247))
                  for x in range(size)) for y in range(size))
    return (b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",size,size,8,2,0,0,0))+
            chunk(b"IDAT",zlib.compress(raw,9))+chunk(b"IEND",b""))

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="new directory; existing paths never overwritten")
    parser.add_argument("--ffmpeg", default="ffmpeg")
    args = parser.parse_args()
    out = args.output
    out.mkdir(parents=True, exist_ok=False)
    (out/"marker.png").write_bytes(png())
    info = {"id":"p1-bundle-probe","version":1,"purpose":"synthetic-technical-fixture","image":"marker.png","audio":"tone.m4a"}
    (out/"probe.json").write_bytes((json.dumps(info,sort_keys=True,indent=2)+"\n").encode("ascii"))
    # Quiet 440 Hz chime with a smooth fade to zero; no speech, samples or third-party media.
    hz, n = 44100, 22050
    samples = b"".join(struct.pack("<h",round(5000*math.sin(2*math.pi*440*i/hz)*min(i/882,(n-i)/2205,1)))
                       for i in range(n))
    subprocess.run([args.ffmpeg,"-hide_banner","-loglevel","error","-nostdin","-n","-f","s16le","-ar",str(hz),"-ac","1",
                    "-i","pipe:0","-map_metadata","-1","-fflags","+bitexact","-flags:a","+bitexact","-c:a","aac",
                    "-b:a","64k","-f","ipod",str(out/"tone.m4a")], input=samples,check=True)

if __name__ == "__main__":
    main()
