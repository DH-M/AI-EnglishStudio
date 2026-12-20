#!/usr/bin/env python3
# Stable command spelling for engineers and CI; all implementation lives in p1_assets.
import runpy
from pathlib import Path
runpy.run_path(str(Path(__file__).with_name("p1_assets.py")),run_name="__main__")
