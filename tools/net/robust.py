"""Online robustness checks: windowed host + client(s) on 127.0.0.1, each
case judged from the logs (see tools/net/README.md).

  python tools/net/robust.py --out DIR [--only host_cai,...] [--port 7790]

Cases
  host_cai       the host process is killed mid-level: the client shows
                 "sem sinal do anfitrião" after ~1 s (shot sem_sinal.png) and
                 gives up / goes back after ~6 s, not ENet's ~30 s.
  cliente_trava  the client freezes for 2 s while holding RIGHT: the host lets
                 go of that character's buttons after 250 ms.
  cliente_cai    the client process dies while holding RIGHT: same release,
                 then "J2 saiu" on the host within a few seconds.
  sala_cheia     a 2+2 room is full; a third machine asking for 2 seats is told
                 "Sala cheia" and watches; a fourth joins mid-level, is told
                 "Partida em andamento" and hears none of the level's sounds.
Exit code 0 = every case passed.
"""
import argparse
import os
import re
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(__file__))
import run_online as ro  # noqa: E402

GODOT = ro.GODOT
ROOT = ro.ROOT


def launch(args, out, pos):
    os.makedirs(out, exist_ok=True)
    con = open(os.path.join(out, "console.txt"), "w", encoding="utf-8", errors="replace")
    cmd = [GODOT, "--path", ROOT, "--position", pos, "--resolution", "960x540", "--"] + args + ["--out", out]
    return subprocess.Popen(cmd, stdout=con, stderr=subprocess.STDOUT)


def log(out):
    p = os.path.join(out, "log.txt")
    return open(p, encoding="utf-8").read() if os.path.exists(p) else ""


def frame_of(txt, pat):
    for line in txt.splitlines():
        if re.search(pat, line):
            m = re.match(r"\[(-?\d+)\]", line)
            return int(m.group(1)) if m else -1
    return None


def wait_all(procs, secs):
    t0 = time.time()
    for p in procs:
        try:
            p.wait(timeout=max(1, secs - (time.time() - t0)))
        except subprocess.TimeoutExpired:
            p.kill()


def host_cai(out, port):
    hp, cp = ro.split(1, 2, 1, [])
    common = ["--port", str(port), "--sync", "1"]
    h = launch(["--level", "1", "--coop", "2", "--net-host", "1", "--local", "1", "--script", ro.res(hp)] + common,
               os.path.join(out, "anfitriao"), "0,40")
    time.sleep(1.5)
    c = launch(["--net-join", "127.0.0.1", "--local", "1", "--script", ro.res(cp)] + common,
               os.path.join(out, "cliente"), "960,40")
    # kill the host once the level is well under way
    t0 = time.time()
    while time.time() - t0 < 60 and frame_of(open(os.path.join(out, "anfitriao", "console.txt"), encoding="utf-8",
                                                    errors="replace").read(), r"grudou") is None:
        time.sleep(0.5)
    time.sleep(3.0)
    h.kill()
    killed = time.time()
    wait_all([c], 30)
    gone_s = time.time() - killed
    txt = log(os.path.join(out, "cliente"))
    q = frame_of(txt, r"sem sinal do anfitri")
    g = frame_of(txt, r"anfitrião saiu|parou de responder")
    shot = os.path.exists(os.path.join(out, "cliente", "sem_sinal.png"))
    ok = q is not None and g is not None and shot and gone_s < 12
    return ok, "cliente: 'sem sinal' no quadro %s, desistiu no %s (%.1f s depois do kill; tela sem_sinal.png: %s)" % (
        q, g, gone_s, "sim" if shot else "não")


