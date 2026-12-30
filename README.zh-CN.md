<!--suppress HtmlDeprecatedAttribute -->
<p align="center">
  <img src="Docs/AppIcon.png" width="144" height="144" alt="CmdTab 应用图标">
</p>

<h1 align="center">CmdTab</h1>

<p align="center">
  CmdTab 在您用 ⌘Tab 切换应用时恢复最小化的窗口。如果仍没有可见窗口，它会通过 <code>open -a</code> 请求应用重新打开。它常驻菜单栏，支持 macOS 27.0 及以上版本，使用 Swift、AppKit 和 ApplicationServices 构建，没有第三方依赖。
</p>

<p align="center">
  <a href="https://github.com/gonejack/cmdtab/releases/latest"><img src="https://img.shields.io/github/v/release/gonejack/cmdtab?style=flat-square" alt="最新版本"></a>
  <img src="https://img.shields.io/badge/macOS-27.0%2B-black?style=flat-square&amp;logo=apple" alt="macOS 27.0 或更高版本">
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-blue?style=flat-square" alt="Apple Silicon (arm64)">
</p>

<p align="center">
  <a href="README.md">English</a> · <strong>简体中文</strong>
</p>

## 截图

<p align="center">
  <img src="Docs/settings-general.zh-CN.png" width="372" alt="通用设置，包含语言、登录时启动、菜单栏显示、状态、暂停和退出控制。">
  <img src="Docs/settings-switching.zh-CN.png" width="372" alt="窗口切换设置，包含窗口恢复、自动打开、跨屏移动、最小化和快捷键开关。">
</p>

## 功能

