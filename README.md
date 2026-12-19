# 💿 LumaBurn

**有些歌单，值得拥有实体。**<br>
*Some playlists deserve a physical form.*

LumaBurn 是一款为 macOS 设计的开源音乐 CD 刻录应用。把本地歌曲拖进歌单，排好曲序，听听两首歌之间的停顿，再把它们刻成一张可以按曲号播放的 CD，带到车里或放进家里的音响。

**[下载 v0.7.1 · Apple 芯片 Mac](https://github.com/huanhuan5695/LumaBurn/releases/download/v0.7.1/LumaBurn-0.7.1-macOS-arm64.zip)** · [发布说明和校验文件](https://github.com/huanhuan5695/LumaBurn/releases/tag/v0.7.1) · [中文使用手册](docs/USER_GUIDE.md) · [故障排查](docs/USER_GUIDE.md#troubleshooting)

![LumaBurn 主窗口，示例歌单中四首曲目的净时长为 1 分 36 秒，计入停顿后共 1 分 42 秒](docs/images/home.png)

## 开始使用

| 项目 | 要求 |
| --- | --- |
| 系统 | 下载包适用于 Apple 芯片（arm64）和 macOS 14 或更高版本 |
| 先试用 | 无需连接光驱。内置四首原创示例曲，可模拟刻录 |
| 真实写入 | 支持 CD-R 和 CD-SAO 整区写入的刻录机、一张空白 CD-R |
| 音源 | 本地 WAV、FLAC、MP3、AAC、ALAC、AIFF 等，需能由 macOS 解码 |
| 输出 | 标准音乐 CD（CD-DA），44.1 kHz、16 bit、双声道线性 PCM |

> **v0.7.1 是预发布版。** 下载包使用本地临时签名，未经 Apple 公证。请先阅读[安装与校验](docs/USER_GUIDE.md#install)。目前已通过自动化测试和 TEAC DW-224E-V 空白 CD-R 的不写盘检查。实际写入、封盘、物理回读与播放器兼容性仍需实盘验证。

### 没有光驱也能试

1. 解压 ZIP，把 `LumaBurn.app` 拖到「应用程序」并打开。保持右侧「刻录机」为「模拟刻录」。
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

当前版本只写入空白 CD-R。暂不支持 CD-RW 擦写、MP3 数据盘、DVD、蓝光或 ISO 镜像。请使用有权复制的音频。

## 使用手册

[安装与校验](docs/USER_GUIDE.md#install) · [导入与试听](docs/USER_GUIDE.md#playlist) · [音质和 WAV 导出](docs/USER_GUIDE.md#audio) · [响度和专辑](docs/USER_GUIDE.md#levels) · [容量与写速](docs/USER_GUIDE.md#capacity) · [光驱测试与刻录](docs/USER_GUIDE.md#burn) · [读懂验盘报告](docs/USER_GUIDE.md#verify) · [草稿和历史](docs/USER_GUIDE.md#history) · [常见问题](docs/USER_GUIDE.md#troubleshooting)

## 从源码构建

在 Mac 上安装带有 macOS SDK 的 Xcode 或 Command Line Tools。建议使用 Swift 6 工具链，测试使用 Swift Testing。项目没有第三方包依赖。

```sh
git clone https://github.com/huanhuan5695/LumaBurn.git
cd LumaBurn
git checkout v0.7.1
./scripts/test.sh
./scripts/build.sh
open dist/LumaBurn.app
```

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
