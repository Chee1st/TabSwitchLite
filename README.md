# TabSwitch Lite

<img src="docs/icon.svg" width="108" alt="TabSwitch Lite icon">

**换了 Mac，不必换掉肌肉记忆。**  
Switch to Mac. Keep your muscle memory.

熟悉的 Windows 快捷键，原生 macOS 体验。  
Windows-style shortcuts for macOS, without a virtual keyboard or a driver.

TabSwitch Lite 是一款轻量原生 macOS 菜单栏工具，由 Henry 与 Dot 共同完成。六项功能独立开关，保留原生应用切换界面，不需要后台服务、网络连接或管理员权限。

**Created by Henry × Dot**

Henry · 产品设计与实机验收  
Dot · 软件开发、界面设计与测试  
Muse · 开源发布

## 下载安装 / Download

[下载 TabSwitch Lite 0.4.1 DMG](https://github.com/Chee1st/TabSwitchLite/releases/download/v0.4.1/TabSwitchLite-0.4.1.dmg)，打开后将 `TabSwitchLite.app` 拖到「应用程序」。

公开版 DMG 为 ad-hoc 签名、未经 Apple 公证。首次启动如被 macOS 拦截，请到「系统设置 → 隐私与安全性」点「仍要打开」，然后授予辅助功能权限。也可以在 [Releases](https://github.com/Chee1st/TabSwitchLite/releases) 下载源码包自行构建。

## 0.4.1 更新 / Update

修复关闭当前应用最后一个窗口后，Alt+Tab 选回第一项却不重新打开窗口的问题。原有最小化窗口恢复、取消保护及其他快捷键保持不变。

Fix reopening the first app in the switcher when its last window has been closed.

## 功能 / Features

| 实体快捷键 | 功能 |
|---|---|
| Alt + Tab / Alt + Shift + Tab | 原生应用切换 |
| Ctrl + Tab / Ctrl + Shift + Tab | Chrome 标签页切换 |
| 随应用切换 | 窗口全部最小化时尝试恢复一个；无窗口时尝试重新打开 |
| Win + E | 在访达中打开主目录 |
| Win + D | 切换 macOS 显示桌面的状态 |
| Ctrl + X / Ctrl + V | 访达中剪切文件后粘贴移动，普通复制不变 |

菜单栏设置面板展示功能、总开关、辅助功能权限状态和键位检测。暂停或退出后不拦截按键；窗口恢复依赖应用切换。剪切待移动时菜单栏窗口图标中出现小剪刀，剪贴板变化或 Esc 会取消待移动状态。

## 键位前提 / Keyboard mapping

This release assumes a Windows-layout keyboard whose existing macOS modifier mapping is:

| 实体键 / Physical key | macOS 修饰键 / Logical modifier |
|---|---|
| Ctrl | Command (⌘) |
| Win | Option (⌥) |
| Alt | Control (⌃) |

应用不会自动修改系统键位。使用设置中的「检测键盘」可验证映射；如不一致，请在 macOS 系统设置 → 键盘 → 键盘快捷键 → 修饰键调整。浏览器标签切换仅支持 Google Chrome；访达菜单匹配目前仅支持简体中文与英文。界面为简体中文。媒体键、亮度键、Enter/F2、Alt+F4 不做重映射。

## 构建 / Build

要求 macOS 13 或以上及 Apple 命令行开发工具。当前实机测试来自一台 Apple Silicon Mac 和 Windows 布局键盘，其他系统版本、键盘及应用尚未全面验证。

```sh
./build.sh
open Build/TabSwitchLite.app
```

首次使用需要通过系统设置授予辅助功能权限；部分系统版本可能还需要输入监控或安全确认。若已有其他键盘映射软件，请先避免重叠规则。菜单栏可暂停、恢复、退出或打开登录项设置；登录启动由用户自主添加。

源码默认 ad-hoc 签名。升级后可能需要重新授权；如有自己的本地签名身份，可通过环境变量 `TABSWITCH_SIGN_IDENTITY` 显式指定。源码不含本机证书、私钥或签名配置，不将开发者本机自签名等同于 Apple Developer ID 签名和公证。公开构建为 ad-hoc 签名。

## 兼容与隐私 / Compatibility & privacy

仅监听实现快捷键所需的键盘事件，不记录键盘内容。对剪贴板只检查类型和变化计数，对窗口及访达使用辅助功能元数据，不读取文件内容、文件名、剪贴板文本或窗口标题。文件移动由访达原生菜单完成。无网络请求、遥测、内核驱动或虚拟键盘。

请先用临时文件验证剪切/移动行为。部分应用的无窗口重开或最小化恢复可能受到其自身行为与辅助功能支持限制。

## 测试 / Tests

```sh
Tests/run-gesture-audit.sh
Tests/run-shortcut-audit.sh
```

另有 `Tests/run-window-integration.sh` 使用隔离的空白窗口验证辅助功能恢复逻辑，需要本机辅助功能授权并观察桌面。不要用真实工作文件做首次测试。

## 许可证 / License

MIT · Copyright © 2026 Chee1st. Product design and implementation by Henry and Dot.
