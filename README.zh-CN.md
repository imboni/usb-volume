<p align="center"><img src="docs/assets/app-icon.png" width="88" alt="Volo"></p>

<h1 align="center">Volo</h1>

<p align="center">在 Mac 菜单栏切换耳机、调节麦克风、分别控制各个应用的音量。</p>

<p align="center">
  <a href="https://github.com/imboni/usb-volume/releases/download/v0.5.0/Volo-0.5.0-arm64.zip">下载 Mac 版 Volo 0.5.0</a> ·
  <a href="https://imboni.github.io/usb-volume/?lang=zh-Hans">官网</a> ·
  <a href="README.md">English</a> ·
  <a href="https://github.com/imboni/usb-volume/issues">反馈问题</a>
</p>

通话时，把音乐调小，保留会议软件的音量。戴上耳机后，也可以继续用 Mac 的内置麦克风。Volo 会跟随系统默认输出，记住各应用的音量。配合 Chrome / Edge 扩展，还能分别调节同一浏览器里的多个网页。

<p align="center">
  <img src="docs/assets/mixer-light-zh.png" width="350" alt="Volo 菜单栏面板浅色外观">
  &nbsp;&nbsp;
  <img src="docs/assets/mixer-dark-zh.png" width="350" alt="Volo 菜单栏面板深色外观">
</p>
<p align="center"><sub>macOS 浅色和深色模式实拍，壁纸与音源为演示用。</sub></p>

## 安装 Volo

