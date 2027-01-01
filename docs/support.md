# MIAOW for iPhone and iPad: Help

[中文](#使用帮助)

MIAOW for iPhone and iPad does two things. It is the remote for the MIAOW music player on your computer, and it can play the music stored on the device by itself.

- **As a remote** you need the player running on a Windows PC or a Mac: [download it here](https://github.com/lixueling-bot/miaow-player/releases). See “Connect” below.
- **To listen on the device alone** you need no computer. See “Listen on this device alone” below.

**Just want a look?** Tap the small word “Demo” at the bottom of the first screen (“Try the demo” in older versions). The demo uses a made-up library and plays no sound.

## Listen on this device alone

1. On the first screen, tap **Music on this device**. Once the app is connected to a computer, the same page is under **More**.
2. Tap **Add folder…** and pick a folder that holds your music, on the device or in iCloud Drive. Every folder with songs in it becomes one album. MIAOW only reads the folder: it copies nothing and deletes nothing.
3. Open the folder, tap an album, then tap **Play**. The sound comes from the speaker, headphones or Bluetooth, and goes on when the screen is locked.

Good to know:

- It reads FLAC, ALAC, WAV, AIFF, MP3, AAC, APE, WavPack, TTA and DSD. An album stored as one file with a CUE sheet is split into songs.
- Songs that are still in iCloud are downloaded when they are played. Before you listen with the screen locked, download them to the device first (in the Files app): with the screen locked, a song that is still in iCloud may not start.
- On Wi-Fi the app looks up missing covers and credits. For that it sends the album's title, artist and song lengths to MIAOW's identification service, with no account and no device ID. To stop it, turn off **Find covers and credits** on the same page.
- With MIAOW player 1.8.0 or later on the computer you can also copy albums to the device: open an album and choose **Download to this device** in the menu at the top right.
- To go back to being the computer's remote, open **More → Music on this device** and tap **Back to the player on the computer**.
- Plug a MIAOW transport into the device with a USB-C cable and the device becomes the player: it plays the music stored on it through the transport. Unplug the transport and the device is the computer's remote again. For now this works with the R7.2 transport, with firmware 2.1.5 or later. To update the firmware, plug the transport into the computer and open the latest MIAOW player: the Windows version updates it by itself; on a Mac, open Settings → Device & updates and click “Update firmware” (up to version 1.8.5: the cartridge library section of Settings).

## Connect

1. On the computer, open MIAOW and click **Connect phone** (also in Settings → Phone remote). Follow the steps until it shows a QR code.
2. Connect the phone to the same Wi-Fi as the computer.
3. In the app, tap **Scan QR code**. You can also pick the player from the list, or type its address.
4. When the iPhone asks to find devices on your local network, tap **Allow**.

## If it doesn't connect

- **Local network access is off.** On the iPhone, go to Settings → Privacy & Security → Local Network and turn on MIAOW.
- **The firewall is blocking it.** On the computer, click **Fix connection** in Settings → Phone remote.
- **Hotel or airport Wi-Fi.** These networks often keep devices apart. Connect the computer to your phone's hotspot instead.

## Contact

[Open an issue](https://github.com/lixueling-bot/miaow-player/issues). Please include your iPhone model, the iOS version and the message shown in the app.

[Privacy policy](privacy.md)

---

# 使用帮助

iPhone 和 iPad 上的 MIAOW 有两种用法：给电脑上的 MIAOW 音乐播放器当遥控器，或者只用手机，放手机里的歌。

- **当遥控器**：电脑上要先装好播放器，Windows 和 Mac 都有：[在这里下载](https://github.com/lixueling-bot/miaow-player/releases)。怎么连见下面的“连接”。
- **只用手机听**：不需要电脑，见下面的“只用手机听”。

**只想先看看？** 点第一个页面最底下的小字“演示”（旧版本是“先看看演示”）。演示用的是编好的曲库，不会出声。

## 只用手机听

1. 在第一个页面上点“手机里的歌”。已经连上电脑的话，这一页在“更多”里。
2. 点“添加文件夹…”，选一个放着音乐的文件夹，手机上的、iCloud 云盘里的都可以。里面每个有歌的目录算一张专辑。MIAOW 只读这个文件夹，不拷贝，也不删里面的东西。
3. 点开文件夹，点一张专辑，再点“播放”。声音从扬声器、耳机或蓝牙出来，锁屏也接着放。

另外：

- 能读 FLAC、ALAC、WAV、AIFF、MP3、AAC、APE、WavPack、TTA 和 DSD。整张专辑存成一个文件、带 CUE 的，会分成一首一首。
- 还在 iCloud 上没下载的歌，放到的时候才下载。打算锁屏听的话，先在“文件”App 里把歌下载到手机上：锁着屏的时候，还在云上的歌可能接不上。
- 连着 Wi-Fi 时，缺封面或缺作曲、指挥、出版社的专辑会到 MIAOW 识别去补，发过去的是专辑名、艺人和每首歌的长度，没有账号，也没有设备编号。不想要可以在同一页关掉“自动找封面和资料”。
- 电脑上的 MIAOW 播放器是 1.8.0 或更新的版本时，还可以把电脑里的专辑拷到手机：点开专辑，在右上角的菜单里点“下载到手机”。
- 想回去当电脑的遥控器：更多 → 手机里的歌，点“回到电脑上的播放器”。
- 用 USB-C 线把 MIAOW 转盘接到手机上，手机就是播放机，从转盘放手机里的歌；拔下来，又回去当电脑的遥控器。现在能这样接的是 R7.2 转盘，固件要 2.1.5 或更新。更新固件：把转盘接到电脑上，打开最新版的 MIAOW 播放器，Windows 版会自动更新，Mac 版到 设置 → 设备与更新 里点“更新固件”（1.8.5 和更早的版本叫 设置 → 卡带库 → 刷入固件）。

## 连接

1. 电脑上打开 MIAOW，点“连接手机”（设置 → 手机遥控 里也有），照提示做，直到出现二维码。
2. 手机和电脑连同一个 Wi-Fi。
3. 在 App 里点“扫码连接”。也可以从找到的播放器里选，或者手填地址。
4. iPhone 问要不要查找本地网络上的设备时，点“允许”。

## 连不上时

- **没给本地网络权限**：iPhone 的 设置 → 隐私与安全性 → 本地网络，打开 MIAOW。
- **被防火墙挡住**：电脑上 设置 → 手机遥控，点“修复连接”。
- **酒店、机场的 Wi-Fi**：这类网络常把设备互相隔开，可以让电脑连手机的热点。

## 联系

[在这里提问题](https://github.com/lixueling-bot/miaow-player/issues)，请写上 iPhone 型号、iOS 版本和 App 里显示的提示。

[隐私政策](privacy.md)
