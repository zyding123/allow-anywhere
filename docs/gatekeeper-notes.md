# Gatekeeper / spctl 技术笔记（macOS「任何来源」）

> 适用版本：AllowAnywhere v0.1.2 · 记录日期：2026-12-17
> 观察环境：Apple Silicon Mac（arm64），macOS 27.3（Build 26C60），简体中文界面

本文记录实现本工具时确认过的 `spctl` 行为、系统设置里的实际流程与相关限制。`spctl` 属于系统私有约定，Apple 可以在任意 macOS 版本中调整；升级系统后请以 `man spctl` 和实际输出为准。

## 摘要

1. **macOS 15.0 是分水岭**：
   - **macOS 14 及更早**：`spctl --master-disable` / `--master-enable` 可直接关闭 / 恢复 Gatekeeper（需管理员权限），「任何来源」选项随之出现 / 生效。
   - **macOS 15 及以后**：`--master-*` 被归入 deprecated。新增 `--global-disable`（仅让「任何来源」选项出现在系统设置中）、`--global-enable`（恢复评估，需 root）、`--disable-status`（查询选项是否可用）。**真正的切换必须由用户在「系统设置 › 隐私与安全性」里亲自确认**。
2. **读取状态要解析文本，不要看退出码**：`spctl --status` 输出 `assessments disabled` 时退出码是 `1`，输出 `assessments enabled` 时是 `0`。
3. **触控 ID**：macOS 15+ 的确认发生在系统设置自带的确认框（`SecurityAgent`）里，原生支持触控 ID / 密码；第三方 App 通过 AppleScript / Authorization Services 弹出的经典管理员授权窗是否提供触控 ID 取决于系统与签名状态，不能假定一定有。
4. 本工具因此只做三件事：按版本调用正确的 `spctl` 参数、自动打开系统设置并给出 3 步指引、轮询真实状态直到确认成功。

## 1. `spctl` 的选项（macOS 27.3）

`man spctl` 原文要点：

```
SYNOPSIS
     spctl --assess [-t type] [-] file ...
     spctl --status
     spctl --global-enable
     spctl --global-disable | --disable-status
     spctl --purge

     --global-enable
          Enable the assessment subsystem. Operations that are denied by
          system policy will fail; assessment APIs report the truth.
          Requires root access.

     --global-disable
          Reveal the option to allow applications downloaded from anywhere
          in the Privacy & Security settings pane.

     --disable-status
          Query whether the option to allow applications downloaded from
          anywhere in the Privacy & Security settings pane is available.

     --status
          Query whether the assessment subsystem is enabled or disabled.

DEPRECATED OPTIONS
     As of MacOS 15.0, operations that modify the rule database or the global
     state of the assessment subsystem will no longer be supported.
```

`strings /usr/sbin/spctl` 中与新版流程相关的提示语：

- `Globally disabling the assessment system needs to be confirmed in System Settings.`
- `The option to globally disable the assessment system is currently %s in System Settings.`（`%s` 取 `available` / `not available`）
- `master-disable` / `master-enable` 字面量仍存在，但按 man page 属于 15.0 起不再支持的旧操作。

## 2. 实测输出（非 root，只读 / 不改变状态）

| 命令 | 输出 | 退出码 |
|---|---|---|
| `/usr/sbin/spctl --status` | `assessments disabled` | **1** |
| `/usr/sbin/spctl --disable-status` | `The option to globally disable the assessment system is currently available in System Settings.` | 0 |
| `/usr/sbin/spctl --global-disable` | `Globally disabling the assessment system needs to be confirmed in System Settings.` | 1 |
| `/usr/sbin/spctl --master-disable` | 同上 | 1 |
| `/usr/sbin/spctl --global-enable` | `Operation not permitted` | 1 |
| `/usr/sbin/spctl --master-enable` | `Operation not permitted` | 1 |

要点：

