# MIAOW 遥控（iPhone / iPad）

在 iPhone、iPad 上遥控家里的 MIAOW 播放器（Windows 电脑上的 MIAOW播放器.exe）：浏览专辑墙、点歌、控制播放、看卡带库，也能改专辑资料、换封面、对照识别候选。
只在家里 Wi-Fi 上用，不配对。接口说明见播放器源码旁的 `遥控接口.md`。

## 播放器那边

设置 → 手机 / 平板遥控 → 勾上。那一行会写出地址（例如 `http://192.168.1.124:47880/`），在 App 里填一次。第一次打开时 Windows 防火墙会问，要点“允许”。

## 找播放器（0.2.0 起）

- 连接页一打开就在 Wi-Fi 里自动找：把手机所在网段（最多 254 个地址）的 47880 端口挨个问一下 `/v1/info`，找到的列出来，点一下就连。也可以照旧手填地址。播放器那边不用改。
- 电脑换了 IP（路由器重新分配）：App 连着 3 秒连不上，就先试播放器报过的其他地址和“电脑名.local”，再扫一遍网段，认出原来那台（电脑名相同）就自动换过去。
- 只放开局域网 http（`NSAllowsLocalNetworking`），不再放开任意 http。
- 电脑界面忙（503）时，读的请求等 1.2 秒自动再问一次。

## 扫码连接（0.3.0 起）

- 电脑上 设置 → 手机 / 平板遥控 那一行有个二维码（播放器 `QrCode.cs` 生成，不用第三方库）。连接页点“扫码连接”扫一下就连上。
- 二维码内容：`miaow://connect?a=192.168.1.124:47880,10.0.0.5:47880&h=电脑名`。电脑有几张网卡就列几个地址，App 一起问，先回上来的（电脑名对得上的优先）就用它。
- 用 iPhone 自带相机扫也行：会提示“在 MIAOW 中打开”（App 注册了 `miaow://`），已经连着别的播放器时会换过去。
- 也认直接写地址的二维码（`http://192.168.1.124:47880/`），只认局域网地址。
- 第一次扫要允许相机；没给权限时连接页照样能自动找、手填。

## 编译（没有 Mac）

这台 Windows 电脑编不了 iPhone App。代码推到 GitHub 后，`.github/workflows/ios.yml` 在 GitHub 的 Mac 机器上：

1. 用 XcodeGen 按 `project.yml` 生成工程，编译给模拟器；
2. 起一个假播放器（`mock/mock_server.py`，数据都是编的），在 iPhone、iPad 模拟器上打开 App 截图；
3. 编一个**没签名**的 `MIAOW-unsigned.ipa`。

截图和 ipa 在那次运行页面下面的 Artifacts 里。

## 装到手机

- **不花钱**：Windows 上装 Sideloadly（或 AltStore），用你自己的 Apple ID 给 `MIAOW-unsigned.ipa` 签名、通过数据线装上。iPhone 上要打开“开发者模式”，并在 设置 → 通用 → VPN 与设备管理 里信任。免费签名 7 天过期，过期要重签一次。
- **花 99 美元 / 年**（苹果开发者账号）：走 TestFlight，装一次能用 90 天、有新版自动提示。仓库 Secrets 里放了 API 密钥后，云端编译会自动签名、上传（`testflight` 那一段；没放密钥就跳过）。怎么注册、建密钥、放密钥见 `开发者账号和TestFlight.md`。

## 文件

| 路径 | 内容 |
|---|---|
| `MIAOWRemote/*.swift` | App（SwiftUI，iOS 16 起，iPhone + iPad） |
| `project.yml` | XcodeGen 工程描述 |
| `mock/mock_server.py` | 假播放器，云端截图用 |
| `tools/screenshots.sh` | 模拟器截图 |
| `tools/make_icon.ps1` | 画 App 图标（Windows 上跑） |
| `tools/ExportOptions.plist` | 传 TestFlight 的导出设置 |
