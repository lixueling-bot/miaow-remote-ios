#!/usr/bin/env python3
"""查界面文字的翻译齐不齐：代码里每句中文都要在 zh-Hans / zh-Hant / en 三份 Localizable.strings 里有，多出来的也报。

用法：python3 tools/check_strings.py（在仓库根目录）。有缺的就退出码 1，云端编译会停下。
"""
import glob
import re
import sys

LANGS = ["zh-Hans", "zh-Hant", "en"]
# 不翻译的：演示曲库里的中文专辑、艺人、歌名；行尾写着“// 不翻译”的
SKIP_LINE = re.compile(r'Album\(id: \d+|^\s*tracks: \[|// 不翻译')


def literals(src):
    """源码里的字符串字面量，插值换成 {}"""
    out, i = [], 0
    while i < len(src):
        if src.startswith("//", i):
            j = src.find("\n", i)
            i = len(src) if j < 0 else j
        elif src[i] == '"':
            k, i = parse(src, i, out)
            out.append(k)
        else:
            i += 1
    return out


def parse(s, i, out):
    i += 1
    r = ""
    while s[i] != '"':
        if s.startswith("\\(", i):
            depth, i = 1, i + 2
            while depth:
                if s[i] == '"':
                    k, i = parse(s, i, out)
                    out.append(k)
                    continue
                depth += {"(": 1, ")": -1}.get(s[i], 0)
                i += 1
            r += "{}"
        elif s[i] == "\\":
            r += {"n": "\n", "t": "\t"}.get(s[i + 1], s[i + 1])
            i += 2
        else:
            r += s[i]
            i += 1
    return r, i + 1


def plain(key):
    return re.sub(r"%(?:lld|@)", "{}", key).replace("%%", "%")


used = {}
for f in sorted(glob.glob("MIAOWRemote/*.swift")):
    src = "\n".join(l for l in open(f, encoding="utf-8").read().split("\n") if not SKIP_LINE.search(l))
    for k in literals(src):
        if re.search("[\u4e00-\u9fff]", k):
            used.setdefault(k, f)

bad = 0
for lang in LANGS:
    path = f"MIAOWRemote/{lang}.lproj/Localizable.strings"
    pairs = re.findall(r'^"((?:[^"\\]|\\.)*)" = "((?:[^"\\]|\\.)*)";$', open(path, encoding="utf-8").read(), re.M)
    have = {plain(k) for k, _ in pairs}
    for k in used:
        if k not in have:
            print(f"{path} 缺：{k}（{used[k]}）")
            bad += 1
    for k in have - set(used):
        print(f"{path} 多出来（代码里没有了）：{k}")
        bad += 1
    for k, v in pairs:
        if re.findall(r"%(?:lld|@|%)", k) != re.findall(r"%(?:lld|@|%)", v):
            print(f"{path} 占位符对不上：{k}")
            bad += 1
print(f"代码里 {len(used)} 句，{'有 %d 处不对' % bad if bad else '三种语言都齐'}")
sys.exit(1 if bad else 0)
