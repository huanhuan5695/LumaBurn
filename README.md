# 💿 LumaBurn

**有些歌单，值得拥有实体。**<br>
*Some playlists deserve a physical form.*

LumaBurn 2.0 是 macOS 上的光盘制作工具。用音乐 CD 工作区制作车载歌单、预览分盘和打印封套，也可制作 MP3、文件备份和 DVD-Video 光盘，导出或写入 ISO 镜像。

**[2.0 使用指南和实机验证范围](docs/V2.md)** · [音乐 CD 手册](docs/USER_GUIDE.md) · [旧版 v0.7.1 下载](https://github.com/huanhuan5695/LumaBurn/releases/tag/v0.7.1)

![LumaBurn 2.0 工作台](docs/images/workbench-v2.png)

## 2.0 试用构建

支持 macOS 14 及以上，本地包适配 Apple 芯片，采用临时签名，未经 Apple 公证。当前测试覆盖离线流程，未完成实体写盘、封盘、验盘、抓轨和擦除验证。数据盘支持 CD、DVD 和 BD，实际能力取决于设备、介质和系统报告。请在写入前备份。

- **工作台** 提供中、英、日主界面和制作向导，部分诊断保留中文。无光驱时可准备镜像，预览容量并导出 ISO。
- **音频** 支持智能分盘、波形定位、淡入淡出、长静音检查和封套 PDF。
- **工具** 可将系统挂载的音频轨提取为 WAV，按文件复制数据盘，或在二次确认后擦除支持的可重写盘。
- **外部程序** 转码 MP3 需 FFmpeg，DVD-Video 另需 dvdauthor 和 mkisofs。安装包不包含这些第三方工具。详见[使用指南](docs/V2.md)。

## 音乐 CD 工作区

![音乐 CD 界面](docs/images/audio-v2.png)

| 项目 | 要求 |
| --- | --- |
| 系统 | 下载包适用于 Apple 芯片（arm64）和 macOS 14 或更高版本 |
| 先试用 | 无需连接光驱。内置四首原创示例曲，可模拟刻录 |
| 真实写入 | 支持 CD-R 和 CD-SAO 整区写入的刻录机、一张空白 CD-R |
| 音源 | 本地 WAV、FLAC、MP3、AAC、ALAC、AIFF 等，需能由 macOS 解码 |
| 输出 | 标准音乐 CD（CD-DA），44.1 kHz、16 bit、双声道线性 PCM |

### 没有光驱也能试

1. 解压 ZIP，把 `LumaBurn.app` 拖到「应用程序」并打开。选择左侧「音乐 CD」，保持右侧「刻录机」为「模拟刻录」。
2. 点「载入示例歌单」，试听第一首，再点曲目右侧的波形按钮，听它和下一首的衔接。
3. 把「曲间停顿」从 2 秒改为 0 秒。右侧总时长会从 **01:42** 变为 **01:36**。
4. 点「模拟刻录」→「开始模拟」。完成后点「查看记录」，可导出报告或恢复歌单。模拟不会写盘。

### 刻第一张音乐 CD

1. 添加歌曲，确认曲序、响度和剩余时长。建议先用几首熟悉的歌曲试刻。
2. 插入空白 CD-R。如果 macOS 询问如何处理空白 CD，点 **「忽略」**，然后在 LumaBurn 中选择实际刻录机。
3. 保持自动写速，点「检查并刻录」→「测试光驱（不写盘）」。测试会短暂独占并释放光驱。
4. 测试通过后重新体检，选择刻后验证方式。想核对全部音频，请选「完整回读」。默认仅检查曲目表。
5. **只有点击「确认写入 CD-R」才会开始实际写入。** 刻录期间保持供电，勿合盖、拔线或弹盘。写完自动封盘，不能追加。

## 能做什么

- **按音乐 CD 的时长排歌。** 显示歌曲净时长、原文件合计、音频占用和实际盘片容量。安全线可以调整，超过实际容量会阻止写入。
- **试听最终音轨。** 导入时自动转换，试听、WAV 导出和刻录使用同一份处理结果。支持原音、车载均衡与整张专辑三种响度模式。
- **编辑专辑。** 设置逐曲停顿、歌名、歌手和可选的 CD-Text。支持英文 ASCII 和日文 Shift JIS，显示效果取决于播放器。
- **刻完再验。** 可核对曲目表、每轨抽样或完整回读。保留任务历史，重新插盘后也可以只读验盘。

音乐 CD 模式只写入空白 CD-R。需要其他格式时请返回「工作台」。请只处理有权复制的内容。

![波形编辑器](docs/images/wave-v2.png)

![专辑封套预览](docs/images/cover-v2.png)

## 使用手册

[安装与校验](docs/USER_GUIDE.md#install) · [导入与试听](docs/USER_GUIDE.md#playlist) · [音质和 WAV 导出](docs/USER_GUIDE.md#audio) · [响度和专辑](docs/USER_GUIDE.md#levels) · [容量与写速](docs/USER_GUIDE.md#capacity) · [光驱测试与刻录](docs/USER_GUIDE.md#burn) · [读懂验盘报告](docs/USER_GUIDE.md#verify) · [草稿和历史](docs/USER_GUIDE.md#history) · [常见问题](docs/USER_GUIDE.md#troubleshooting)

## 从源码构建

在 Mac 上安装带有 macOS SDK 的 Xcode 或 Command Line Tools。建议使用 Swift 6 工具链，测试使用 Swift Testing。项目没有第三方 Swift 包依赖。在 2.0 源码根目录运行下列命令。

```sh
./scripts/test.sh
./scripts/build.sh
open dist/LumaBurn.app
```

运行 `./scripts/package.sh` 可打包 DMG、ZIP 和 SHA256SUMS.txt。默认本地签名。可选设置环境变量 `LUMABURN_SIGN_IDENTITY` 使用自己的 Developer ID Application 证书，公证需要另行办理。

测试无需光盘。构建脚本生成应用图标和示例音乐，打包后在本机签名并验证。直接使用 SwiftPM 编译可执行文件不会生成完整的应用资源。

| 路径 | 内容 |
| --- | --- |
| [Sources/LumaBurn](Sources/LumaBurn) | SwiftUI 界面、音频转换、盘片检查、刻录与验盘 |
| [Sources/CDSupport](Sources/CDSupport) | 音频分析和 CD-DA 只读接口 |
| [Tests/LumaBurnTests](Tests/LumaBurnTests) | 离线功能测试及异常场景 |
| [设计与路线图](docs/recorder-design.md) | 设计背景与后续计划，已交付功能以本页和手册为准 |

## 反馈与许可

遇到问题请[提交 Issue](https://github.com/huanhuan5695/LumaBurn/issues)。请附上应用版本、macOS 版本、光驱型号、介质、写速和出错步骤。分享报告前请隐去私人曲名和本地路径，不需要上传音乐原文件。

[MIT License](LICENSE) · *Old-school soul. Modern code.*
