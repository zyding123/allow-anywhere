# 允许任何来源 · AllowAnywhere

一个原生 macOS 小工具：**点一下，按系统引导用触控 ID（或密码）确认，把「任何来源」打开**；用完也可以一键「恢复默认安全设置」。自动识别 macOS 版本并选用对应系统的正确命令；不依赖终端，不关闭 SIP；除主动检查更新外不联网。主界面底部还带 **检查更新**（应用内下载 + 进度条 + 校验安装）和 **项目主页** 按钮。

它很轻，而且**不会自己偷偷退出**：操作成功后结果留在窗口里，你点左上角红色关闭按钮即完全退出进程——不残留进程、Dock 不留小点、没有菜单栏图标、登录项、守护进程或 helper。

> 当前版本：`v0.1.2`（2026-12-17）。界面语言随系统自动切换简体中文 / English。

![主界面](docs/screenshots/main-off-light.png)

## 它解决什么问题

从网上下载的未签名 / 未公证 App 经常被 Gatekeeper 拦下；手动处理要在「终端 → `sudo spctl ...` → 输入密码 → 系统设置 → 下拉菜单 → 再次验证」之间来回切换。这个工具把流程压缩成：

- **macOS 13–14**：点一下 → 系统管理员验证 → 立即生效（`spctl --master-disable`）。
- **macOS 15 及以上**（Sequoia / Tahoe 26 / Golden Gate 27）：点一下 → 自动解锁「任何来源」选项 → 自动打开「系统设置 › 隐私与安全性」→ 在系统界面里选「任何来源」并用 **触控 ID** 确认。之后 App 自动检测，状态更新为「已开启」。

> 为什么 macOS 15+ 不能真正「点一下就好」？从 macOS 15 起，Apple 废除了直接关闭 Gatekeeper 的 `--master-disable`，系统强制要求用户在「系统设置」里亲自确认（系统级限制，第三方 App 无法绕过，也不应绕过）。本工具做的是：帮你把选项解锁、把页面送到眼前、把步骤标清楚、并在完成后自动确认。

## 功能

| 功能 | 说明 |
|---|---|
| 版本自适应 | 自动读取 macOS 版本与 Build，选择经典流程（≤14）或设置确认流程（≥15） |
| 一键开启 | 按当前版本执行正确命令，并实时验证结果 |
| 只解锁选项（macOS 15+） | 用 `spctl --global-disable` 让「任何来源」出现在系统设置，自动跳转设置页并给出 3 步指引 |
| 引导模式 | 每 1.5 秒自动检测是否已开启；成功后状态卡与横幅更新为「已开启」，窗口保留供你确认 |
| 恢复默认 | 一键切回「App Store 与已认可的开发者」（`--master-enable` / `--global-enable`），验证成功后同样保留窗口 |
| 关闭即完全退出 | 点左上角红色关闭按钮直接结束进程：无残留进程、Dock 无小点、无菜单栏/状态栏图标；不装守护进程/helper/登录项 |
| 状态透明 | 界面底部直接显示将要执行的完整命令；日志可查看、可复制 |
| 检查更新 | 主界面底部「检查更新」：查询 GitHub 最新 Release（API 失败自动回退 `releases.atom`）；有新版时弹窗确认，应用内下载（**进度条 + 百分比/已下载大小，可取消**）→ SHA-256 校验 → 解压并核对 Bundle ID / 版本 → 退出后替换 App 并自动重启 |
| 项目主页 | 底部「项目主页」按钮，用默认浏览器打开 https://github.com/zyding123/allow-anywhere |
| 诊断模式 | 命令行 `--diagnose [--json]` 只读报告；`--check-update` / `--update-dry-run` 可单独验证更新链路 |
| 零依赖 | 单个 Swift 编译产物（arm64 + x86_64 通用二进制，已 strip，约 0.85 MB；整个 App 约 1.3 MB）；除检查/下载更新外不联网、不收集任何数据 |

| 未开启（新流程） | 等待系统设置确认 | 已开启 |
|---|---|---|
| ![](docs/screenshots/main-off-light.png) | ![](docs/screenshots/waiting-settings-light.png) | ![](docs/screenshots/anywhere-on-light.png) |

