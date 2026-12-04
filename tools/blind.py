"""Blind A/B set for the gauntlet critic.

usage: python -I tools/blind.py <ours_dir> <ref_dir> <out_dir> <key_file> <flip 0|1>
Copies up to 6 images from each side, resized to 1280x720 PNG, as out_dir/A/1.png... and out_dir/B/1.png...
Which side is ours goes only to key_file (kept outside out_dir).
"""
import sys, os, shutil
from PIL import Image

ours, ref, out, key, flip = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5] == "1"

def imgs(d):
    fs = sorted(f for f in os.listdir(d) if f.lower().endswith((".png", ".jpg", ".jpeg")))
    return [os.path.join(d, f) for f in fs][:6]

shutil.rmtree(out, ignore_errors=True)
sides = {"A": ref if flip else ours, "B": ours if flip else ref}
for letter, src in sides.items():
    os.makedirs(os.path.join(out, letter), exist_ok=True)
    for i, p in enumerate(imgs(src), 1):
        Image.open(p).convert("RGB").resize((1280, 720)).save(os.path.join(out, letter, f"{i}.png"))
os.makedirs(os.path.dirname(key) or ".", exist_ok=True)
with open(key, "w") as f:
    f.write("ours=" + ("B" if flip else "A") + "\n")
print("ok")
