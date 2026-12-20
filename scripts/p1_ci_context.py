"""Shared P1 product configuration and private runner event restrictions (no secrets)."""
import json
import pathlib
import re
import sys
CONFIG = json.loads((pathlib.Path(__file__).resolve().parents[1] / "ios/p1-build.json").read_bytes())
REPO = "DH-M/AI-EnglishStudio"
