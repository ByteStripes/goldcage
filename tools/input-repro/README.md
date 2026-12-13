# 输入丢字复现工具

在 ClaudeBox 桌面容器的终端里运行（需要容器里的 Selkies、Xvfb、Chrome）。
排查经过和结论见 [docs/input-drop.md](../../docs/input-drop.md)。

## 隔离测试台

`lab.sh` 另起一块虚拟屏 `:99`、一个只监听 `127.0.0.1:3099` 的 Selkies，再起一个临时配置的测试 Chrome，打开 `page.html` 里的文本框。
它不碰正在使用的桌面 `:1` 和端口 3000，测试 Chrome 不登录任何账号。

```bash
./lab.sh start              # 测试 Chrome 用 keysync（修复后）
KEYSYNC=0 ./lab.sh start    # 测试 Chrome 不用 keysync（修复前，用来复现）
./lab.sh stop               # 停掉并删除测试目录
```

## 打字脚本

脚本按 Selkies 网页客户端的协议发消息（`kd,`/`ku,` 按键、`co,end,` 整段提交），再通过 Chrome DevTools 读回文本框内容，报告丢了哪些字、多了哪些字。

| 脚本 | 模拟的输入 |
|---|---|
| `drive.py ascii 30` | 英文，每 30ms 一个字符（检查测试台是否正常） |
| `drive.py chars 60` | 汉字逐个发送 |
| `drive.py commit 300` | 按词提交：两个字以上用 `co,end,`，单字用按键，词间隔 300ms |
| `ime.py 80 300 1` | Mac 拼音输入法的完整过程：拼音字母逐个上屏 → 退格删掉 → 提交汉字 |
| `order.py` | 提交与退格、字母交错时的顺序是否正确 |
| `xdt.py 0 5 12` | 对照：`xdotool type` 绑定后立刻按键（间隔为 0 时必然丢字） |

## 模拟应用卡顿

`stall.sh 停的秒数 跑的秒数` 反复冻结测试 Chrome 的主进程，模拟 Claude 桌面版主线程被占用：

```bash
KEYSYNC=0 ./lab.sh start
./stall.sh 0.04 0.06 &        # 每 100ms 冻结 40ms
python3 drive.py commit 300   # 修复前：会丢字、错字
kill %1
./lab.sh stop
```

## 记录真实桌面上的注入过程

`xrec.py` 用 X 的 RECORD 扩展只读地记录三类内容：谁改了键码映射、Selkies 用 XTEST 按了哪些键、服务器实际产生的按键。
`decode.py` 把记录还原成应用"应该"收到的文字，用来和实际看到的文字对照。

```bash
DISPLAY=:1 xmodmap -pke > snap.txt                 # 开始前的键码表
DISPLAY=:1 python3 xrec.py 120 rec.log             # 记录 120 秒，期间正常打字
python3 decode.py snap.txt rec.log                 # 还原出的文字
python3 decode.py snap.txt rec.log --trace         # 逐键过程
```

**注意：** 记录文件里是你的真实按键内容。用完立刻删除，不要提交到仓库。
