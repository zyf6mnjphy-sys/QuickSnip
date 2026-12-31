# QuickSnip

**Windows 10/11 x64** · [下载 Windows 版](https://github.com/zyf6mnjphy-sys/QuickSnip/releases?q=windows-) · [构建记录](https://github.com/zyf6mnjphy-sys/QuickSnip/actions/workflows/windows-release.yml)

解压 QuickSnip-windows-x64.zip 后双击 Install.cmd，安装到当前用户。需要 .NET Framework 4.8。主窗口或托盘面板按 Ctrl+Shift+U 手动检查更新。运行中每日匿名检查，确认后核对 GitHub 资产大小与 SHA-256，退出、安装并重启。请先保存工作并等待任务结束。安装包未做 Authenticode 签名。

**QuickSnip · macOS**　[下载 Apple Silicon 版](https://github.com/zyf6mnjphy-sys/QuickSnip/releases/latest) · [检查更新与发布说明](MacUpdates.md) · [自动构建](https://github.com/zyf6mnjphy-sys/QuickSnip/actions/workflows/mac-release.yml)

## Windows 版

支持 Windows 10 / 11 x64 和 .NET Framework 4.8。用 PowerShell 在仓库根目录执行以下命令。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\windows\build.ps1 -Test
powershell -NoProfile -ExecutionPolicy Bypass -File .\windows\install.ps1
```

悬停剪刀图标可查看当前可用快捷键和贴图数量。左键或右键单击打开快捷面板，直接截图、贴图、关闭所有贴图、切换放大镜和管理开机自启。按 Esc 或点外部收起。合并图标时点击 ToolHub 中的 QuickSnip 名称打开面板，右侧箭头或开始菜单进入设置。无参数或 `--panel` 打开面板，`--show` 打开设置。卸载请使用「设置 → 应用」，个人设置保留在 `%LOCALAPPDATA%\QuickSnip`。

- 按 F1 框选区域，或按 Ctrl+A 选择整个桌面。未框选时按 C 复制像素色值。拖动边角调整选区，方向键微调，Shift 配合方向键移动 10 像素。
- 支持矩形、椭圆、箭头、画笔、马赛克和文字，彩色圆点用于更改颜色。Ctrl+Z 撤销，Ctrl+S 保存 PNG，Enter、Ctrl+C 或选区工具双击复制，Esc 或右键取消。
- 按 Ctrl+T / F3 贴出选区。在截图外按 F3 可贴出剪贴板图片。贴图可拖动、滚轮缩放、右键调透明度或复制原图，双击 / Esc 关闭。
- 深色设置窗口可以直接开始截图、贴图、切换放大镜和登录自启。更改截图保存位置后，保存对话框默认从该文件夹打开，仍可另选文件名和位置。
- 点击快捷键框即可录入新组合，可以单独恢复 F1 或 F3，也可一键重置两组快捷键。新组合注册失败时保留原键。启动时如果快捷键被占用，会为截图和贴图分别尝试 Ctrl+Alt+F1 和 Ctrl+Alt+F3，再尝试 Ctrl+Shift+F1 和 Ctrl+Shift+F3。面板和 ToolHub 显示当前实际按键，设置保留原选择。每 5 秒自动尝试恢复，也可以在面板点“立即重试”。所有组合都不可用时，仍能点击面板或通过 `--capture`、`--pin` 操作。

Windows 版用 GDI 按物理像素抓取虚拟桌面，受保护内容可能显示黑屏。自测用模拟冲突、热键消息和合成位图验证按键恢复、选区、渲染、取色、裁剪、贴图、工具栏和撤销，不截取桌面、不改剪贴板、不注册快捷键。

## macOS 版

一款轻量的 macOS 原生快速截图与贴图小软件（参考 Snipaste 交互体验），使用 Swift + AppKit + ScreenCaptureKit 构建。

## 主要功能

- **自定义全局快捷键**（默认 `F1` 快速截图，`F3` 剪贴板贴图），支持在设置界面点击直接录制新快捷键。
- **极速复制截图**：框选后按 `Ctrl+C`、`⌘C`、`Enter` 或双击选区，即可将高清截图复制到剪贴板。
- **Snipaste 风格交互**：
  - 实时像素放大镜 + 坐标显示 + 取色器（未框选时按 `C` 直接复制光标处 HEX 色值）
  - 自由拖拽选区、8 方向缩放手柄、方向键微调（1px / Shift+方向键 10px）
  - 浮动工具栏：矩形、椭圆、箭头、画笔、马赛克、文字标注、撤销、贴图、保存、取消、复制
  - **屏幕贴图（Pin）**：按 `Ctrl+T` / `⌘T` / `F3` 将截图置顶贴在屏幕上，支持滚轮缩放、拖拽移动、右键调透明度、双击或 `Esc` 关闭
- **开机自启开关**：支持在菜单栏或设置窗口一键开启/关闭开机自动启动。
- **原生轻量**：常驻顶部菜单栏（剪刀图标），不占用 Dock，支持 Retina 2x 原图输出与多显示器。

## 构建并同步到「应用程序」

```bash
./build.sh
```

脚本会自动编译、签名并将 `QuickSnip.app` 同步安装到 `/Applications/QuickSnip.app` 并启动运行。

> 若 Mac 键盘的 `F1` 默认用于调节亮度，可以按 `Fn + F1`，或在系统设置中开启标准功能键，也可以在 QuickSnip 设置界面自定义为 `⌥A`、`⌃⇧1` 等任意组合键。

建议通过环境变量 `MAC_TOOLS_SIGN_IDENTITY` 或 ToolHub 偏好项 `SigningIdentitySHA1` 指定签名证书的完整 40 位 SHA-1 指纹。未指定时沿用已安装版本的 Apple 证书，首次安装则要求唯一可用的 Apple 签名身份。签名失败会保留已安装版本。

## 屏幕录制权限

QuickSnip 启动和后台刷新时只检查权限。首次截图时，ScreenCaptureKit 会尝试读取可共享内容，由 macOS 决定是否显示授权提示。也可以在菜单栏、ToolHub 或 QuickSnip 设置中点击「申请授权」。如果没有弹窗，稍后可点「重新申请」，无需先退出应用。

若拒绝过授权或系统没有弹窗，点击「打开系统设置」，在「隐私与安全性」的屏幕录制设置中允许 QuickSnip。未授权时，访达会同时选中当前的 QuickSnip.app。若权限列表里没有它，点击「＋」，将选中的应用拖入文件选择框。授权后可直接再试截图。若 macOS 提示退出并重新打开应用，请按提示操作。

`/Applications/QuickSnip.app/Contents/MacOS/QuickSnip --permission-status` 仅检查屏幕录制权限并输出 `granted` 或 `missing`，不会打开界面、截屏或申请权限。

## 验证权限流程

以下测试使用模拟的授权状态和截图错误，不会请求权限或读取屏幕。

```bash
mkdir -p .build
swiftc -swift-version 5 -parse-as-library Sources/ScreenCaptureService.swift Tests/ScreenCaptureServiceTests.swift -o .build/ScreenCaptureServiceTests
.build/ScreenCaptureServiceTests
```
