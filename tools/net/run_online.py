"""Online test runner: plays one scripted level over the network with two
WINDOWED instances of the game on this machine (host + client on 127.0.0.1).

It splits a co-op scenario (tools/scen/lvlN_coop*.txt) by slot: the first
--host-local slots play on the host, the rest on the client (renumbered from
p0). The split scripts are written to tools/net/scen/. Shot and quit lines stay
with the host; the host asks the client for the same shot, which the client
saves when its (interpolated) view reaches that host tick.

  python tools/net/run_online.py --level 1 --room 2 --host-local 1 --out DIR
        [--lag 120 --loss 2] [--sync] [--shots 300,600] [--timeout 300]

Both logs must show "venceu fase N (mortes: 0)". Exit code 0 = both won.
"""
import argparse
import os
import re
import subprocess
import sys
import time

GODOT = r"C:/Users/flp/Downloads/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64.exe"
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))


def scen_path(level, room):
    suffix = "" if room == 2 else str(room)
    return os.path.join(ROOT, "tools", "scen", "lvl%d_coop%s.txt" % (level, suffix))


def split(level, room, host_local, extra_shots):
    src = scen_path(level, room)
    lines = open(src, encoding="utf-8", errors="replace").read().splitlines()
    host, client = [], []
    t = 0
    tag = "# gerado por tools/net/run_online.py de %s (anfitrião p0..p%d, cliente o resto)" % (
        os.path.relpath(src, ROOT).replace("\\", "/"), host_local - 1)
    host.append(tag)
    client.append(tag)
    for line in lines:
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        p = s.split()
        tf = p[0]
        t = t + int(tf[1:]) if tf.startswith("+") else int(tf)
        rest = p[1:]
        if rest[0] in ("shot", "quit"):
            host.append("%d %s" % (t, " ".join(rest)))
            if rest[0] == "quit":
                client.append("%d quit" % t)
            continue
        m = re.match(r"p(\d+)$", rest[0])
        if not m:
            continue
        slot = int(m.group(1))
        if slot < host_local:
            host.append("%d %s" % (t, " ".join(rest)))
        else:
            client.append("%d p%d %s" % (t, slot - host_local, " ".join(rest[1:])))
    for f in extra_shots:
        host.append("%d shot par_%d" % (f, f))
    d = os.path.join(ROOT, "tools", "net", "scen")
    os.makedirs(d, exist_ok=True)
    name = "lvl%d_room%d_%d+%d" % (level, room, host_local, room - host_local)
    hp = os.path.join(d, name + "_host.txt")
    cp = os.path.join(d, name + "_cliente.txt")
    open(hp, "w", encoding="utf-8").write("\n".join(host) + "\n")
    open(cp, "w", encoding="utf-8").write("\n".join(client) + "\n")
    return hp, cp


def res(p):
    return "res://" + os.path.relpath(p, ROOT).replace("\\", "/")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--level", type=int, required=True)
    ap.add_argument("--room", type=int, default=2)
    ap.add_argument("--host-local", type=int, default=1)
    ap.add_argument("--out", required=True)
    ap.add_argument("--lag", type=int, default=0)
    ap.add_argument("--loss", type=float, default=0.0)
    ap.add_argument("--sync", action="store_true")
    ap.add_argument("--shots", default="")
    ap.add_argument("--timeout", type=int, default=300)
    ap.add_argument("--port", type=int, default=7777)
    a = ap.parse_args()
    shots = [int(x) for x in a.shots.split(",") if x.strip()]
    hp, cp = split(a.level, a.room, a.host_local, shots)
    ho = os.path.join(a.out, "anfitriao")
    co = os.path.join(a.out, "cliente")
    os.makedirs(ho, exist_ok=True)
    os.makedirs(co, exist_ok=True)
    common = ["--port", str(a.port)]
    if a.lag:
        common += ["--lag", str(a.lag)]
    if a.loss:
        common += ["--loss", str(a.loss)]
    if a.sync:
        common += ["--sync", "1"]
    hcmd = [GODOT, "--path", ROOT, "--position", "0,40", "--resolution", "960x540", "--",
            "--level", str(a.level), "--coop", str(a.room), "--net-host", "1",
            "--local", str(a.host_local), "--script", res(hp), "--out", ho] + common
    ccmd = [GODOT, "--path", ROOT, "--position", "960,40", "--resolution", "960x540", "--",
            "--net-join", "127.0.0.1", "--local", str(a.room - a.host_local),
            "--script", res(cp), "--out", co] + common
    hl = open(os.path.join(ho, "console.txt"), "w", encoding="utf-8", errors="replace")
    cl = open(os.path.join(co, "console.txt"), "w", encoding="utf-8", errors="replace")
    h = subprocess.Popen(hcmd, stdout=hl, stderr=subprocess.STDOUT)
    time.sleep(1.5)
    c = subprocess.Popen(ccmd, stdout=cl, stderr=subprocess.STDOUT)
    t0 = time.time()
    for p in (h, c):
        left = max(1, a.timeout - (time.time() - t0))
        try:
            p.wait(timeout=left)
        except subprocess.TimeoutExpired:
            p.kill()
    want = "venceu fase %d (mortes: 0)" % a.level
    ok = True
    for nm, d in (("anfitrião", ho), ("cliente", co)):
        lp = os.path.join(d, "log.txt")
        txt = open(lp, encoding="utf-8").read() if os.path.exists(lp) else ""
        won = want in txt
        ok = ok and won
        line = next((x for x in txt.splitlines() if "venceu" in x), "(sem vitória)")
        print("%-10s %s  %s" % (nm, "OK " if won else "FALHOU", line))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
