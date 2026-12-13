"""Rebuild the text an app *should* hold from an xrec.py log + a keymap snapshot taken at record start.

usage: decode.py KEYMAP_SNAPSHOT RECLOG [--trace]
"""
import re, sys

snap, rec = sys.argv[1], sys.argv[2]
trace = "--trace" in sys.argv

# keycode -> (unshifted, shifted) keysym names from `xmodmap -pke`
km = {}
for line in open(snap):
    m = re.match(r"keycode\s+(\d+) =\s*(.*)", line)
    if m:
        syms = m.group(2).split()
        km[int(m.group(1))] = (syms[0] if syms else "NoSymbol", syms[1] if len(syms) > 1 else (syms[0] if syms else "NoSymbol"))

NAMED = {"space": " ", "comma": ",", "period": ".", "apostrophe": "'", "minus": "-", "equal": "=", "slash": "/",
         "semicolon": ";", "bracketleft": "[", "bracketright": "]", "backslash": "\\", "grave": "`",
         "exclam": "!", "question": "?", "colon": ":", "quotedbl": '"', "less": "<", "greater": ">",
         "parenleft": "(", "parenright": ")", "underscore": "_", "plus": "+", "at": "@", "numbersign": "#",
         "dollar": "$", "percent": "%", "asciicircum": "^", "ampersand": "&", "asterisk": "*",
         "braceleft": "{", "braceright": "}", "bar": "|", "asciitilde": "~", "Return": "\n"}


def sym_to_text(name):
    if name.startswith("U") and re.fullmatch(r"U[0-9A-Fa-f]{4,6}", name):
        return chr(int(name[1:], 16))
    if len(name) == 1:
        return name
    return NAMED.get(name)


buf, shift = [], False
events = []
for line in open(rec):
    p = line.split()
    if len(p) < 3:
        continue
    t, kind = float(p[0]), p[2]
    if kind == "MAP":
        for kv in p[5:]:
            kc, ks = kv.split("=", 1)
            m = re.match(r"U\+([0-9A-F]+)", ks)
            name = ("U%s" % m.group(1)) if m else ks
            km[int(kc)] = (name, name)
    elif kind == "KEY" and p[3] == "press":
        kc = int(p[4])
        un, sh = km.get(kc, ("NoSymbol", "NoSymbol"))
        name = sh if shift else un
        if name in ("Shift_L", "Shift_R"):
            shift = True
        elif name == "BackSpace":
            if buf:
                buf.pop()
        else:
            txt = sym_to_text(name)
            if txt is not None:
                buf.append(txt)
        if trace:
            print("%9.1f kc=%3d %-12s -> %s" % (t, kc, name, "".join(buf)[-30:]))
    elif kind == "KEY" and p[3] == "release":
        kc = int(p[4])
        if km.get(kc, ("",))[0] in ("Shift_L", "Shift_R"):
            shift = False
print("".join(buf))