def _client_drop(out, port, extra, want_gone):
    hp, cp = ro.split(1, 2, 1, [])
    common = ["--port", str(port), "--sync", "1"]
    env = dict(os.environ, INP_TRACE="1")
    os.makedirs(os.path.join(out, "anfitriao"), exist_ok=True)
    con = open(os.path.join(out, "anfitriao", "console.txt"), "w", encoding="utf-8", errors="replace")
    h = subprocess.Popen([GODOT, "--path", ROOT, "--position", "0,40", "--resolution", "960x540", "--",
                          "--level", "1", "--coop", "2", "--net-host", "1", "--local", "1", "--script", ro.res(hp),
                          "--quit", "700", "--out", os.path.join(out, "anfitriao")] + common,
                         stdout=con, stderr=subprocess.STDOUT, env=env)
    time.sleep(1.5)
    c = launch(["--net-join", "127.0.0.1", "--local", "1", "--script", ro.res(cp)] + common + extra,
               os.path.join(out, "cliente"), "960,40")
    wait_all([h, c], 120)
    htxt = log(os.path.join(out, "anfitriao"))
    ctxt = log(os.path.join(out, "cliente"))
    at = frame_of(ctxt, r"teste: o cliente")
    rel = frame_of(htxt, r"J2 sem entrada")
    gone = frame_of(htxt, r"J2 saiu")
    # the host's own trace: when did slot 1 let go of RIGHT
    con.close()
    tr = open(os.path.join(out, "anfitriao", "console.txt"), encoding="utf-8", errors="replace").read()
    # the client's script clock runs SYNC_LEAD ticks ahead of the host (its
    # inputs are aimed there), so its frame `at` is host frame at - LEAD
    lead = 18
    let_go = None
    for m in re.finditer(r"INP \[(\d+)\] slot1 right=0", tr):
        if 41 < int(m.group(1)) < 262:      # the script itself lets go at 262
            let_go = int(m.group(1))
            break
    ok = at is not None and rel is not None and let_go is not None and let_go - (at - lead) <= 30
    if want_gone:
        ok = ok and gone is not None and gone - at <= 60 * 8
    msg = "cliente parou no quadro %s (= %s do anfitrião); anfitrião soltou o J2 no %s (%s quadros depois)" % (
        at, (at - lead) if at is not None else "?", let_go,
        (let_go - (at - lead)) if (let_go is not None and at is not None) else "?")
    if want_gone:
        msg += "; 'J2 saiu' no %s" % gone
    return ok, msg


def cliente_trava(out, port):
    return _client_drop(out, port, ["--stall-at", "100", "--stall-ms", "2000"], False)


def cliente_cai(out, port):
    return _client_drop(out, port, ["--crash-at", "100"], True)


def sala_cheia(out, port):
    hp, cp = ro.split(4, 4, 2, [])
    common = ["--port", str(port), "--sync", "1"]
    h = launch(["--level", "4", "--coop", "4", "--net-host", "1", "--local", "2", "--script", ro.res(hp)] + common,
               os.path.join(out, "anfitriao"), "0,40")
    time.sleep(1.5)
    a = launch(["--net-join", "127.0.0.1", "--local", "2", "--script", ro.res(cp)] + common,
               os.path.join(out, "cliente"), "960,40")
    # soon after the second machine (it sits first), before the host starts:
    # the host waits for every connected machine's clock before starting
    time.sleep(0.8)
    b = launch(["--net-join", "127.0.0.1", "--local", "2", "--quit-after", "120"] + common,
               os.path.join(out, "terceiro"), "0,600")
    time.sleep(20.0)
    late = launch(["--net-join", "127.0.0.1", "--local", "1", "--quit-after", "120"] + common,
                  os.path.join(out, "atrasado"), "960,600")
    wait_all([h, a, b, late], 200)
    want = "venceu fase 4 (mortes: 0)"
    ht, at, bt, lt = (log(os.path.join(out, d)) for d in ("anfitriao", "cliente", "terceiro", "atrasado"))
    m = re.search(r"sons ouvidos fora da fase (\d+)", lt)
    sounds = int(m.group(1)) if m else -1
    ok = (want in ht and want in at and "Sala cheia" in bt and want in bt
          and "Partida em andamento" in lt and sounds == 0)
    return ok, ("anfitrião %s, cliente %s; terceiro: aviso 'Sala cheia' %s, assistiu até a vitória %s; "
                "atrasado: aviso 'Partida em andamento' %s, sons ouvidos %d") % (
        "venceu" if want in ht else "NÃO venceu", "venceu" if want in at else "NÃO venceu",
        "sim" if "Sala cheia" in bt else "não", "sim" if want in bt else "não",
        "sim" if "Partida em andamento" in lt else "não", sounds)


CASES = {"host_cai": host_cai, "cliente_trava": cliente_trava, "cliente_cai": cliente_cai, "sala_cheia": sala_cheia}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--only", default="")
    ap.add_argument("--port", type=int, default=7790)
    a = ap.parse_args()
    names = [n for n in CASES if not a.only or n in a.only.split(",")]
    all_ok = True
    for i, n in enumerate(names):
        ok, msg = CASES[n](os.path.join(a.out, n), a.port + i)
        all_ok = all_ok and ok
        print("%-14s %s  %s" % (n, "OK " if ok else "FALHOU", msg))
        sys.stdout.flush()
    return 0 if all_ok else 1


if __name__ == "__main__":
    sys.exit(main())
