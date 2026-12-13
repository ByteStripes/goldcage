"""Contrast: xdotool type binds a scratch keycode and presses it at once (--delay = ms between chars).
usage: xdt.py DELAY_MS [DELAY_MS ...]   (needs lab.sh start)
"""
import sys,subprocess,time,difflib
sys.path.insert(0,'.')
from ws import CDP
TEXT="当前这个项目你看一下输入的时候很多字输入不进去是什么原因你来排查一下我输入的时候就很明显有很多字进不去今天天气很好我们一起去公园散步然后吃饭喝茶聊天看书写字画画唱歌跳舞"
cdp=CDP(9399)
for d in sys.argv[1:]:
    cdp.eval("t.value='';t.focus();1"); time.sleep(0.3)
    subprocess.run(["xdotool","type","--delay",d,TEXT],env={"DISPLAY":":99","PATH":"/usr/bin:/bin","LANG":"en_US.UTF-8","LC_ALL":"en_US.UTF-8"})
    time.sleep(1.5)
    got=cdp.eval("t.value")
    sm=difflib.SequenceMatcher(a=TEXT,b=got,autojunk=False)
    lost=sum(a2-a1 for op,a1,a2,b1,b2 in sm.get_opcodes() if op in("delete","replace"))
    extra=sum(b2-b1 for op,a1,a2,b1,b2 in sm.get_opcodes() if op in("insert","replace"))
    print(f"xdotool delay={d}ms expect={len(TEXT)} got={len(got)} lost={lost} wrong/extra={extra}\n  {got}")
