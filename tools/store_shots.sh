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

LOG="$(xcrun simctl get_app_container "$DEV" $BUNDLE data)/tmp/demo.log"

# 云端机器有快有慢，不能死等几秒：App 把问过演示播放器的东西记进 demo.log，等到这一页要的都问过了再截
ready() {   # 要问过的路径 至少几次
  for _ in $(seq 120); do
    if grep -qx /v1/state "$LOG" 2>/dev/null && [ "$(grep -cx "$1" "$LOG")" -ge "$2" ]; then return 0; fi
    sleep 1
  done
  return 1
}

shoot() {   # 语言 地区 名字 等哪个路径 几次 启动参数…
  local lang=$1 loc=$2 name=$3 path=$4 n=$5; shift 5
  local dir="$OUT/$lang/$KIND" f
  mkdir -p "$dir"; f="$dir/$name.png"
  xcrun simctl terminate "$DEV" $BUNDLE 2>/dev/null
  rm -f "$LOG"
  xcrun simctl launch "$DEV" $BUNDLE -AppleLanguages "($lang)" -AppleLocale "$loc" -shotNoBanner YES -server $DEMO "$@" >/dev/null
  ready "$path" "$n" || { echo "::error::$lang $name 等了两分钟还没加载完"; FAILED=1; }
  sleep 10   # 封面画出来、弹窗升起来
  xcrun simctl io "$DEV" screenshot "$f" >/dev/null 2>&1
  echo "$lang $name $(sips -g pixelWidth -g pixelHeight "$f" | awk '/pixel/{printf "%s ", $2}')"
}

FAILED=0
for l in "en en_US" "zh-Hans zh_CN" "zh-Hant zh_TW"; do
  shoot $l 1_albums      /v1/cover 6            -shotTab 0
  shoot $l 2_now_playing /v1/cover 1            -shotTab 0 -shotNowPlaying YES
  shoot $l 3_album       /v1/album 1            -shotTab 0 -shotAlbum 3
  shoot $l 4_browse      /v1/albums/tags 1      -shotTab 1 -groupKind composer
  shoot $l 5_identify    /v1/album/candidates 1 -shotTab 0 -shotAlbum 5 -shotIdentify YES
done
xcrun simctl shutdown "$DEV"
exit $FAILED
