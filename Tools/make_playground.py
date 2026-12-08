#!/usr/bin/env python3
"""Builds Playground/Parchment.swiftpm.zip without a Mac.

Does what Tools/make_playground.sh does (which needs macOS): copies the Swift sources and the
asset catalog into an App Playground that Swift Playgrounds on iPad opens, builds and runs.

    python3 Tools/make_playground.py
"""
import os
import re
import shutil
import zipfile

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
OUT = os.path.join(ROOT, "Playground")
PACKAGE = os.path.join(OUT, "Parchment.swiftpm")

shutil.rmtree(PACKAGE, ignore_errors=True)
count = 0
for folder, _, files in os.walk(os.path.join(ROOT, "Parchment")):
    for name in files:
        if name.endswith(".swift"):
            target = os.path.join(PACKAGE, os.path.relpath(folder, os.path.join(ROOT, "Parchment")))
            os.makedirs(target, exist_ok=True)
            shutil.copy2(os.path.join(folder, name), target)
            count += 1
shutil.copytree(os.path.join(ROOT, "Parchment", "Assets.xcassets"), os.path.join(PACKAGE, "Assets.xcassets"))

# The package description is the one in make_playground.sh, so the two can't drift apart.
script = open(os.path.join(ROOT, "Tools", "make_playground.sh")).read()
manifest = re.search(r"<<'SWIFT'\n(.*?)\nSWIFT\n", script, re.S).group(1)
open(os.path.join(PACKAGE, "Package.swift"), "w").write(manifest + "\n")

archive = os.path.join(OUT, "Parchment.swiftpm.zip")
with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as bundle:
    for folder, _, files in os.walk(PACKAGE):
        for name in files:
            path = os.path.join(folder, name)
            bundle.write(path, os.path.relpath(path, OUT))
print(f"Built {archive} ({count} Swift files, {os.path.getsize(archive) // 1024} KB)")