## 版本矩阵

| macOS 版本 | 开启「任何来源」 | 恢复默认 | 体验 |
|---|---|---|---|
| 13 Ventura – 14 Sonoma | `sudo spctl --master-disable` | `sudo spctl --master-enable` | 管理员验证后立即生效 |
| 15 Sequoia | `spctl --global-disable` 解锁选项 → 系统设置里确认 | `sudo spctl --global-enable` | 解锁 + 系统设置确认（可用触控 ID） |
| 26 Tahoe | 同上 | 同上 | 同上 |
| 27 Golden Gate | 同上 | 同上 | 同上 |

> 说明：macOS 15.0 起 `--master-disable` / `--master-enable` 已废弃；`--global-disable` **只负责让选项在系统设置中出现**，真正的切换由系统设置里的用户确认完成，`--global-enable` 则需要管理员权限。

## 使用方法

### 方式 A：Homebrew Cask（推荐）

```bash
brew tap zyding123/tap
brew install --cask allowanywhere
# 若 Homebrew 提示 untrusted tap（Homebrew 7 起）：先执行 brew trust zyding123/tap，再重试安装
```

Homebrew 7 安装的 App 仍带 `com.apple.quarantine` 隔离属性（实测）；当前未公证，首次打开仍需 **右键 → 打开**，或先执行 `xattr -dr com.apple.quarantine /Applications/AllowAnywhere.app`。应用内置更新（cask 标记 `auto_updates`），也可用 `brew upgrade --cask allowanywhere` 升级；卸载用 `brew uninstall --cask allowanywhere`（加 `--zap` 同时清理偏好与缓存）。Tap 仓库：https://github.com/zyding123/homebrew-tap

### 方式 B：下载构建产物

从 GitHub Releases 下载 `AllowAnywhere-0.1.2-macOS-universal-adhoc.zip`，解压后把 `AllowAnywhere.app` 拖进「应用程序」。

> 注意：构建产物使用 ad-hoc 签名、**未公证**，首次打开可能被 Gatekeeper 拦。放在「应用程序」后按提示到「系统设置 › 隐私与安全性 › 安全性」点「仍要打开」，或在终端执行：
> `xattr -dr com.apple.quarantine /Applications/AllowAnywhere.app`

### 方式 C：从源码构建（需要 Xcode 或命令行工具）

```bash
./scripts/build.sh          # 产出 build/AllowAnywhere.app（通用二进制，ad-hoc 签名）
./scripts/test.sh           # 单元测试 + 只读诊断 + 「关闭窗口即退出」测试
open build/AllowAnywhere.app
```

指定签名身份（正式发布时）：

```bash
CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build.sh
```

### 命令行（只读排障 / 自检）

```bash
build/AllowAnywhere.app/Contents/MacOS/AllowAnywhere --diagnose
build/AllowAnywhere.app/Contents/MacOS/AllowAnywhere --diagnose --json
build/AllowAnywhere.app/Contents/MacOS/AllowAnywhere --self-test
build/AllowAnywhere.app/Contents/MacOS/AllowAnywhere --close-test   # 验证关闭窗口后进程完全退出（离屏窗口，约 1 秒）
build/AllowAnywhere.app/Contents/MacOS/AllowAnywhere --check-update  # 只读查询 GitHub 最新版本（会联网）
build/AllowAnywhere.app/Contents/MacOS/AllowAnywhere --update-dry-run # 演练：查询→下载→SHA256→解压校验，不替换 App（会联网）
```

## 安全说明