- 使用 **⌘Tab** 切换应用时恢复最小化的窗口
- 默认恢复全部最小化窗口；关闭该选项后，仅在没有可见窗口时恢复一个
- 应用仍无可见窗口时，通过 `open -a` 请求应用重新打开
- 可选在 **⌘Tab** 切换时，将其他屏幕上的窗口移到鼠标所在屏幕并居中
- 可选**本屏无窗口时切换到下一个应用**：关闭或最小化本屏最后一个窗口后，聚焦本屏仍有可见窗口的最近使用应用
- 可选**最小化上一个应用的窗口**：切换应用时最小化离开应用的窗口
- 使用 **⌘`** 显示当前应用的窗口列表；按住 Shift 反向切换，松开 ⌘ 确认，Esc 取消
- 使用 **⇧⌘M** 最小化当前应用的所有窗口
- 常驻菜单栏，不显示 Dock 图标；可从菜单暂停、继续或退出
- 可选登录时启动，以及是否在菜单栏显示图标
- 按 macOS 的语言偏好顺序显示，支持英文和简体中文，并以英文作为回退
- 使用 Swift、AppKit 和 ApplicationServices 构建，没有第三方依赖

## 下载和安装

1. 打开[最新版本](https://github.com/gonejack/cmdtab/releases/latest)。
2. 下载 Apple Silicon 版 `.zip` 文件。
3. 解压后，将 `CmdTab.app` 拖入**应用程序**文件夹。
4. 从“应用程序”打开 CmdTab。如果 macOS 显示安全警告，请参阅下一节。

## 如果 macOS 阻止打开应用

CmdTab 在本地签名，未经 Apple 公证。首次启动时，macOS 可能会提示无法验证开发者。

具体步骤因 macOS 版本而异。允许应用一次后，即可正常打开。

### 选项 1：使用终端（推荐）

如果你熟悉终端，这是清除警告最快的方法：

```sh
xattr -dr com.apple.quarantine /path/to/CmdTab.app
```

如果应用位于其他位置，请替换路径，然后正常打开应用。

### 选项 2：在系统设置中允许打开

1. 尝试在“应用程序”中打开 `CmdTab.app`，然后关闭警告。
2. 打开**系统设置 › 隐私与安全性**。
3. 向下滚动到**安全性**。
4. 在关于 CmdTab 的提示旁，点击**仍要打开**。系统可能会要求验证身份，确认要打开该应用。

### 选项 3：克隆源码并构建

如果已安装 Xcode 或 Command Line Tools，可以直接在终端中构建并启动 CmdTab：

```sh
git clone https://github.com/gonejack/cmdtab.git
cd cmdtab
./build.sh
open build/CmdTab.app
```

这会构建并打开 `build/CmdTab.app`。更多选项请参阅[构建与测试](#构建与测试)。

> 如果没有 `swiftc`，请先运行 `xcode-select --install` 安装命令行工具。

## 使用方法

1. 打开 `CmdTab.app`。CmdTab 没有 Dock 图标；点击菜单栏图标。如果隐藏了菜单栏图标，再次打开 CmdTab 即可返回设置。
2. 首次启动时，点**打开辅助功能…**，在**系统设置 › 隐私与安全性 › 辅助功能**中启用 CmdTab。macOS 27.3 及以上版本支持按应用授权。CmdTab 每 3 秒检查一次授权状态，并会自动重试。
3. 使用 **⌘Tab** 切换应用。目标应用前置后，CmdTab 会恢复其最小化窗口。
4. 通过菜单栏图标暂停、继续或退出，或选择**设置…**。
5. 按 **⌘W** 关闭设置窗口；CmdTab 会继续在后台运行。

### 无法添加或启用 CmdTab

更新或重新构建后，如果无法将 CmdTab 加入辅助功能列表，或启用后仍提示需要权限，请先退出 CmdTab，在**系统设置 › 隐私与安全性 › 辅助功能**中移除旧条目，再添加并启用新版应用。

如果问题仍然存在，请退出 CmdTab，在终端运行以下命令，仅重置 CmdTab 的辅助功能授权记录。

```sh
tccutil reset Accessibility local.cmdtab.CmdTab
```

重置后，重新打开新版 `CmdTab.app`，点击**打开辅助功能…**，在系统设置中重新授权。

### 窗口恢复

松开 ⌘ 后，CmdTab 会等待前台应用稳定，优先恢复或前置已有窗口。若仍无可见窗口，它会将正在运行的应用完整路径传给 `/usr/bin/open -a`。Finder、iTerm2、钉钉及其他应用使用同一逻辑。应用自行决定显示主窗口、新建窗口或忽略请求。同一进程两秒内最多收到一次打开请求。

### 快捷键

- **⌘Tab** 切换应用，默认恢复全部最小化窗口。关闭**恢复全部最小化窗口**后，仅在没有可见窗口时恢复一个窗口。关闭**无可见窗口时自动打开窗口**后，不再发送 `open -a` 请求。
- **本屏无窗口时从其他屏幕移入窗口**默认关闭。开启后，以首次按下 **⌘Tab** 时鼠标所在的屏幕为本屏。如果目标应用在本屏没有可见窗口，CmdTab 会将它最前面的可见窗口移到本屏并尽量居中。若已有窗口部分或全部位于本屏，就不会移动窗口。
  - 每次用 **⌘Tab** 切出应用时，CmdTab 会记住该应用各个可见窗口在各自屏幕上的大小。手动调整后，切走即可更新记录。取消切换或仅切入应用不会更新记录。
  - 窗口移回某块屏幕时，优先恢复它上次在这块屏幕上的大小，并限制在当前可用区域内。没有记录时，宽、高分别按两块屏幕的可用宽度和高度换算。同一应用的不同窗口各自记录。重启 CmdTab 后，仍打开的窗口可以继续使用这些记录。
- **⌘`** 显示当前应用的窗口列表。按住 Shift 反向切换，松开 ⌘ 确认，Esc 取消。关闭**显示当前应用的窗口列表**后，改用系统自带的窗口切换。
- **⇧⌘M** 最小化当前应用的所有窗口。
- **⌘W** 关闭 CmdTab 设置窗口，应用继续在后台运行。
- 开启**最小化上一个应用的窗口**后，切换应用时会最小化离开应用的窗口。开启**恢复全部最小化窗口**时会最小化全部可见窗口，否则仅最小化当前聚焦的窗口。
- **本屏无窗口时切换到下一个应用**默认关闭。开启后，最小化或用 ⌘W 关闭当前显示器上的最后一个窗口时，CmdTab 会直接激活本屏仍有可见窗口的最近使用应用。原应用若仍在运行，通常会排在系统 ⌘Tab 列表的第二位。若只关闭了一个标签页、本屏仍有该应用的窗口，或没有其他可选应用，焦点保持不变。

