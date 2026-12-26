#!/bin/bash
# iPhone Duo 模拟器上每个主要页面截一张（演示模式，不用起假播放器）。
# 模拟器没有“开合”的命令行，用 Device Hub 窗口上的按钮换姿势；点不到时至少截得到开机时的那个姿势。
# 用法：duo_shots.sh MIAOW.app 输出目录
set -u
APP="$1"; OUT="$2"; mkdir -p "$OUT"
BUNDLE=com.miaow.remote
DEV=$(xcrun simctl list devices available | grep "iPhone Duo" | tail -1 | grep -oE '[0-9A-F]{8}-[0-9A-F-]{27}')
[ -z "$DEV" ] && { echo "::error::没有 iPhone Duo 模拟器"; xcrun simctl list devices available; exit 1; }
xcrun simctl boot "$DEV" 2>/dev/null
xcrun simctl bootstatus "$DEV" -b >/dev/null
xcrun simctl ui "$DEV" appearance dark
xcrun simctl install "$DEV" "$APP"
echo "== 屏幕"; xcrun simctl io "$DEV" enumerate
echo "== Device Hub"; ls -d /Applications/Xcode*.app/Contents/Developer/Applications/* /Applications/Xcode*.app/Contents/Applications/* 2>/dev/null

page() {   # 前缀 名字 启动参数…：两块屏幕都试着截，没亮的那块截不到
  local pre=$1 name=$2; shift 2
  xcrun simctl terminate "$DEV" $BUNDLE 2>/dev/null
  xcrun simctl launch "$DEV" $BUNDLE -AppleLanguages "(zh-Hans)" -server http://demo.invalid:47880/ "$@" >/dev/null
  sleep 9
  snap "${pre}_$name"
}
snap() {
  xcrun simctl io "$DEV" screenshot "$OUT/$1.png" >/dev/null 2>&1
  echo "截图 $1 $(sips -g pixelWidth -g pixelHeight "$OUT/$1.png" 2>/dev/null | awk '/pixel/{printf "%s ", $2}')"
}
pages() {
  page "$1" 1_专辑墙 -shotTab 0
  page "$1" 2_专辑页 -shotTab 0 -shotAlbum 3
  page "$1" 3_正在播放 -shotTab 0 -shotNowPlaying YES
  page "$1" 4_艺人 -shotTab 1
  page "$1" 5_搜索 -shotTab 2
}
# 打开页：没给播放器地址就停在这里（云端找不到播放器，等到显示“没找到”再截一张）
xcrun simctl launch "$DEV" $BUNDLE -AppleLanguages "(zh-Hans)" >/dev/null
sleep 5; snap a_开机姿势_0_打开页_正在找
sleep 20; snap a_开机姿势_0_打开页_没找到
pages a_开机姿势

echo "== 打开 Device Hub，看有哪些按钮"
HUB=$(ls -d /Applications/Xcode*.app/Contents/Developer/Applications/*Hub*.app /Applications/Xcode*.app/Contents/Applications/*Hub*.app 2>/dev/null | head -1)
if [ -n "$HUB" ]; then
  open "$HUB" --args -CurrentDeviceUDID "$DEV"; sleep 12
  P=$(basename "$HUB" .app)
  osascript -e "tell application \"System Events\" to tell process \"$P\" to get name of every menu item of every menu of every menu bar item of menu bar 1"
  osascript -e "tell application \"System Events\" to tell process \"$P\" to get {role, description, name, help} of every UI element of entire contents of window 1" | tr ',' '\n' | grep -v "missing value" | head -150
  screencapture -x "$OUT/z_DeviceHub.png"
fi
xcrun simctl shutdown "$DEV"
