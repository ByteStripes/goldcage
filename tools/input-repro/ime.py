"""Replay a macOS-Pinyin composition stream through Selkies exactly as selkies-core.js does it
(_compositionUpdate -> _streamTextDiff -> BackSpace + kd/ku or co,end), then read what Chrome got.

usage: ime.py [letter_gap_ms] [word_gap_ms] [final_update 0|1]
"""
import sys, time, json, threading, difflib
sys.path.insert(0, __file__.rsplit("/", 1)[0])
from ws import WS, CDP

WORDS = [("当前", "dang qian"), ("这个", "zhe ge"), ("项目", "xiang mu"), ("你", "ni"), ("看一下", "kan yi xia"),
         ("输入", "shu ru"), ("的时候", "de shi hou"), ("很多", "hen duo"), ("字", "zi"), ("输入", "shu ru"),
         ("不进去", "bu jin qu"), ("是", "shi"), ("什么", "shen me"), ("原因", "yuan yin"), ("你来", "ni lai"),
         ("排查", "pai cha"), ("一下", "yi xia"), ("我", "wo"), ("输入", "shu ru"), ("的时候", "de shi hou"),
         ("就", "jiu"), ("很明显", "hen ming xian"), ("有", "you"), ("很多", "hen duo"), ("字", "zi"),
         ("进不去", "jin bu qu"), ("今天", "jin tian"), ("天气", "tian qi"), ("很好", "hen hao"), ("我们", "wo men"),
         ("一起", "yi qi"), ("去", "qu"), ("公园", "gong yuan"), ("散步", "san bu"), ("然后", "ran hou"),
         ("吃饭", "chi fan"), ("喝茶", "he cha"), ("聊天", "liao tian"), ("看书", "kan shu"), ("写字", "xie zi")]
BS = 0xFF08


def ks(ch):
    cp = ord(ch)
    return cp if cp < 0x100 else 0x1000000 + cp


class Client:
    def __init__(self, ws):
        self.ws, self.comp = ws, ""

    def momentary(self, k):
        self.ws.send(f"kd,{k}"); self.ws.send(f"ku,{k}")

    def diff(self, old, new, as_commit):
        a = 0
        while a < len(old) and a < len(new) and old[a] == new[a]:
            a += 1
        for _ in range(len(old) - a):
            self.momentary(BS)
        s = [(c, ks(c)) for c in new[a:]]
        if not as_commit or not self.commit(s):
            for _, k in s:
                self.momentary(k)
        return new

    def commit(self, s):
        if len(s) < 2 or not any(k >= 0x1000000 for _, k in s):
            return False
        self.ws.send("co,end," + "".join(c for c, _ in s))
        return True

    def update(self, data):
        self.comp = self.diff(self.comp, data, True)

    def text_input(self, data):  # _handleTextInput while composing
        if self.comp == data:
            self.comp = ""
        else:
            self.update("")
            s = [(c, ks(c)) for c in data]
            if not self.commit(s):
                for _, k in s:
                    self.momentary(k)


def main():
    lg = float(sys.argv[1]) / 1000 if len(sys.argv) > 1 else 0.08
    wg = float(sys.argv[2]) / 1000 if len(sys.argv) > 2 else 0.3
    final_update = (sys.argv[3] == "1") if len(sys.argv) > 3 else True
    cdp = CDP(9399)
    cdp.eval("t.value='';log.length=0;t.focus();1")
    ws = WS("ws://127.0.0.1:3099/api/websockets")
    threading.Thread(target=lambda: [ws.recv() for _ in iter(int, 1)], daemon=True).start()
    ws.send("SETTINGS," + json.dumps({"displayId": "primary", "initialClientWidth": 1600, "initialClientHeight": 1000}))
    time.sleep(1.5)
    cl = Client(ws)
    expect = ""
    for word, py in WORDS:
        cl.comp = ""
        typed = ""
        for ch in py.replace(" ", ""):  # user types letters; IME shows syllables separated by spaces
            typed += ch
            # marked text: syllables of what has been typed so far, separated by spaces
            shown, n = "", 0
            for syl in py.split(" "):
                take = syl[: max(0, len(typed) - n)]
                if take:
                    shown += (" " if shown else "") + take
                n += len(syl)
            cl.update(shown)
            time.sleep(lg)
        if final_update:
            cl.update(word)
        cl.text_input(word)
        expect += word
        time.sleep(wg)
    time.sleep(2.0)
    got = cdp.eval("t.value")
    ws.close()
    sm = difflib.SequenceMatcher(a=expect, b=got, autojunk=False)
    lost = [expect[a1:a2] for op, a1, a2, b1, b2 in sm.get_opcodes() if op in ("delete", "replace")]
    extra = [got[b1:b2] for op, a1, a2, b1, b2 in sm.get_opcodes() if op in ("insert", "replace")]
    print(f"ime letter_gap={lg*1000:.0f}ms word_gap={wg*1000:.0f}ms final_update={final_update} "
          f"expect={len(expect)} got={len(got)} lost={sum(map(len, lost))} extra={sum(map(len, extra))}")
    print("GOT :", got)
    if lost: print("LOST:", lost)
    if extra: print("EXTRA:", extra)


if __name__ == "__main__":
    main()