- **`--status` 的退出码不能用来判断开关**：`assessments disabled` 时退出码是 1，必须解析文本。
- `--global-enable` 非 root 直接 `Operation not permitted`（man page 也写明需 root）。
- `--global-disable` 非 root 时不会报权限错误，而是提示去系统设置确认。它是否能在普通权限下直接「解锁选项」，取决于机器当时的状态；工具的做法是执行后立刻用 `--disable-status` 复查，若选项仍不可用，再通过管理员授权重试一次。
- 状态文件 `/var/db/SystemPolicyConfiguration/SystemPolicy-prefs.plist` 可读（root:wheel 644），`enabled = "no"` 对应 `assessments disabled`。本工具**只读它作为诊断佐证，绝不写入**。

## 3. 系统设置里的流程（macOS 27.3）

检查 `/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex`：

- Bundle ID：`com.apple.settings.PrivacySecurity.extension`，`Info.plist` 中 `allowsXAppleSystemPreferencesURLScheme = true`，可使用 `x-apple.systempreferences:` 深链。
- 二进制与本地化资源中出现的文案 / 标识：
  - `Allow From Anywhere`、`Allow from Anywhere Makes This Mac Less Secure`
  - `Allowing apps from anywhere will make your Mac less secure because this increases the risk of malware from unknown developers… only allow apps from developers you trust.`
  - `com.apple.Gatekeeper.anywhereChoiceSheet`，动作 `choseAnywhere` / `choseCancel`
  - `isAnywhereSourceAllowed`、`ui-get-devid`、`ui-get-notarized`
- 由此推断并在使用中印证的流程：用户在下拉菜单选「任何来源」→ 弹出「Allow From Anywhere」安全警示 sheet → 用触控 ID 或密码认证 → 点确认按钮 → `syspolicyd` 应用策略，`spctl --status` 变为 `assessments disabled`。

跳转深链：

```
x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Security
```

已验证可拉起「系统设置」；`?Security` 锚点用于尝试直接定位到「安全性」区域，不同版本表现可能略有不同。完整链路：`open -g` → 系统设置进程出现 → 正常退出。

## 4. 版本矩阵

| macOS | 开启「任何来源」 | 是否立即生效 | 恢复默认 | 触控 ID 位置 |
|---|---|---|---|---|
| 13–14 | `sudo spctl --master-disable` | 是 | `sudo spctl --master-enable` | 系统管理员授权窗（由系统决定是否提供触控 ID） |
| 15 Sequoia | `spctl --global-disable` 解锁选项 → 系统设置里确认 | 否，需设置确认 | `sudo spctl --global-enable` | 系统设置确认框 |
| 26 Tahoe | 同上 | 同上 | 同上 | 同上 |
| 27 Golden Gate | 同上 | 同上 | 同上 | 同上 |

（macOS 13/14 的行为来自公开资料与长期通用做法；macOS 15+ 的 `spctl` 选项与输出在 27.3 上实测，其余版本按 Apple 文档与 man page 推断。）

## 5. 工具里的关键设计

- **版本识别**：`ProcessInfo.processInfo.operatingSystemVersion` 取主/次/修订号，`sysctl kern.osversion` 取 Build；规则集中在一处：`major >= 15` 走设置确认流程，否则走经典流程。未知的未来版本默认走现代流程。
- **不绕过系统确认**：不写状态文件、不调用私有 XPC、不注入系统设置进程。这些做法随系统更新极易失效，也会破坏安全边界。
- **解锁兜底**：`--global-disable` 后复查 `--disable-status`；不可用时通过系统管理员授权弹窗重试（`NSAppleScript` 的 `do shell script … with administrator privileges`）。管理员权限只用于这几条固定命令，参数是写死的常量。
- **恢复默认**：现代流程 `spctl --global-enable`，经典流程 `spctl --master-enable`；执行后都用 `--status` 验证是否真的生效，未生效则提示并在现代流程下打开系统设置。
- **轮询**：等待确认阶段每 1.5 秒在后台队列执行一次只读 `spctl --status`（`Timer` 加入 `RunLoop.main` 的 `.common` 模式），命中目标状态即停止。
- **生命周期**：成功后只把界面切到完成态并保留窗口，**不自动退出**；关闭最后窗口时（`applicationShouldTerminateAfterLastWindowClosed` + `windowWillClose` 双保险）终止进程。整个程序没有 `NSStatusItem` / `NSStatusBar` / `LSUIElement`，也没有守护进程或 helper。`--close-test` 会走与点击红色关闭按钮相同的 AppKit 关窗链路来验证「关窗 → 进程结束、无残留」。
- **安全编码**：外部命令统一用 `ShellCommand(executable: 绝对路径, arguments: [常量])` 表达；只有 AppleScript 授权路径会构造命令字符串，并对单引号与 AppleScript 字符串字面量做转义（有单元测试覆盖）。