**Apple Silicon · macOS 14.2 或更高版本** &nbsp; [Mac 应用](https://github.com/imboni/usb-volume/releases/download/v0.5.0/Volo-0.5.0-arm64.zip) · [Chrome / Edge 扩展](https://github.com/imboni/usb-volume/releases/download/v0.5.0/Volo-BrowserExtension-0.5.0.zip) · [SHA-256 校验文件](https://github.com/imboni/usb-volume/releases/download/v0.5.0/SHA256SUMS.txt) · [更新说明](https://github.com/imboni/usb-volume/releases/tag/v0.5.0)

1. 下载 Mac 应用。若已安装 Volo 或 USB Volume，请先暂停播放并退出旧版。
2. 解压后将 `Volo.app` 拖到“应用程序”，选择替换。若从 USB Volume 升级，请将旧的 `USB 音量.app` 移入废纸篓。Volo 沿用原来的应用标识与偏好设置键。
3. 打开 Volo，点击菜单栏的声波图标，从较低音量开始调节。升级后 macOS 可能要求重新授权。

应用采用本机临时签名，未经 Apple 公证。若 macOS 阻止首次打开，请先校验下载文件。仅在确认来源可信后，前往“系统设置 → 隐私与安全性”选择“仍要打开”。

<details>
<summary>校验下载文件</summary>

解压前运行以下命令，将输出的前 64 个字符与 [SHA256SUMS.txt](https://github.com/imboni/usb-volume/releases/download/v0.5.0/SHA256SUMS.txt) 中同名文件的校验值对比。若不一致，请丢弃压缩包。校验浏览器扩展时，将文件名换成 `Volo-BrowserExtension-0.5.0.zip`。

```sh
cd ~/Downloads
shasum -a 256 Volo-0.5.0-arm64.zip
```

</details>

<details>
<summary>从源码构建</summary>

若尚未安装 Apple 命令行工具，请先运行 `xcode-select --install`。执行以下命令后，将 `build/Volo.app` 移到“应用程序”。

```sh
git clone https://github.com/imboni/usb-volume.git
cd usb-volume
bash build.sh
```

</details>

## 日常使用

| 想做什么 | 如何操作 |
| --- | --- |
| 切换扬声器或耳机 | 在顶部选择“输出”，点击设备名切换。主滑块调节总音量，扬声器按钮控制静音。 |
| 调节麦克风 | 选择“输入”，切换 Mac 的默认输入设备。输入增益和硬件静音能否调节，分别取决于设备开放的控制项。 |
| 调小一个应用 | 让应用在当前输出设备播放声音，再拖动对应滑块或点击扬声器按钮。拖动滑块会取消该应用的静音。 |
| 浏览应用列表 | 滚动列表查看其他应用。按住 **Option** 在应用滑块上滚动，才会调节音量。 |
| 恢复应用音量 | 点击恢复按钮，当前混音方案中的应用恢复到 100% 并取消静音，总音量保持不变。 |
| 打开更多设置 | 右上角可分别打开 macOS 声音设置和 Volo 偏好设置。右键点击菜单栏图标可以暂停或恢复控制。 |

应用音量在总音量基础上生效，**100% 表示不额外降低音量**。新进程可能先按总音量播放，等 Volo 识别后再恢复应用设置。能识别归属的浏览器辅助进程会合并到对应应用。

原生面板宽 300 点，macOS 26 及以上使用液态玻璃，较早版本使用磨砂背景。面板支持浅色和深色外观、键盘导航、“减少动态效果”和 14 种语言，包含阿拉伯语从右向左布局。

### 音量提示音

用 Volo 调完总音量或单个应用的音量后，会听到一声短提示。总输出或正在调节的应用处于静音、音量为零时，提示音不会响。可在“Volo 设置 → 调节时播放提示音”中关闭。

### 登录时自动启动

将 Volo 安装到“应用程序”后，可按需开启“Volo 设置 → 登录时自动启动”。若 macOS 要求批准，请点击“系统设置…”检查登录项。等待批准期间，仍可手动打开 Volo。

若升级后无法启用，请到“系统设置 → 通用 → 登录项”检查。若有条目指向旧版，只移除该条目。需要自动启动且新版尚未列出时，点击“+”添加“应用程序”中的 `Volo.app`。请保留当前版本的登录项和已有授权。若系统要求重新授权，请自行确认。

### 不同设备能调什么

| 设备能力 | 输出控制 |
| --- | --- |
| 只有双声道输出，系统音量和静音均可调 | 直接控制系统音量，也可分别调节应用。常见设备包括内置扬声器、有线耳机、AirPods 和兼容的 USB DAC。 |
| 只有双声道输出，系统音量或静音不可调 | 选中设备后启用软件音量控制和应用混音。部分固定音量的 USB 音箱、HDMI 或 DisplayPort 显示器适用。macOS 自带的滑块可能仍然不可用。 |
| 单声道、多声道、同一设备同时提供输入与输出、AirPlay，或采样率超出 8–192 kHz | 若系统音量和静音均可调，提供总音量与静音。耳机退出通话模式、恢复为只有双声道输出的设备后，可继续调节应用音量。 |

实际支持范围按 Core Audio 报告的控制项和通道配置判断。虚拟及聚合输出设备不在支持范围内。内置扬声器、蓝牙设备和使用软件音量的输出分别保存一套应用设置。新支持的有线耳机和其他原生可调外设按设备保存。

固定音量的 USB 音箱可在偏好设置中开启自动检测。错过连接提示时，点击音箱旁的“启用”，或从输出列表中选择设备。

### 键盘音量键

原生可调设备的音量键由 macOS 处理。使用软件音量时，请将设备设为 Mac 当前输出，再打开 **Volo 偏好设置 → 键盘音量键 → 授权…**。按住 **Shift + Option** 可微调。使用面板滑块无需键盘授权。

若按键没有反应，请先确认当前输出设备。键盘顶排默认发送功能键时，可配合 **Fn** 使用。若更新后失效，请到“系统设置 → 隐私与安全性 → 辅助功能”检查 `/Applications/Volo.app` 的权限。若只有旧版获授权，请移除旧条目并重新添加 Volo。

### 分别调节网页音量

<p align="center"><img src="docs/assets/browser-light-zh.png" width="320" alt="浏览器扩展中三个演示标签页的独立滑块"></p>

1. [下载扩展](https://github.com/imboni/usb-volume/releases/download/v0.5.0/Volo-BrowserExtension-0.5.0.zip)并解压，或点击 Volo 面板中的地球图标打开内置扩展文件夹。将整个 **BrowserExtension** 文件夹复制到固定位置。
2. 在 **Chrome / Edge 116+** 打开 `chrome://extensions` 或 `edge://extensions`。启用“开发者模式”，选择“加载已解压的扩展程序”，选中该文件夹。
3. 打开普通网页，点击扩展图标，为当前标签页启用控制。其他网页需分别启用。

网页滑块位于扩展弹窗中。网页音量、浏览器应用音量和总音量叠加生效。重启浏览器后需要重新启用。Safari、浏览器内部页面和部分受保护媒体不支持逐页调节。详见[扩展说明](BrowserExtension/README.md)。

## 音频与隐私

- Volo 通过设备属性调节输入增益和硬件静音，**不采集麦克风音频**。会议软件可能有单独的麦克风选择和静音开关。
- 调节原生总音量无需读取播放音频。使用软件音量、调节或恢复应用混音时，需要允许系统音频录制。扩展只捕获手动启用的标签页。音频在本机内存中处理，不保存、不上传。Volo 无账号、无遥测。
- **暂停控制或退出前，请先暂停播放。** 移除音量衰减后，声音可能变大。建立应用音频通道时，播放可能短暂停顿。其他音频处理软件也可能引起冲突。已静音应用的独立通道异常时，Volo 会尝试静音总输出并提示错误。请处理问题后再取消静音。应用静音不能保证隐私隔离。

## 诊断与开发

以下只读命令可列出输出设备、输入设备，并查看运行中的应用状态。

```sh
/Applications/Volo.app/Contents/MacOS/Volo --list-devices
/Applications/Volo.app/Contents/MacOS/Volo --list-inputs
/Applications/Volo.app/Contents/MacOS/Volo --status
```

使用软件音量时，可在按音量减键前后对比 `--status`。若 `mediaKeys.recognizedMediaEvents` 增加，表示收到了音量键。若 `ui.mediaKeyActionCount` 增加，表示已执行操作。

Volo 使用 Objective-C、AppKit、Core Audio 与 C，无第三方运行依赖。

```sh
bash test.sh
bash test-ui.sh --all-locales
node --test BrowserExtension/tests/*.test.js
python3 Tests/ReleaseResources.py --app build/Volo.app
bash package-release.sh
```

原生界面测试使用模拟音源，需登录 macOS 图形会话。浏览器测试、硬件验收、翻译和发布流程见[贡献指南](CONTRIBUTING.md)。[反馈问题](https://github.com/imboni/usb-volume/issues)时请附 macOS 版本、设备型号和复现步骤。分享诊断信息前请先删除个人数据。

[MIT 开源协议](LICENSE) · Copyright © 2026 Boni。