### 设置

点击菜单栏图标并选择**设置…**，或再次打开 CmdTab 显示设置窗口。**通用**管理语言、登录时启动、菜单栏图标和辅助功能权限；**窗口切换**管理窗口恢复、自动打开、跨屏移动、最小化和快捷键开关。

**语言**默认**跟随系统**。可在**设置 → 通用 → 语言**选择**跟随系统**、**简体中文**或**English**。切换立即生效，重启后保留选择。若系统首选语言列表中没有中文或英文，则使用英文。

**登录时启动**默认关闭。请先将应用移到“应用程序”文件夹并从那里打开，再启用该选项。

### 菜单栏

菜单栏图标显示 CmdTab 的当前状态，菜单中可切换窗口选项、暂停或继续、打开设置或退出。

- **正在运行**：显示重叠窗口图标，快捷键已生效。
- **已暂停**：显示暂停图标，快捷键暂停，直到选择**继续运行**。
- **需要辅助功能权限**：显示警告图标，CmdTab 无法读取或移动窗口，直到授予权限。
- **仅部分应用已授权**（macOS 27.3 及以上版本）：CmdTab 只能控制辅助功能设置中已允许的应用。
- **无法监听快捷键**：键盘事件监听不可用。

菜单还包括**恢复全部最小化窗口**和**无可见窗口时自动打开窗口**、**暂停**或**继续运行**、**设置…**（⌘,）、**关于 CmdTab** 以及**退出 CmdTab**（⌘Q）。

## 系统要求

- macOS 27.0 或更高版本
- Apple Silicon (arm64)
- Xcode 或带 macOS 27.3 或更新 SDK 的 Command Line Tools（仅在从源码构建时需要）

## 已知限制

- CmdTab 在本地签名，未经 Apple 公证，因此首次启动时可能会显示安全警告；请参阅上述步骤。
- 需要辅助功能权限才能识别快捷键并恢复或最小化窗口。部分应用可能不会向 CmdTab 暴露其窗口。
- 每个应用自行决定 `open -a` 是显示主窗口、新建窗口还是忽略请求。
- 登录时启动需要先将应用移到“应用程序”文件夹并从那里打开，然后才能启用该选项。

## 卸载

1. 退出 CmdTab。
2. 在**系统设置 › 隐私与安全性 › 辅助功能**中移除任何 CmdTab 条目。
3. 在**系统设置 › 通用 › 登录项与扩展**（旧版 macOS 为“登录项”）中移除任何 CmdTab 条目。
4. 从“应用程序”文件夹中删除 `CmdTab.app`。
5. 可选：删除保存的偏好设置（macOS 不会自动清理）：

```sh
defaults delete local.cmdtab.CmdTab
```

这会删除 `~/Library/Preferences/local.cmdtab.CmdTab.plist`，其中保存着你的设置、语言选择和窗口大小记录。

## 构建与测试

安装带 macOS 27.3 或更新 SDK 的 Xcode 或 Command Line Tools。在项目根目录运行以下命令。

```sh
./build.sh          # 为这台 Mac 构建并在本地签名 build/CmdTab.app
./build.sh --test   # 运行测试，检查切换时序、窗口判断、命令参数和双语资源
```

然后运行 `open build/CmdTab.app` 启动应用。构建会在需要时通过 `Support/DrawIcon.swift` 重新生成 `Resources/CmdTab.icns`。

测试无需辅助功能权限，也不会操作正在运行的应用。手动测试时，保持目标应用运行，分别检查已有可见窗口、全部窗口最小化和已关闭最后一个窗口三种情况。

构建默认使用临时签名（ad hoc），未经 Apple 公证。可用 `SIGN_IDENTITY` 环境变量指定签名证书。重新构建后若授权失效，请参阅[无法添加或启用 CmdTab](#无法添加或启用-cmdtab)。如需登录时启动，请先将应用移到“应用程序”文件夹并从那里打开，然后再启用该选项。

## 来源与许可

功能参考 [TabLift 0014c7f](https://github.com/turtle-key/TabLift/tree/0014c7faed855a8c29d91649673e3298eda4c39e) © Mihai-Eduard Ghețu。[AGPL-3.0](LICENSE)。