## 6. 触控 ID 与管理员授权的边界

- 系统设置里的确认框：原生支持触控 ID（Apple Silicon Mac 或带触控 ID 的键盘）。
- 第三方 App 的经典管理员授权窗（AppleScript `do shell script … with administrator privileges`、已弃用的 `AuthorizationExecuteWithPrivileges` 等）：是否提供触控 ID 取决于系统版本与请求方签名，资料显示通常为密码验证；Burrow（开源清理工具）在 2026 年的发布说明中提到，经典 osascript 授权窗是「password-only by construction」，要支持触控 ID 需要额外安装签名特权 helper（`SMAppService` launch daemon）。
- 本工具因此**不把触控 ID 押在经典授权窗上**：macOS 15+ 的触控 ID 验收全部发生在系统设置确认框；经典流程与恢复默认仍走系统管理员授权窗。若未来需要让这两条路径也稳定使用触控 ID，可考虑 `SMAppService` 签名 helper（会引入常驻组件，需单独评估）。

## 7. 应用内更新检查（v0.1.2）

- **触发**：只在用户点击主界面底部「检查更新」时联网；不自动检查。
- **查询**：先请求 `https://api.github.com/repos/zyding123/allow-anywhere/releases/latest`；失败或被限流时回退 `https://github.com/zyding123/allow-anywhere/releases.atom`，取第一条 `releases/tag/<tag>`。
- **版本比较**：按 `.` 分段做数值比较（`1.10.0 > 1.9.9`）。
- **资产约定**：更新包为文件名包含 `macOS` 且以 `.zip` 结尾的附件；校验文件为 `SHA256SUMS.txt`（Atom 回退时按同样命名规则拼下载地址）。
- **下载**：`URLSessionDownloadDelegate` 回调进度（百分比 + 已下载 / 总大小），浮窗 `NSPanel` 显示进度条与「取消」；关闭进度窗等同取消。
- **校验**：`SHA256SUMS.txt` 中查找对应 zip 的 SHA-256（兼容 `dist/` 路径前缀与 `*` 前缀）→ `/usr/bin/shasum -a 256` 对比；缺少校验文件或对不上则放弃安装（fail closed）。
- **解压与核对**：`/usr/bin/ditto -x -k` 解压 → 读取 `Info.plist`，要求 `CFBundleShortVersionString` 等于目标版本且 `CFBundleIdentifier` 与当前应用一致。
- **替换并重启**：写入临时脚本，等本进程退出后把旧 App 移到 `.old`、`cp -R` 新 App 到原位、删除 `.old`、`open` 重启；任一步失败自动回滚并重新打开旧 App。

## 8. 参考

- Apple `spctl(8)` man page（macOS 27.3 自带）
- Apple 支持：在 Mac 上安全地打开 App — https://support.apple.com/zh-cn/HT202491
- Apple 开发者论坛：Touch ID for admin privileges — https://forums.developer.apple.com/thread/130639
- Burrow（`caezium/burrow`）：`SECURITY.md` 与发布说明中关于经典授权窗与 `SMAppService` 触控 ID helper 的讨论 — https://github.com/caezium/burrow
- MacHow2：How To Allow Apps From Anywhere on a Mac — https://machow2.com/allow-apps-from-anywhere-on-mac/
- 火山引擎社区：《Swift 调用 NSAppleScript 执行提权脚本时如何触发 Touch ID 验证弹窗》— https://www.volcengine.com/article/2848260 （二手资料，相关说法未独立验证）
