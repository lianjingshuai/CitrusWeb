# Citrus Web

Citrus Web 是一款面向 macOS 的轻量桌面 WebView 浏览器：多标签、收藏夹、地址栏搜索、窗口透明度、窗口置顶、鼠标穿透、托盘菜单，以及 `Command + L` 一键临时隐藏窗口内容。

> 平台说明：当前核心窗口行为与全局快捷键依赖 macOS AppKit / Swift 代码，发布目标为 macOS（需要 macOS + Xcode 构建）。Flutter 模板自带的 Android / iOS / Linux / Windows / Web 目录保留在仓库中，但 Windows / Linux 缺少 `webview_flutter` 实现，不能直接作为桌面浏览器使用。

## 功能特性

- **多标签浏览**：新建、切换、关闭标签页，自动保存标签 URL 与当前标签，重启后恢复。
- **地址栏与搜索**：输入网址直接访问；输入关键词默认使用 Google 搜索；`baidu.com` 的 HTTP 链接自动升级为 HTTPS。
- **收藏夹**：收藏 / 取消收藏当前页面，点击收藏夹快速打开或删除。
- **窗口设置**：
  - 窗口置顶：始终显示在其他窗口上方；
  - 鼠标穿透：点击穿透到下方窗口；
  - 窗口透明度：滑块或输入 0–100%，可保存上次透明度。
- **托盘菜单**：鼠标穿透、窗口置顶、透明度快捷档位（1% / 5% / 10% / 15% / 100%）、显示窗口、退出。
- **Command + L 临时隐身**：临时把窗口透明度切到 0，再按一次恢复；需要授予「辅助功能」权限，用于监听全局快捷键。
- **会话与窗口记忆**：使用 `shared_preferences` 保存标签、当前标签、收藏夹、窗口位置/大小（最小 320×240）与窗口设置。
- **桌面级 WebView**：使用 `webview_flutter` 与桌面 Safari User-Agent，适合固定使用网页版工具、后台面板或阅读页面。

## 截图 / 图标

应用图标位于 [`assets/icon.png`](assets/icon.png)，macOS 图标集位于 `macos/Runner/Assets.xcassets/AppIcon.appiconset/`。

## 下载

安装包通过 Releases 发布（macOS）：

- GitHub Releases：<https://github.com/lianjingshuai/CitrusWeb/releases/latest>
- Gitee 发行版：<https://gitee.com/lianjingshuai/CitrusWeb/releases/latest>

> 如果暂时没有可用安装包，请按下方「构建」步骤在 macOS 上自行构建。

## 构建（macOS）

环境要求：

- macOS + Xcode（含命令行工具）
- Flutter 3.24.x / Dart 3.5.x（当前 `pubspec.yaml` 指定 `sdk: "3.5.1"`、`flutter: "3.24.1"`）
- CocoaPods

```bash
flutter pub get
flutter build macos --release
# 产物：build/macos/Build/Products/Release/CitrusWeb.app
```

打包为 zip 或 dmg：

```bash
cd build/macos/Build/Products/Release
ditto -c -k --sequesterRsrc --keepParent CitrusWeb.app Citrus-Web-1.0.0-macos.zip
hdiutil create -volname "Citrus Web" -srcfolder CitrusWeb.app -ov -format UDZO Citrus-Web-1.0.0-macos.dmg
```

### 关于 Windows

在 Windows 上可以阅读、修改 Dart 代码，也可以运行 `flutter analyze` 做静态检查；但**不能构建 macOS 的 `.app` / `.dmg`**：macOS 构建依赖 Xcode、CocoaPods、Swift/AppKit（`macos/Runner/MainFlutterWindow.swift` 中的窗口圆角、`NSEvent` 全局快捷键与辅助功能权限代码）。需要在 macOS 本机或 GitHub Actions 的 macOS runner 上构建。

### 首次打开

当前 Release 为未签名构建。首次打开若提示「无法验证开发者」，请在「系统设置 → 隐私与安全性」中点击「仍要打开」，或右键应用选择「打开」。使用 `Command + L` 临时隐藏功能前，请在「系统设置 → 隐私与安全性 → 辅助功能」中允许 Citrus Web。

## 项目结构

```
lib/main.dart                         Flutter UI 与浏览器逻辑（标签/收藏/透明度/置顶/鼠标穿透/托盘）
macos/Runner/MainFlutterWindow.swift  macOS 窗口圆角、透明背景与 Command+L 全局/本地快捷键
assets/icon.png                       应用图标
.github/workflows/build-macos.yml     macOS 自动构建与 Release 发布
```

## 已知限制

- 未签名 / 未公证，首次打开需手动放行；正式分发可自行配置 Apple Developer 签名与公证。
- 全局 `Command + L` 仅在已授予辅助功能权限时生效；未授权时仅前台按键监听可用。
- 窗口隐藏（透明度 0%）期间窗口仍存在于屏幕/程序坞，可通过托盘菜单恢复。
- 仅针对 macOS 发布；其他平台未做适配与测试。

## License

[MIT](LICENSE)