- **只调用系统自带的 `/usr/sbin/spctl`**，参数是写死的常量（`--global-disable` / `--global-enable` / `--master-disable` / `--master-enable` / `--status` / `--disable-status`），不接受任何用户输入，不拼接任意 shell 命令。
- **不关闭 SIP**，不写 `/var/db/SystemPolicyConfiguration/*`，不安装 launchd 守护进程或特权 helper，不留后台常驻。
- **管理员权限只用于**：经典流程的开关、恢复默认安全设置（`--global-enable`）、以及当 `--global-disable` 普通权限无法解锁选项时的兜底。授权由 macOS 系统对话框（SecurityAgent）弹出，本工具不接触、不保存你的密码。
- 开启「任何来源」会全局降低 Gatekeeper 防护。**装完需要的 App 后建议点「恢复默认安全设置」**。若系统设置了设备管理（MDM）或关闭了相关权限，选项可能不可用，本工具会如实报告而不是绕过。
- **只有点「检查更新」或确认「下载并安装」时才联网**（GitHub API、`releases.atom`、Release 下载地址）；其余功能完全离线，没有任何遥测；「复制诊断信息」只是写入剪贴板。
- 更新包会核对 `SHA256SUMS.txt`、解压后核对 Bundle ID 与版本号，全部通过才替换 App；任一步失败都会停止并提示，不会安装未校验的文件。

## 验证状态与已知限制

**已验证（自动化与开发机实测）**

- **78 项内置单元测试**全部通过（macOS 11–30 的流程选择、命令构造、参数转义、输出解析、成功判定策略、行为回归、诊断 JSON，以及更新检查：版本比较、API/Atom 解析、SHA256SUMS 解析、安装脚本生成）。
- 更新链路实测：`--check-update` 能读取线上 Release 信息；`--update-dry-run` 用与界面相同的 `UpdateDownloader` 下载更新包（实测收到进度回调）、核对 SHA-256、解压并核对 Bundle ID/版本，全程不替换 App。
- Homebrew tap `zyding123/homebrew-tap` 已发布：`brew audit --cask allowanywhere` 通过、`brew livecheck` 识别 0.1.2、cask 内 SHA-256 与 Release 资产一致；`brew install --cask allowanywhere` 已实测安装成功（v0.1.2，装入 `/Applications`）。
- `--close-test` 走与点击红色关闭按钮相同的 AppKit 窗口关闭链路（窗口在屏幕外），实测约 1.0 秒后进程结束、退出码 0、无残留进程；全仓没有 `NSStatusItem`、`NSStatusBar` 或 `LSUIElement`。
- 从空白 `build/` 全量重建 + `./scripts/test.sh` 通过；通用二进制（arm64 + x86_64，strip 后约 887 KB）、整个 App 约 1.3 MB。
- macOS 27.3（Build 26C60，arm64）只读诊断输出与实际一致；正常启动、退出无崩溃；7 种界面状态亮/暗色离屏渲染排版完整。
- 「开启任何来源」的 3 步引导界面经实际使用确认清晰可行。

**尚未验证 / 已知限制**

- 管理员授权弹窗的具体外观与是否提供触控 ID 由系统决定（取决于 macOS 版本与签名状态）。
- 在「任何来源」选项**尚未解锁**的机器上，`spctl --global-disable` 是否普通权限即可解锁未实测；程序会在 `--disable-status` 复查失败时自动升级为管理员授权重试。
- 现代流程下 `spctl --global-enable` 能否直接恢复默认未实测；若不能，界面会提示并打开系统设置手动切回。
- macOS 13 / 14 的经典流程未在真机实测。
- 真实鼠标点击红色关闭按钮的体感未单独录制；同一关窗链路已由 `--close-test` 覆盖。
- 更新流程里「弹窗 → 进度面板 → 替换并重启」的真实鼠标点击路径未做 GUI 自动化；下载进度回调、校验、解压与安装脚本已分别验证。首次自动更新建议在「应用程序」目录下进行并留意进度面板。
- Homebrew 7 安装后 App 仍带 `com.apple.quarantine`，首次打开需右键 → 打开或 `xattr` 去除；不是「brew 装完即免确认」的体验。

## 分发与签名

工具自己如果被 Gatekeeper 拦住会非常讽刺，所以正式对外发布建议走 Developer ID：

