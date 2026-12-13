"""Drive the isolated Selkies (:3099) the way its web client does, and read back what Chrome received.

usage: drive.py MODE [gap_ms]
  MODE = ascii | chars | commit | pinyin
"""
import sys, time, json, threading, subprocess
sys.path.insert(0, __file__.rsplit("/", 1)[0])
from ws import WS, CDP

TEXT = ("当前这个项目你看一下输入的时候很多字输入不进去是什么原因你来排查一下我输入的时候就很明显有很多字进不去"
        "今天天气很好我们一起去公园散步然后吃饭喝茶聊天看书写字画画唱歌跳舞")
# words as a pinyin IME would commit them (2-4 chars per commit)
WORDS = ["当前", "这个", "项目", "你", "看一下", "输入", "的时候", "很多", "字", "输入", "不进去", "是", "什么", "原因",
         "你来", "排查", "一下", "我", "输入", "的时候", "就", "很明显", "有", "很多", "字", "进不去",
         "今天", "天气", "很好", "我们", "一起", "去", "公园", "散步", "然后", "吃饭", "喝茶", "聊天", "看书",
         "写字", "画画", "唱歌", "跳舞"]


def ks(ch):
    cp = ord(ch)
    return cp if cp < 0x100 else 0x1000000 + cp


def main():
    mode = sys.argv[1]
    gap = float(sys.argv[2]) / 1000 if len(sys.argv) > 2 else 0.25
    cdp = CDP(9399)
    cdp.eval("t.value='';log.length=0;t.focus();1")
    ws = WS("ws://127.0.0.1:3099/api/websockets")
    stop = False

    def drain():
        while not stop:
            try:
                ws.recv()
            except Exception:
                return
    threading.Thread(target=drain, daemon=True).start()
    ws.send("SETTINGS," + json.dumps({"displayId": "primary", "initialClientWidth": 1600, "initialClientHeight": 1000,
                                       "scaling_dpi": 96, "encoder": "jpeg"}))
    time.sleep(1.5)

    if mode == "ascii":
        expect = "hello world"
        for ch in expect:
            ws.send(f"kd,{ks(ch)}"); ws.send(f"ku,{ks(ch)}"); time.sleep(gap)
    elif mode == "chars":  # every char as its own momentary key (single-char commits)
        expect = TEXT
        for ch in TEXT:
            ws.send(f"kd,{ks(ch)}"); ws.send(f"ku,{ks(ch)}"); time.sleep(gap)
    elif mode == "commit":  # words committed by the IME: >=2 chars -> co,end ; 1 char -> kd/ku
        expect = "".join(WORDS)
        for w in WORDS:
            if len(w) >= 2:
                ws.send("co,end," + w)
            else:
                ws.send(f"kd,{ks(w)}"); ws.send(f"ku,{ks(w)}")
            time.sleep(gap)
    else:
        raise SystemExit("bad mode")
    time.sleep(2.0)
    got = cdp.eval("t.value")
    stop = True
    ws.close()
    # alignment summary
    import difflib
    sm = difflib.SequenceMatcher(a=expect, b=got, autojunk=False)
    lost, extra = [], []
    for op, a1, a2, b1, b2 in sm.get_opcodes():
        if op in ("delete", "replace"):
            lost.append(expect[a1:a2])
        if op in ("insert", "replace"):
            extra.append(got[b1:b2])
    print(f"mode={mode} gap={gap*1000:.0f}ms expect={len(expect)} got={len(got)} "
          f"lost={sum(map(len, lost))} extra={sum(map(len, extra))}")
    print("GOT :", got)
    if lost:
        print("LOST:", lost)
    if extra:
        print("EXTRA:", extra)


if __name__ == "__main__":
    main()
