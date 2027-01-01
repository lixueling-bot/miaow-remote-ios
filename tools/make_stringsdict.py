#!/usr/bin/env python3
"""从三份 Localizable.strings 生成三份 Localizable.stringsdict（系统先查它，再查 .strings）：
中文：iPad 上把“手机”说成“iPad”；英文：数字是 1 的时候用单数。

用法：python3 tools/make_stringsdict.py（在仓库根目录，改过 .strings 或下面的表以后跑一次）；加 --check 只核对，不一致退出码 1。
"""
import re
import sys
from xml.sax.saxutils import escape

# 说的是别的东西（电脑上“手机遥控”那一项、“连接手机”那个按钮）：不换
KEEP = ["手机遥控", "手机 / 平板遥控", "连接手机", "手機遙控", "手機 / 平板遙控", "連接手機", "連線手機"]

# 英文里带数字的句子：每个数字一个词，(单数, 复数)。没列的照 .strings 里的
EN = {
    "%lld 首 · %@": ("{0} · %2$@", [("%d track", "%d tracks")]),
    "有 %lld 个识别候选待确认": ("{0} to review", [("%d match", "%d matches")]),
    "%lld 张专辑 · %lld 首": ("{0} · {1}", [("%d album", "%d albums"), ("%d track", "%d tracks")]),
    "  %lld 张": ("  {0}", [("%d album", "%d albums")]),
    "%lld 首 / 你的 %lld 首": ("{0} / yours: {1}", [("%d track", "%d tracks"), ("%d", "%d")]),
    "%lld 张专辑": ("{0}", [("%d album", "%d albums")]),
    "%lld 首": ("{0}", [("%d track", "%d tracks")]),
    "%lld 张专辑 · 听过 %lld 次": ("{0} · {1}", [("%d album", "%d albums"), ("%d play", "%d plays")]),
    "看到 %lld 个文件，读出 %lld 张专辑、%lld 首歌。": ("{0} seen: {1}, {2}.", [("%d file", "%d files"), ("%d album", "%d albums"), ("%d track", "%d tracks")]),
    "有 %lld 个文件读不出来。": ("{0} could not be read.", [("%d file", "%d files")]),
    "正在扫描，已读出 %lld 张": ("Scanning, {0} so far", [("%d album", "%d albums")]),
    "这里有 %lld 个歌的文件，但里面不是音乐：每个都不到 4 KB，多半是下载失败时留下的。请从原来的地方重新下载。": (
        "{0} under 4 KB, most likely left behind by a failed download. Please download it again from the original source.",
        [("There is %d music file here, but it holds no music: it is", "There are %d music files here, but they hold no music: each is")]),
}


def pairs(lang):
    t = open(f"MIAOWRemote/{lang}.lproj/Localizable.strings", encoding="utf-8").read()
    un = lambda s: s.replace('\\"', '"').replace("\\n", "\n")
    return [(un(k), un(v)) for k, v in re.findall(r'^"((?:[^"\\]|\\.)*)" = "((?:[^"\\]|\\.)*)";$', t, re.M)]


def ipad(s):
    for i, w in enumerate(KEEP):
        s = s.replace(w, chr(0xE000 + i))
    s = re.sub("手机|手機|iPhone", "iPad", s)
    s = re.sub(r"(?<=[\u4e00-\u9fff])iPad", " iPad", s)
    s = re.sub(r"iPad(?=[\u4e00-\u9fff])", "iPad ", s)
    for i, w in enumerate(KEEP):
        s = s.replace(chr(0xE000 + i), w)
    return s


def xml(body):
    return ('<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
            "<!-- tools/make_stringsdict.py 生成的，别手改 -->\n<plist version=\"1.0\">\n<dict>\n" + "".join(body) + "</dict>\n</plist>\n")


def s(k, v, pad):
    return f"{pad}<key>{escape(k)}</key>\n{pad}<string>{escape(v)}</string>\n"


def chinese(lang):
    out = []
    for k, v in pairs(lang):
        n = ipad(v)
        if n != v:
            out.append(f"\t<key>{escape(k)}</key>\n\t<dict>\n\t\t<key>NSStringDeviceSpecificRuleType</key>\n\t\t<dict>\n"
                       + s("ipad", n, "\t\t\t") + s("other", v, "\t\t\t") + "\t\t</dict>\n\t</dict>\n")
    return xml(out)


def english():
    known = {k for k, _ in pairs("en")}
    out = []
    for k, (whole, words) in EN.items():
        if k not in known:
            sys.exit(f"英文单复数表里的这句，.strings 里没有：{k}")
        d = ""
        for i, (one, other) in enumerate(words):
            whole = whole.replace("{%d}" % i, f"%{i + 1}$#@n{i}@")
            d += (f"\t\t<key>n{i}</key>\n\t\t<dict>\n" + s("NSStringFormatSpecTypeKey", "NSStringPluralRuleType", "\t\t\t")
                  + s("NSStringFormatValueTypeKey", "lld", "\t\t\t") + s("one", one.replace("%d", "%lld"), "\t\t\t") + s("other", other.replace("%d", "%lld"), "\t\t\t") + "\t\t</dict>\n")
        out.append(f"\t<key>{escape(k)}</key>\n\t<dict>\n" + s("NSStringLocalizedFormatKey", whole, "\t\t") + d + "\t</dict>\n")
    return xml(out)


bad = 0
for lang, text in [("zh-Hans", chinese("zh-Hans")), ("zh-Hant", chinese("zh-Hant")), ("en", english())]:
    path = f"MIAOWRemote/{lang}.lproj/Localizable.stringsdict"
    if "--check" in sys.argv:
        try:
            same = open(path, encoding="utf-8").read() == text
        except FileNotFoundError:
            same = False
        if not same:
            print(f"{path} 过时了：跑一次 python3 tools/make_stringsdict.py")
            bad = 1
    else:
        open(path, "w", encoding="utf-8").write(text)
sys.exit(bad)