| 方案 | 用户体验 | 成本 | 备注 |
|---|---|---|---|
| **Developer ID + 公证**（推荐） | 下载双击即开 | Apple Developer Program $99/年 | 需 hardened runtime + 时间戳 + notarize + staple |
| Homebrew Cask | `brew tap zyding123/tap && brew install --cask allowanywhere`；Homebrew 7 仍会带隔离属性，首次需右键打开 | 免费 | 已提供官方 tap：https://github.com/zyding123/homebrew-tap （`brew audit` 通过，`auto_updates`） |
| Ad-hoc 签名 zip | 首次仍需「仍要打开」或 `xattr` | 免费 | 当前 Release 属于这一档 |
| 仅源码 | 用户自行编译 | 免费 | 最安全透明，但门槛高 |

## 项目结构

```
allow-anywhere/
├── Sources/AllowAnywhere/     # Swift 源码（AppKit + SwiftUI，纯 swiftc 编译，无 Xcode 工程）
│   ├── Models.swift           # 版本、策略、命令值类型、输出解析、行为开关
│   ├── GatekeeperService.swift# spctl 调用与结果探测
│   ├── PrivilegedRunner.swift # 系统管理员授权窗（NSAppleScript do shell script）
│   ├── AppState.swift         # 状态机：检测 / 解锁 / 等待确认轮询 / 恢复默认（成功后不退出）
│   ├── AppDelegate.swift      # 窗口与菜单；关闭最后窗口即终止进程（含 --close-test 钩子）
│   ├── ContentView.swift      # 界面（含底部的检查更新 / 项目主页按钮）
│   ├── UpdateSupport.swift    # 更新检查/下载器（进度回调）/SHA-256 校验/解压/安装脚本
│   ├── UpdateManager.swift    # 更新流程与下载进度面板（浮窗：进度条 + 百分比/大小 + 取消）
│   ├── Snapshot.swift         # 离屏渲染各 UI 状态（开发/文档用）
│   └── SelfTest.swift         # 内置单元测试（含行为回归与更新解析断言）
├── Resources/                 # Info.plist、中英文本地化
├── Tools/make_icon.swift      # 矢量绘制 App 图标
├── scripts/build.sh           # 一键构建 .app
├── scripts/test.sh            # 单测 + 只读诊断 + 关闭窗口退出测试
├── docs/
│   ├── gatekeeper-notes.md    # Gatekeeper / spctl 技术笔记：实测输出、版本矩阵、触控 ID 边界、参考
│   └── screenshots/           # 界面渲染图
└── ci/github-actions-build.yml # GitHub Actions 工作流模板（复制到 .github/workflows/ 即可启用）
```

## 技术笔记

系统版本的命令差异、macOS 27.3 上的实测输出、系统设置扩展文案、触控 ID 能力边界与参考链接见 [`docs/gatekeeper-notes.md`](docs/gatekeeper-notes.md)。

## License

[MIT](LICENSE) © 2026 zyding123

---

### English (short)

**AllowAnywhere** is a tiny native macOS utility that turns on "Allow applications from Anywhere" for you. It detects the macOS version and picks the right flow:

- **macOS 13–14**: runs `spctl --master-disable` through the standard administrator prompt and verifies the result.
- **macOS 15+ (Sequoia / Tahoe 26 / Golden Gate 27)**: macOS no longer allows a silent toggle. The app runs `spctl --global-disable` to reveal the option, opens System Settings › Privacy & Security, shows a 3-step guide, and watches `spctl --status` until you confirm with Touch ID. A "Restore Default Security" button runs `spctl --global-enable`.
- **Footer buttons**: **Check for Updates** queries GitHub Releases (API with `releases.atom` fallback), offers an in-app download with a progress bar (percent + bytes, cancelable), verifies SHA-256, checks the bundle ID/version, then swaps the app and relaunches; **Project Page** opens the GitHub page in your browser. The app is offline unless you use these network features.

The result stays on screen after success — the app never quits on its own. Clicking the red close button terminates the whole process: no lingering process, no Dock dot, no status-bar item, no background helper. No SIP changes, no network access, no telemetry. Build with `./scripts/build.sh` (universal binary, macOS 13+, no Xcode project needed) and test with `./scripts/test.sh`.
