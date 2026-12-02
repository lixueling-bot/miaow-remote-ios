# 播放器那边的二维码

播放器（ShuBo，WPF / .NET 4.8）的源码不在这个仓库，在电脑上 `数播6\原生播放器\`。这里放的是要加进播放器的文件：

- `QrCode.cs`：二维码编码器（字节模式、纠错 M、版本 1～10），不用第三方库，C# 5 能编。
  `QrCode.RemoteLink()` 生成 `miaow://connect?a=IP:端口,…&h=电脑名`，`QrCode.RemoteImage()` 出图（WPF `BitmapSource`）。
  放进设置页“手机 / 平板遥控”那一行：遥控打开时显示，关了就藏起来。
- `qr_reference.py`：同一套算法的 Python 版，用来对照（用 zxing 解码验证过）。
  对照值：`miaow://connect?a=192.168.1.124:47880,10.0.0.5:47880&h=DESKTOP-8H5S5H5` → 37×37，
  每行 0/1 用 `\n` 连起来的 SHA-256 = `b03bc1a62d9e3892d23daec173b7fbd3df6a8c8a385647d3d9436bc20a2b7e6e`；
  200 个 `x` → 57×57，`64e9db0f7dcfa486be63739a1efef2c8324387cf233f7686c75d9b4e079a8873`。
