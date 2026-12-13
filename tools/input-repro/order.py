"""Ordering test: is a co,end batch injected before/after key events that follow it?"""
import sys, time, json, threading
sys.path.insert(0, __file__.rsplit("/", 1)[0])
from ws import WS, CDP

BS = 0xFF08
def ks(ch):
    cp = ord(ch); return cp if cp < 0x100 else 0x1000000 + cp

cdp = CDP(9399)
ws = WS("ws://127.0.0.1:3099/api/websockets")
threading.Thread(target=lambda: [ws.recv() for _ in iter(int, 1)], daemon=True).start()
ws.send("SETTINGS," + json.dumps({"displayId": "primary", "initialClientWidth": 1600, "initialClientHeight": 1000}))
time.sleep(1.5)

def mom(k):
    ws.send(f"kd,{k}"); ws.send(f"ku,{k}")

def run(name, steps, expect):
    cdp.eval("t.value='';t.focus();1"); time.sleep(0.3)
    for s in steps:
        if isinstance(s, float):
            time.sleep(s)
        elif s.startswith("co:"):
            ws.send("co,end," + s[3:])
        elif s == "BS":
            mom(BS)
        else:
            for c in s:
                mom(ks(c))
    time.sleep(1.5)
    got = cdp.eval("t.value")
    print(("OK  " if got == expect else "BAD ") + f"{name}: expect={expect!r} got={got!r}")

N = int(sys.argv[1]) if len(sys.argv) > 1 else 3
for i in range(N):
    run("commit then 2xBS", ["abc", "co:你好", "BS", "BS"], "abc")
    run("commit then letters", ["abc", "co:你好", "xyz"], "abc你好xyz")
    run("letters, 3xBS, commit (pinyin flow)", ["nih", "BS", "BS", "BS", "co:你好"], "你好")
    run("commit, commit, BS", ["co:很明", "co:显有", "BS"], "很明显")
    run("inline-preview IME", ["co:很m", "i", "BS", "BS", "co:明x", "BS", "co:显"], "很明显")
    run("unicode char then BS", ["a", "字", "BS", "b"], "ab")
