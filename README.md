# CmdTab

[简体中文](#简体中文) · [English](#english)

## 简体中文

CmdTab 是一款 macOS 菜单栏工具。用 ⌘Tab 切换应用时，它会恢复最小化的窗口。如果仍没有可见窗口，它会通过 `open -a` 请求应用重新打开。

### 构建与运行

需要 macOS 27.3 或更高版本，以及带 macOS 27.3 或更新 SDK 的 Command Line Tools。脚本使用 `swiftc` 编译当前 CPU 架构，并签名生成的应用。无需 Xcode 工程或第三方依赖。

```sh
./build.sh
open build/CmdTab.app
```

首次启动时，点「打开辅助功能…」，在「系统设置 → 隐私与安全性 → 辅助功能」允许 CmdTab 控制目标应用。授权状态每 3 秒刷新一次。

**界面语言**默认跟随系统。可在「设置 → 通用 → 语言」选择「跟随系统」「简体中文」或「English」。切换立即生效，重启后保留选择。若系统首选语言列表中没有中文或英文，则使用英文。

### 设置

「通用」管理语言、登录启动、菜单栏图标和辅助功能权限。「窗口切换」管理窗口恢复、自动打开、最小化和快捷键开关。

**本屏无窗口时切换到下一个应用** 默认关闭。开启后，最小化或用 ⌘W 关闭当前显示器上的最后一个窗口时，CmdTab 会直接激活本屏仍有可见窗口的最近使用应用。原应用若仍在运行，通常会排在系统 ⌘Tab 列表的第二位。若只关闭了一个标签页、本屏仍有该应用的窗口，或没有其他可选应用，焦点保持不变。

- **⌘Tab** 切换应用。默认恢复全部最小化窗口。关闭「恢复全部最小化窗口」后，仅在没有可见窗口时恢复一个。
- **⌘ + 反引号** 在当前应用的窗口间切换。按住 Shift 反向切换，松开 ⌘ 确认，Esc 取消。
- **⇧⌘M** 最小化当前应用的所有窗口。
- **⌘W** 关闭 CmdTab 设置窗口，应用继续在后台运行。
- 从菜单栏可暂停、继续或退出。若隐藏了菜单栏图标，再次打开 CmdTab 即可返回设置。

松开 ⌘ 后，CmdTab 会等待前台应用稳定，优先恢复或前置已有窗口。仍无可见窗口时，它将正在运行的应用完整路径传给 `/usr/bin/open -a`。Finder、iTerm2、钉钉及其他应用使用同一逻辑。应用自行决定显示主窗口、新建窗口或忽略请求。同一进程两秒内最多收到一次打开请求。

### 验证与签名

`./build.sh --test` 检查切换时序、窗口判断、命令参数和双语资源。测试无需辅助功能权限，也不会操作正在运行的应用。手动测试时，保持目标应用运行，分别检查已有可见窗口、全部窗口最小化和已关闭最后一个窗口三种情况。

默认使用本地临时签名。重新构建后若授权失效，请退出旧版本，在辅助功能列表中移除旧条目并添加新应用。可用 `SIGN_IDENTITY` 环境变量指定签名证书。登录时启动默认关闭，建议将应用放到固定位置后再启用。

## English

CmdTab is a macOS menu bar app that restores minimized windows when you switch apps with ⌘Tab. If no window appears, it asks the app to reopen using `open -a`.

### Build and run

Requires macOS 27.3 or later and Command Line Tools with the macOS 27.3 SDK or later. The script uses `swiftc` to compile for the current CPU architecture and signs the app. No Xcode project or third-party dependencies are required.

```sh
./build.sh
open build/CmdTab.app
```

On first launch, click **Open Accessibility…** and allow CmdTab to control the apps you use in **System Settings → Privacy & Security → Accessibility**. CmdTab checks access every three seconds.

**Language** defaults to **Follow System**. Choose **Follow System**, **简体中文**, or **English** in **Settings → General → Language**. Changes take effect immediately and persist across launches. CmdTab falls back to English if neither language is in your preferred languages list.

### Settings

Use **General** for language, launch at login, menu bar visibility, and Accessibility access. Use **Window Switching** to configure window restoration, reopening, minimization, and shortcuts.

**Switch apps when no windows remain** is off by default. When enabled, minimizing or closing an app’s last window on the current display with ⌘W activates the most recently used app with a visible window on that display. The original app normally comes second in ⌘Tab if it’s still running. Closing just a tab, leaving another window on the same display, or having no eligible destination keeps focus where it is.

- **⌘Tab** switches apps and restores all minimized windows by default. Turn off **Restore all minimized windows** to restore a single window only when none are visible.
- **⌘ + backtick** cycles through windows of the current app. Hold Shift to reverse direction, release ⌘ to select, or press Esc to cancel.
- **⇧⌘M** minimizes all windows of the current app.
- **⌘W** closes the CmdTab settings window and leaves the app running in the background.
- Use the menu bar to pause, resume, or quit. If you hide the menu bar icon, open CmdTab again to access Settings.

When you release ⌘, CmdTab waits for the active app to settle and tries to restore or raise existing windows. If none appear, it passes the running app’s full path to `/usr/bin/open -a`. Finder, iTerm2, DingTalk, and other apps use the same logic. Each app decides whether to show its main window, create a window, or ignore the request. CmdTab sends at most one request per process every two seconds.

### Tests and signing

Run `./build.sh --test` to check switching timing, window detection, command arguments, and translations. Tests do not require Accessibility access or interact with running apps. For manual checks, keep the target app running and try switching to it with a visible window, all windows minimized, and the last window closed.

The build uses an ad hoc signature by default. If access stops working after a rebuild, quit the old version and replace its entry in Accessibility settings. Set `SIGN_IDENTITY` to use a signing certificate. Open at login is off by default. Move the app to a permanent location before enabling it.

## 来源与许可 / Credits and license

功能参考 · Inspired by [TabLift 0014c7f](https://github.com/turtle-key/TabLift/tree/0014c7faed855a8c29d91649673e3298eda4c39e) © Mihai-Eduard Ghețu. [AGPL-3.0](LICENSE).
