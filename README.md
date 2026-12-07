# Poptrans

极简原生 macOS 菜单栏划词翻译工具（Swift / AppKit + SwiftUI），支持 Google Cloud Translation API v2（Basic）和 Apple 本地翻译，配置一次后静默常驻菜单栏（`LSUIElement`，无 Dock 图标）。

## v1 核心特性

- **轻量触发与阅读**：鼠标拖选（位移 > 5px）、双击选词或三击选段后，在选区附近浮现圆形 **Trigger Badge**（Logo 2 矢量图标）；点击展开 **SplitTone Translation Card**（上方灰调原文带 3 行折叠/展开，下方高对比译文与一键 `复制` 译文按钮，支持卡片内局部选词，自动跟随 macOS 浅色/深色模式）。
- **智能方向识别**：去除空白、标点与符号后，汉字占比 > 50% 自动译为英文（`en`），否则译为简体中文（`zh-CN`）。
- **混合选区捕获（ADR 0001）**：优先通过 macOS Accessibility 直接读取选区与坐标（零剪贴板操作）；在 VS Code、Antigravity、Sublime Text 等不暴露 `AXSelectedText` 的编辑器中，自动备份剪贴板、模拟 `⌘C` 读取，并以 `org.nspasteboard.TransientType` / `org.nspasteboard.ConcealedType` 标记还原，避免污染 Raycast / Alfred / Paste 等剪贴板历史工具。
- **零干扰自动消退**：未点击的 Trigger Badge 在按键、滚轮、外部点击、切换应用或 3.5 秒无操作后立即隐藏；展开的 Translation Card 仅响应外部点击或 `Esc` 关闭，且智能避开屏幕顶部菜单栏与多显示器边界。
- **纯内存缓存**：最多保留 100 条会话级 LRU **Translation Cache**，重复划选同一文本零网络请求，不落盘。
- **克制的控制面**：菜单栏固定 5 项（`暂停/恢复 Poptrans`、`屏蔽/取消屏蔽 "<当前应用>"`、`开机自动启动`、`设置…`、`退出 Poptrans`）；设置窗口支持翻译引擎、云端额度、屏蔽应用和系统权限。

## 前置要求

