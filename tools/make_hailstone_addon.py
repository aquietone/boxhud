"""Packs boxhud as a Hailstone add-on, with the hailstone-client checkout's tools/make_addon.py.

  python tools/make_hailstone_addon.py --client <hailstone-client> --out <release folder>

The release is not signed. Hailstone pins the key of an add-on's first signed version, so sign from the first release on
or not at all (docs/addons.md of hailstone-client).
"""
import argparse
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FILES = ["init.lua", "library.lua", "state.lua", "LICENSE", "README.md", "CHANGELOG",
         "classes", "impl", "settings/settings.lua", "settings/boxhud-settings.lua", "settings/themes.lua", "utils"]

ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
ap.add_argument("--client", required=True)
ap.add_argument("--out", required=True)
a = ap.parse_args()

version = re.search(r"Version = '([^']+)'", (ROOT / "state.lua").read_text(encoding="utf-8")).group(1)
with tempfile.TemporaryDirectory(prefix="boxhud-addon-") as tmp:
    stage = Path(tmp) / "boxhud"
    for name in FILES:
        source, target = ROOT / name, stage / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copytree(source, target) if source.is_dir() else shutil.copy(source, target)
    sys.exit(subprocess.run([
        sys.executable, str(Path(a.client) / "tools" / "make_addon.py"), "--name", "boxhud", "--kind", "script",
        "--version", version,
        # actions and chat are for the commands which the boxes are sent (Send Command, button columns)
        "--caps", "read,commands,target,actions,move,chat,ui",
        "--required-tlos", "Me,Spawn,Zone,EverQuest,MacroQuest,Hailstone",
        "--suggested-tlos", "Group,Target,Plugin,DanNet",
        "--dir", str(stage), "--title", "BoxHUD", "--author", "aquietone",
        "--description", "A HUD for your boxes: health, mana, targets and more of every character on this PC.",
        "--out", str(Path(a.out).resolve())]).returncode)
