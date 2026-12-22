#!/bin/bash
# App Store 要传的截图：演示模式（App 里自带的假曲库，不用起假播放器），三种语言，
# 6.9 寸 iPhone（1320×2868）和 13 寸 iPad（2064×2752）。小尺寸苹果自己缩放。
# 用法：store_shots.sh MIAOW.app 输出目录 iphone|ipad
set -u
APP="$1"; OUT="$2"; KIND="$3"
BUNDLE=com.miaow.remote
DEMO=http://demo.invalid:47880/
case "$KIND" in iphone) MODEL="Pro Max" ;; ipad) MODEL="iPad Pro 13" ;; *) echo "第三个参数要是 iphone 或 ipad"; exit 1 ;; esac

DEV=$(xcrun simctl list devices available -j | python3 -c "
import json, sys
d = json.load(sys.stdin)['devices']
for rt in sorted(d, reverse=True):
    if 'iOS' not in rt: continue
    for x in d[rt]:
        if sys.argv[1] in x['name']: print(x['udid']); sys.exit()
" "$MODEL")
[ -z "$DEV" ] && { echo "没有 $MODEL 模拟器"; exit 1; }

xcrun simctl boot "$DEV" 2>/dev/null
xcrun simctl bootstatus "$DEV" -b >/dev/null
xcrun simctl ui "$DEV" appearance dark
xcrun simctl status_bar "$DEV" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4 2>/dev/null
xcrun simctl install "$DEV" "$APP"

shoot() {   # 语言 地区 名字 启动参数…
  local lang=$1 loc=$2 name=$3; shift 3
  local dir="$OUT/$lang/$KIND" f
  mkdir -p "$dir"; f="$dir/$name.png"
  xcrun simctl terminate "$DEV" $BUNDLE 2>/dev/null
  xcrun simctl launch "$DEV" $BUNDLE -AppleLanguages "($lang)" -AppleLocale "$loc" -shotNoBanner YES "$@" >/dev/null
  sleep "${WAIT:-25}"   # Intel 的云端机器慢，9 秒时有的页面还在转圈
  xcrun simctl io "$DEV" screenshot "$f" >/dev/null
  if [ "$(stat -f%z "$f")" -lt 90000 ]; then sleep 8; xcrun simctl io "$DEV" screenshot "$f" >/dev/null; echo "（$lang $name 像是黑屏，重截了）"; fi
  echo "$lang $name $(sips -g pixelWidth -g pixelHeight "$f" | awk '/pixel/{printf "%s ", $2}')"
}

WAIT=40 shoot en en_US warmup -server $DEMO     # 模拟器刚开机时慢，第一张不要
rm -f "$OUT/en/$KIND/warmup.png"
# 连接页要列出一台播放器：像真播放器一样用 Bonjour 广播自己
dns-sd -R "MIAOW (Living Room)" _miaow._tcp local 47880 a=192.168.1.20:47880 h="Living Room" api=1 >/dev/null 2>&1 &
ADV=$!
trap 'kill $ADV 2>/dev/null' EXIT
for l in "en en_US" "zh-Hans zh_CN" "zh-Hant zh_TW"; do
  shoot $l 1_albums      -server $DEMO -shotTab 0
  shoot $l 2_now_playing -server $DEMO -shotTab 0 -shotNowPlaying YES
  shoot $l 3_album       -server $DEMO -shotTab 0 -shotAlbum 3
  shoot $l 4_cartridges  -server $DEMO -shotTab 3
  shoot $l 5_identify    -server $DEMO -shotTab 0 -shotAlbum 5 -shotIdentify YES
  shoot $l 6_connect     -server ""
done
xcrun simctl shutdown "$DEV"
