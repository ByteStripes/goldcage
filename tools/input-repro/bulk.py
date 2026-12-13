"""Stress test: type N distinct common Chinese characters through the isolated Selkies (:3099)
and compare with what the test Chrome received.

usage: bulk.py MODE [N] [gap_ms] [seed]
  MODE = chars   every character as its own momentary key (kd/ku)
         commit  groups of 1-4 characters as a pinyin IME commits them (1 -> kd/ku, >=2 -> co,end)
         ime     the full pinyin flow: letters as marked text, BackSpace them, then commit the group
  N      how many characters (default 3000, at most 3755: GB2312 level-1 common characters)
  gap_ms pause after each character (chars) or each group (commit, ime); default 100
  seed   shuffles the characters and groups; default 1

Every character is different, so Selkies has to rebind a spare keycode for every one of them.
Baseline run: eEL9_tJG7y6d3WuvZ4pmdoMi
"""
import sys, time, json, random, threading, difflib
sys.path.insert(0, __file__.rsplit("/", 1)[0])
from ws import WS, CDP
from ime import Client, ks


def common_chars(n, seed):
    chars = []
    for hi in range(0xB0, 0xD8):            # GB2312 level 1, sorted by pinyin
        for lo in range(0xA1, 0xFF):
            try:
                chars.append(bytes([hi, lo]).decode("gb2312"))
            except UnicodeDecodeError:
                pass
    chars = chars[:3755]
    random.Random(seed).shuffle(chars)
    return chars[:n]


def groups(chars, seed):
    rnd, out, i = random.Random(seed + 1), [], 0
    while i < len(chars):
        k = rnd.choices([1, 2, 3, 4], weights=[30, 45, 15, 10])[0]
        out.append("".join(chars[i:i + k]))
        i += k
    return out


def main():
    mode = sys.argv[1]
    n = int(sys.argv[2]) if len(sys.argv) > 2 else 3000
    gap = float(sys.argv[3]) / 1000 if len(sys.argv) > 3 else 0.1
    seed = int(sys.argv[4]) if len(sys.argv) > 4 else 1
    chars = common_chars(n, seed)
    expect = "".join(chars)

    cdp = CDP(9399)
    cdp.eval("t.value='';log.length=0;t.focus();1")
    ws = WS("ws://127.0.0.1:3099/api/websockets")

    def drain():
        while True:
            try:
                ws.recv()
            except Exception:
                return
    threading.Thread(target=drain, daemon=True).start()
    ws.send("SETTINGS," + json.dumps({"displayId": "primary", "initialClientWidth": 1600, "initialClientHeight": 1000,
                                       "scaling_dpi": 96, "encoder": "jpeg"}))
    time.sleep(1.5)

    t0 = time.time()
    rnd = random.Random(seed + 2)
    if mode == "chars":
        for ch in chars:
            ws.send(f"kd,{ks(ch)}"); ws.send(f"ku,{ks(ch)}")
            time.sleep(gap)
    elif mode == "commit":
        for w in groups(chars, seed):
            if len(w) >= 2:
                ws.send("co,end," + w)
            else:
                ws.send(f"kd,{ks(w)}"); ws.send(f"ku,{ks(w)}")
            time.sleep(gap)
    elif mode == "ime":
        cl = Client(ws)
        for w in groups(chars, seed):
            cl.comp = ""
            letters = "".join(rnd.choice("abcdefghijklmnopqrstuvwxyz") for _ in range(2 * len(w) + 1))
            for i in range(1, len(letters) + 1):
                cl.update(letters[:i])
                time.sleep(0.03)
            cl.update(w)
            cl.text_input(w)
            time.sleep(gap)
    else:
        raise SystemExit("bad mode")

    # wait until Chrome has stopped receiving text
    last, still = None, 0
    while still < 4:
        time.sleep(1)
        cur = cdp.eval("t.value.length")
        still = still + 1 if cur == last else 0
        last = cur
    got = cdp.eval("t.value")
    log = json.loads(cdp.eval("JSON.stringify(log.filter(e=>e[0]=='kd'&&(e[1]=='Meta'||e[1]=='Alt')))"))
    ws.close()

    sm = difflib.SequenceMatcher(a=expect, b=got, autojunk=False)
    lost, extra = [], []
    for op, a1, a2, b1, b2 in sm.get_opcodes():
        if op in ("delete", "replace"):
            lost.append((a1, expect[a1:a2]))
        if op in ("insert", "replace"):
            extra.append((b1, got[b1:b2]))
    nlost = sum(len(s) for _, s in lost)
    nextra = sum(len(s) for _, s in extra)
    moved = sorted(set("".join(s for _, s in lost)) & set("".join(s for _, s in extra)))
    print(f"mode={mode} n={n} gap={gap*1000:.0f}ms seed={seed} time={time.time()-t0:.0f}s "
          f"expect={len(expect)} got={len(got)} lost={nlost} extra={nextra} moved={len(moved)} meta_keys={len(log)}")
    if lost:
        print("LOST :", lost[:20])
    if extra:
        print("EXTRA:", extra[:20])
    if moved:
        print("MOVED:", "".join(moved[:40]))
    if log:
        print("META :", log[:10])


if __name__ == "__main__":
    main()