1. **系统版本**：macOS 14.0+（Apple Silicon；若从源码构建需已安装 Xcode Command Line Tools / Swift 6+）。
2. **翻译引擎**：macOS 15 或更新版本可使用 Apple 本地翻译。macOS 14 需要 Google Cloud Translation API v2 Key。
3. **Google Cloud Translation API v2 Key（可选）**：
   - 在 [Google Cloud Console](https://console.cloud.google.com/) 启用 **Cloud Translation API**。
   - 前往 **APIs & Services → Credentials** 创建 API Key（建议在 Key 限制中仅允许 Cloud Translation API）。
   - 首次启动 Poptrans 时会自动打开设置窗口，将 Key 粘贴保存至 macOS 登录钥匙串，并点击 **测试连接** 验证网络与系统代理连通性。

## 准备 Apple 本地翻译

1. 在 macOS 15 或更新版本上打开 Poptrans 设置。
2. 在「Apple 本地翻译」中点击「下载英语和简体中文」，允许系统下载语言模型。
3. 等待两个翻译方向均显示「已下载」。
4. 如需仅使用本地翻译，将 Google 每月额度设为 0，或清除 Google API Key。无需配置 Google 账户。
5. 开启辅助功能与输入监控权限后，即可划词翻译。译文卡片底部显示「Apple 本地翻译」。

已下载的英语和简体中文模型可在没有网络时使用。若模型未就绪，划词翻译会提示打开设置。macOS 15 的系统翻译 API 无法禁止模型就绪检查之后被移除时出现下载确认。macOS 26 或更新版本使用仅限已安装模型的会话。

## Google 云端额度与自动回退

- 翻译优先读取会话缓存。未命中缓存时，Poptrans 在 Google 额度允许且已配置 API Key 的情况下优先使用 Google。
- 每月默认额度为 480,000 个源字符，可设为 0 至 500,000。首次安装自动从 0 开始计数，无需人工初始化，并在美国洛杉矶时区每月第一天自动重置；如在其他工具中也消耗了同一账单账号额度，可在设置中按需展开「校准本月其他来源用量」手动微调。设置中显示估算用量、剩余字符数、90% 提示及下次重置时间。实际费用以 Google Cloud Billing 为准。
- 若文本超过剩余额度、额度已用完、Key 缺失或 Google 请求失败（断网、超时、无权限、服务配额或服务错误），Poptrans 尝试 Apple 本地翻译一次。仅当下一次未缓存的翻译符合额度规则时，才重新尝试 Google。
- 首次因额度不足成功切换至 Apple 时，卡片显示原因提示，每个账单月仅显示一次。额度已用完时，设置持续显示状态。文本过长时，较短的文本仍可使用剩余额度。
- 卡片底部显示实际翻译引擎，命中缓存时同时显示「缓存」。若两个引擎均无法翻译，卡片显示原因，并提供「设置…」与「重试」。macOS 14 上仍严格执行云端额度限制。
- 「测试连接」仅检查 Google，并消耗实际测试文本的字符数。重试划词翻译与普通划词使用相同的缓存、额度和自动回退规则。

## 安装方式

### 方式一：下载 `.dmg` 一键安装（推荐）

1. 前往 [GitHub Releases](https://github.com/liumingjian/poptrans/releases/latest) 下载 `Poptrans-<version>-arm64.dmg`。
2. 双击打开 `.dmg`，将 **Poptrans.app** 拖入 **Applications** 文件夹即可。
3. **首次打开说明（未购买 Apple Developer ID 公证）**：由于公开 `.dmg` 采用 ad-hoc 签名，首次启动若系统提示“无法验证开发者”或“已损坏”，请执行一次以下命令解除下载隔离标记后再打开（或在「系统设置 → 隐私与安全性」点击 **仍要打开**）：

```bash
xattr -cr /Applications/Poptrans.app
```

> 提示：使用 ad-hoc 签名的 `.dmg` 每次升级覆盖新版后，macOS 可能会要求在「隐私与安全性」重新勾选一次 **辅助功能** 与 **输入监控**。如果你希望跨版本重装始终保留权限，可使用下方方式二。

### 方式二：从源码本地签名安装（跨重装保留权限，ADR 0003）

> **为什么需要固定本地代码签名证书？**  
> macOS TCC 将“辅助功能”权限绑定到应用的代码签名要求（Designated Requirement）。若使用 ad-hoc 签名（`codesign -s -`），每次重新编译都会改变签名指纹，导致必须反复在系统设置中开关权限。使用本地自签名证书后，后续反复执行 `./scripts/install.sh` 升级重装均可直接保留已授予的辅助功能权限。

#### 1. 创建本地代码签名证书（仅需一次）

1. 打开 **钥匙串访问（Keychain Access）**。
2. 点击顶部菜单：**钥匙串访问 → 证书助理 → 创建证书…**（Keychain Access → Certificate Assistant → Create a Certificate…）。
3. 填写以下字段：
   - **名称（Name）**：`Poptrans Local Code Sign`
   - **身份类型（Identity Type）**：`自签名根证书`（`Self-Signed Root`）
   - **证书类型（Certificate Type）**：`代码签名`（`Code Signing`）
4. 点击 **创建**（默认保存在“登录”钥匙串中）。
5. 如果证书不受信任，打开证书详情 → 信任，将 **代码签名** 单项设为 **始终信任**。关闭详情窗口并完成系统认证。

#### 2. 编译、签名并安装到 `/Applications`

```bash
./scripts/install.sh
```

脚本会自动检测登录钥匙串中的 `Poptrans Local Code Sign` 证书（若未找到会退出并给出指引，**绝不静默回退到 ad-hoc `-`**），编译 Release `.app`、生成 Logo 2 `.icns` 图标、执行签名与 `codesign --verify --deep --strict` 校验，安全替换 `/Applications/Poptrans.app` 并启动应用。

常用选项：

```bash
# 使用其他已有的本地代码签名证书
POPTRANS_SIGN_IDENTITY="Your Local Cert Name" ./scripts/install.sh

# 安装到自定义目录且不自动启动
./scripts/install.sh --dest /tmp/poptrans-stage --no-launch
```

## 日常用法与默认屏蔽终端

- **触发翻译**：在任意非屏蔽应用中用鼠标拖选、双击或三击文本，点击浮现的 Trigger Badge 即可查看译文；键盘选区（如 `Shift+方向键`、`⌘A`）不会触发。
- **单应用一键屏蔽**：切换回目标应用后，点击菜单栏 Poptrans 图标，选择 `屏蔽 "<应用名>"` 即可立即生效（菜单栏图标自动变暗提示）。
- **默认屏蔽的 7 款独立终端（Exclusion List，ADR 0002）**：
  - Terminal (`com.apple.Terminal`)
  - iTerm2 (`com.googlecode.iterm2`)
  - Ghostty (`com.mitchellh.ghostty`)
  - Warp (`dev.warp.Warp-Stable`)
  - Kitty (`net.kovidgoyal.kitty`)
  - Alacritty (`org.alacritty`)
  - WezTerm (`com.github.wez.wezterm`)
  可在设置窗口的“屏蔽应用列表”中随时移除任意项。

## 开发、测试与打包

> 在仅安装 Command Line Tools（无完整 Xcode.app）的 Mac 上，必须通过仓库脚本传入 `--build-system native` 及 CLT `Testing.framework` 路径。

```bash
./scripts/build.sh        # 编译 PoptransCore 与 Poptrans
./scripts/test.sh         # 运行全部 Swift Testing 自动化测试
./scripts/package-app.sh  # 仅组装未签名的 Release .build/Poptrans.app（含 Logo 2 AppIcon.icns）
./scripts/package-dmg.sh  # 构建可分发 Release .dmg（含 Applications 快捷方式）与 .sha256
```

## 实机验收清单

安装后，在设置窗口准备 Apple 本地翻译，或保存 API Key 并测试连接。通过「隐私与安全性」分别开启 **辅助功能** 和 **输入监控**。如果 macOS 要求退出重开，请重新启动 Poptrans。完成配置后，建议按以下清单做一次端到端验收：

- [ ] **菜单栏静默运行**：无 Dock 图标，菜单栏显示 Logo 2 单色模板图标，展开严格 5 项菜单。
- [ ] **原生与编辑器划词**：在 **Typora**（Accessibility 直读）、**VS Code**、**Antigravity**、**Sublime Text**（瞬态剪贴板回退）中拖选/双击英文与中文，Trigger Badge 与 Translation Card 锚点准确、方向自动切换、一键复制仅复制译文。
- [ ] **终端默认静默**：在 **Terminal** 中划选文本无 Trigger Badge，菜单栏图标自动变暗。
- [ ] **剪贴板历史无污染**：在 VS Code / Sublime Text 中划词前先复制一段文本，划词后按 `⌘V` 确认原剪贴板完好，且剪贴板管理器（如 Raycast / Alfred / Paste）未新增划词记录。
- [ ] **重装保留权限**：再次运行 `./scripts/install.sh` 覆盖安装后，无需在“系统设置 → 隐私与安全性 → 辅助功能”中重新勾选即可继续划词。
- [ ] **开机自启**：在菜单栏勾选 `开机自动启动`，注销或重启登录后自动静默启动。
- [ ] **自动本地回退**：记录当前额度并在设置中准备两个语言模型。调低正数额度，选取超出剩余字符数的文本，确认卡片显示 Apple 引擎与本月首次提示。用较短的选区验证剩余额度仍可使用。额度用完后确认设置持续显示状态。
- [ ] **离线翻译与缓存**：在确保语言模型已下载后断网，分别选取中文和英文，确认 Apple 引擎返回译文。重复翻译同一选区，确认出现缓存标记且额度不变。
- [ ] **缺失语言恢复**：语言模型未安装时，确认回退错误包含设置入口。在设置中准备模型后重试。
- [ ] **重装保留额度**：签名覆盖安装前后核对月度估算用量。确认原有辅助功能和输入监控权限仍有效。
