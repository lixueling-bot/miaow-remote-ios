#!/bin/bash
# 在几种尺寸的 iPhone 和 iPad 模拟器上打开 App（连 127.0.0.1:8099 的假播放器），每个页面截一张图
# 用法：screenshots.sh MIAOW.app 输出目录
set -u
APP="$1"; OUT="$2"
mkdir -p "$OUT"
BUNDLE=com.miaow.remote
SERVER=http://127.0.0.1:8099/

# 按名字挑模拟器（取最新的 iOS 版本里第一台名字以它开头的；"Pro Max" 这类就按包含来找）
pick() {
  xcrun simctl list devices available -j | python3 -c "
import json, sys
key = sys.argv[1]
d = json.load(sys.stdin)['devices']
for rt in sorted(d, reverse=True):
    if 'iOS' not in rt: continue
    for x in d[rt]:
        n = x['name']
        if n.startswith(key) or (' ' in key and key in n): print(x['udid']); sys.exit()
" "$1"
}

shoot() {   # 设备 名字 启动参数…
  local dev=$1 name=$2; shift 2
  xcrun simctl terminate "$dev" $BUNDLE 2>/dev/null
  xcrun simctl launch "$dev" $BUNDLE "$@" >/dev/null
  sleep 7
  xcrun simctl io "$dev" screenshot "$OUT/$name.png" >/dev/null && echo "截图 $name"
}

prep() {   # 设备 → 开机、深色、装 App
  local dev=$1
  xcrun simctl boot "$dev" 2>/dev/null
  xcrun simctl bootstatus "$dev" -b >/dev/null
  xcrun simctl ui "$dev" appearance dark
  xcrun simctl status_bar "$dev" override --time 9:41 --batteryState charged --batteryLevel 100 2>/dev/null
  xcrun simctl install "$dev" "$APP"
}

# 主力的两台：每个页面都截
for kind in iPhone iPad; do
  dev=$(pick $kind)
  if [ -z "$dev" ]; then echo "没有 $kind 模拟器"; continue; fi
  echo "$kind 模拟器 $dev"
  prep "$dev"
  k=$(echo $kind | tr 'A-Z' 'a-z')
  shoot "$dev" "${k}_1_连接页"
  # 扫码连接走的路：系统相机扫到二维码 = 用 miaow:// 打开 App。第一个地址故意连不上，看会不会用第二个
  xcrun simctl openurl "$dev" "miaow://connect?a=10.255.255.1:47880,127.0.0.1:8099&h=MOCK-PC"
  sleep 6
  xcrun simctl io "$dev" screenshot "$OUT/${k}_1b_扫码连上.png" >/dev/null && echo "截图 ${k}_1b_扫码连上"
  shoot "$dev" "${k}_2_专辑墙"   -server $SERVER -shotTab 0
  shoot "$dev" "${k}_3_专辑页"   -server $SERVER -shotTab 0 -shotAlbum 3
  shoot "$dev" "${k}_4_正在播放" -server $SERVER -shotTab 0 -shotNowPlaying YES
  shoot "$dev" "${k}_5_卡带库"   -server $SERVER -shotTab 3
  shoot "$dev" "${k}_6_艺人"     -server $SERVER -shotTab 1
  shoot "$dev" "${k}_7_更多"     -server $SERVER -shotTab 4
  shoot "$dev" "${k}_8_识别"     -server $SERVER -shotTab 0 -shotAlbum 5 -shotIdentify YES
  xcrun simctl shutdown "$dev"
done

# 其他尺寸：最小的 iPhone、最大的 iPhone、最小和最大的 iPad，只看最容易出问题的三页
for kind in "iPhone SE" "Pro Max" "iPad mini" "iPad Pro 13"; do
  dev=$(pick "$kind")
  if [ -z "$dev" ]; then echo "没有 $kind 模拟器"; continue; fi
  echo "$kind 模拟器 $dev"
  prep "$dev"
  k=$(echo "$kind" | tr 'A-Z ' 'a-z_')
  shoot "$dev" "z_${k}_专辑墙"   -server $SERVER -shotTab 0
  shoot "$dev" "z_${k}_专辑页"   -server $SERVER -shotTab 0 -shotAlbum 3
  shoot "$dev" "z_${k}_正在播放" -server $SERVER -shotTab 0 -shotNowPlaying YES
  xcrun simctl shutdown "$dev"
done
ls -la "$OUT"
