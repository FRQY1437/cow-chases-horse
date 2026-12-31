# 奶牛追马 · Cow Chases Horse

Alpha v0.2.0。一款 Godot 横版跑酷游戏。操控马跳跃或下蹲，躲避仙人掌和飞牛，别被身后的奶牛追上。游戏支持键盘、手柄、六种界面语言，以及颜色预设和声音提示等无障碍选项。

## 下载试玩

在 [GitHub Releases](https://github.com/FRQY1437/cow-chases-horse/releases) 下载 Windows 64 位 ZIP，解压整个压缩包后运行 `cow-chases-horse.exe`。可执行文件和同目录的手柄扩展、语音脚本需要一起保留。

## 运行源码

1. 准备 Godot 4.7，工程原用 4.7.2。
2. 在 Godot 项目管理器中导入 `godot/project.godot`，等待资源导入后按 **F5** 启动游戏。
3. 空格、W 或 ↑ 跳跃，S 或 ↓ 下蹲，P 暂停，R 重开。

公开版附有原生提示音和风声。背景音乐、几种旧音效和预录语音是可选素材，首次公开提交未包含它们。报读可使用系统语音。持有相应素材的用户可在 `godot/assets/audio/` 中放入 `music_normal.wav`、`music_nomi.wav`、`hit.ogg`、`score.ogg` 和 `button.ogg`，再由 Godot 导入。

## 开发与导出

- 游戏逻辑在 [`godot/scripts/`](godot/scripts/)，测试场景在 [`godot/tests/`](godot/tests/)。
- 安装匹配版本的导出模板后，可从 Godot 编辑器使用项目内的 **Windows Desktop** 预设导出。
- 仓库保留了项目的打包脚本与空间维护脚本。原有完整发包验证依赖本地引擎、背景音乐及预录语音，公开版应优先使用编辑器导出。
- Windows 原生手柄扩展可用 `python godot/native/build_bridge.py --zig <zig.exe 的路径>` 重新构建。

## 许可证与素材

本项目自有源码、文档及随仓库分发的自制素材采用 [MIT 许可证](LICENSE)。

- 部分仙人掌和云的图像来自 [Kenney 的 Background Elements Remastered](https://kenney.nl/assets/background-elements-redux)，按 [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) 使用。
- Noto Sans CJK SC 按随附的 [SIL Open Font License 1.1](godot/assets/fonts/OFL.txt) 分发。
- Godot 的 GDExtension 接口头文件保留了[原版权和许可声明](godot/native/gdextension_interface.h)。
