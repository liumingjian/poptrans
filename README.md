# Poptrans

极简原生 macOS 菜单栏划词翻译工具（Swift / AppKit + SwiftUI），支持 **Apple 本地翻译（免费离线）** 与 **Google Cloud Translation API v2（Basic）**，配置一次后静默常驻菜单栏（`LSUIElement`，无 Dock 图标）。

> 系统要求：**macOS 14.0+（Apple Silicon）**；macOS 15+ 支持 Apple 本地离线翻译，macOS 14 需配置 Google Cloud Translation API v2 Key。

## 快速开始（Quick Start）

### 1. 安装（三选一）

#### 方式 A：让 AI Agent 自动安装（推荐给 Claude Code / Codex / Antigravity / Cursor 用户）

把下面这句直接发给你的 Coding Agent：

```text
请按 https://raw.githubusercontent.com/liumingjian/poptrans/main/docs/agent-install.md 在本机安装并启动 Poptrans。
```

Agent 会自动检查系统与工具链、按需选择 `.dmg` 或源码本地签名构建、在涉及钥匙串信任或系统权限时给出精确步骤，并完成签名与进程校验（完整执行清单见 [`docs/agent-install.md`](docs/agent-install.md)）。

#### 方式 B：下载 `.dmg` 一键安装（免编译）

1. 前往 [GitHub Releases](https://github.com/liumingjian/poptrans/releases/latest) 下载 `Poptrans-<version>-arm64.dmg`。
2. 双击打开 `.dmg`，将 **Poptrans.app** 拖入 **Applications**。
3. 首次打开若系统提示“无法验证开发者”或“已损坏”（未购买 Apple Developer ID 公证），执行一次命令解除下载隔离标记后再启动：

```bash
xattr -cr /Applications/Poptrans.app && open /Applications/Poptrans.app
```

> 提示：公开 `.dmg` 采用 ad-hoc 签名，后续升级覆盖新版后 macOS 可能会要求重新勾选一次权限。如需跨重装保留权限或体验最新 `main`，请使用方式 C。

#### 方式 C：从源码本地签名安装（跨重装保留权限 / 最新 `main`）

需已安装 Xcode Command Line Tools（Swift 6+），并一次性创建本地代码签名证书（步骤见 [本地代码签名证书（ADR 0003）](#本地代码签名证书adr-0003)）：

```bash
git clone https://github.com/liumingjian/poptrans.git
cd poptrans
./scripts/install.sh
```

---

### 2. 首次配置（约 1 分钟）

首次启动会自动打开设置窗口，完成以下两步即可：

1. **选择翻译引擎**（二选一或同时启用）：
   - **Apple 本地翻译（macOS 15+，免费离线，推荐先开）**：在「Apple 本地翻译」中点击 **下载英语和简体中文**，等待双向均显示 **已下载**。如仅使用本地翻译，可将 Google 每月额度设为 `0`（无需 Google 账户）。
   - **Google Cloud Translation v2（可选；macOS 14 必选）**：在 [Google Cloud Console](https://console.cloud.google.com/) 启用 **Cloud Translation API** 并在 **APIs & Services → Credentials** 创建 API Key（建议仅限制 Cloud Translation API）→ 粘贴并点击 **保存** → 点击 **测试连接** 验证网络与代理。
2. **授予系统权限**：在「系统设置 → 隐私与安全性」分别开启 Poptrans 的 **辅助功能** 与 **输入监控**（若系统提示退出重开，重新启动 Poptrans）。

---

### 3. 开始划词

在任意非终端应用（如浏览器、Typora、VS Code 等）中**鼠标拖选、双击选词或三击选段** → 点击选区旁浮现的圆形 **Trigger Badge** 展开译文卡片 → 一键 **复制** 译文。

> 默认屏蔽 7 款常见独立终端，避免误触；需要临时暂停或屏蔽当前应用，直接点菜单栏图标即可。

## 核心特性

- **轻量触发与阅读**：鼠标拖选（位移 > 5px）、双击选词或三击选段后浮现圆形 **Trigger Badge**（Logo 2 矢量图标）；点击展开 **SplitTone Translation Card**（上方灰调原文支持 3 行折叠/展开，下方高对比译文与一键 `复制` 译文按钮，支持卡片内局部选词，自动跟随浅色/深色模式）。
- **智能方向识别**：去除空白、标点与符号后，汉字占比 > 50% 自动译为英文（`en`），否则译为简体中文（`zh-CN`）。
- **混合选区捕获（ADR 0001）**：优先通过 macOS Accessibility 直读选区与坐标（零剪贴板操作）；在 VS Code、Antigravity、Sublime Text 等不暴露 `AXSelectedText` 的编辑器中，自动备份剪贴板、模拟 `⌘C` 读取，并以 `org.nspasteboard.TransientType` / `org.nspasteboard.ConcealedType` 标记还原，不污染 Raycast / Alfred / Paste 等剪贴板历史。
- **零干扰自动消退**：未点击的 Trigger Badge 在按键、滚轮、外部点击、切换应用或 3.5 秒无操作后立即隐藏；展开的 Translation Card 仅响应外部点击或 `Esc` 关闭，自动避开菜单栏与多显示器边界。
- **纯内存缓存**：最多保留 100 条会话级 LRU **Translation Cache**，重复划选同一文本零网络请求，不落盘。
- **克制的控制面**：菜单栏固定 5 项（`暂停/恢复 Poptrans`、`屏蔽/取消屏蔽 "<当前应用>"`、`开机自动启动`、`设置…`、`退出 Poptrans`）。

## 翻译引擎与月度额度

- **路由优先级**：先查会话缓存；未命中时，在已配置 API Key 且 Google 额度允许的情况下优先使用 Google，否则自动回退至 Apple 本地翻译。
- **自动月度额度保护**：每月默认额度为 `480,000` 源字符（可设为 `0`–`500,000`，`0` 为停用 Google）。首次安装自动从 `0` 开始计数，并在美国洛杉矶时区每月第一天自动重置；如在其他工具中也消耗了同一账单账号额度，可在设置中按需展开「校准本月其他来源用量（可选）」微调。实际费用以 Google Cloud Billing 为准。
- **无感本地回退**：文本超过剩余额度、额度用完、未配置 Key 或 Google 请求失败（断网、超时、无权限、服务配额/错误）时，Poptrans 尝试 Apple 本地翻译一次。首次因额度切换至 Apple 时卡片提示一次（每账单月一次）；卡片底部始终标明实际引擎及 `缓存` 标记。
- **Apple 本地翻译说明**：已下载的英语和简体中文模型支持离线使用。macOS 15 的系统翻译 API 无法禁止模型就绪检查后被系统移除时弹出下载确认；macOS 26+ 使用仅限已安装模型的会话。
- **测试连接与重试**：「测试连接」仅检查 Google 并消耗实际测试文本字符数；卡片内重试遵循相同的缓存、额度与回退规则。

## 本地代码签名证书（ADR 0003）

> **为什么需要固定本地代码签名证书？**  
> macOS TCC 将“辅助功能”权限绑定到应用的代码签名要求（Designated Requirement）。ad-hoc 签名（`codesign -s -`）每次重编译都会改变签名指纹，导致必须反复开关权限。使用本地自签名证书后，后续反复执行 `./scripts/install.sh` 升级重装均可直接保留权限。

一次性创建步骤（约 30 秒）：

1. 打开 **钥匙串访问（Keychain Access）**。
2. 顶部菜单：**钥匙串访问 → 证书助理 → 创建证书…**（Keychain Access → Certificate Assistant → Create a Certificate…）。
3. 填写：
   - **名称（Name）**：`Poptrans Local Code Sign`
   - **身份类型（Identity Type）**：`自签名根证书`（`Self-Signed Root`）
   - **证书类型（Certificate Type）**：`代码签名`（`Code Signing`）
4. 点击 **创建**（默认保存在“登录”钥匙串中）。
5. 双击该证书 → 展开 **信任** → 将 **代码签名** 单项设为 **始终信任**，关闭详情窗口并完成系统认证。

`./scripts/install.sh` 会自动检测该证书（未找到或未信任时退出并给出指引，**绝不静默回退到 ad-hoc `-`**），编译 Release `.app`、生成 Logo 2 `.icns` 图标、签名并通过 `codesign --verify --deep --strict` 校验后替换 `/Applications/Poptrans.app` 并启动。

常用选项：

```bash
# 使用其他已有的本地代码签名证书
POPTRANS_SIGN_IDENTITY="Your Local Cert Name" ./scripts/install.sh

# 安装到自定义目录且不自动启动
./scripts/install.sh --dest /tmp/poptrans-stage --no-launch
```

## 日常用法与默认屏蔽终端

- **触发方式**：仅响应鼠标拖选、双击或三击；键盘选区（如 `Shift+方向键`、`⌘A`）不会触发。
- **单应用一键屏蔽**：切换回目标应用后，点击菜单栏 Poptrans 图标选择 `屏蔽 "<应用名>"` 立即生效（图标自动变暗提示）。
- **默认屏蔽的 7 款独立终端（Exclusion List，ADR 0002）**：Terminal (`com.apple.Terminal`)、iTerm2 (`com.googlecode.iterm2`)、Ghostty (`com.mitchellh.ghostty`)、Warp (`dev.warp.Warp-Stable`)、Kitty (`net.kovidgoyal.kitty`)、Alacritty (`org.alacritty`)、WezTerm (`com.github.wez.wezterm`)。可在设置中随时移除。

## 开发、测试与打包

> 在仅安装 Command Line Tools（无完整 Xcode.app）的 Mac 上，必须通过仓库脚本传入 `--build-system native` 及 CLT `Testing.framework` 路径。

```bash
./scripts/build.sh        # 编译 PoptransCore 与 Poptrans
./scripts/test.sh         # 运行全部 Swift Testing 自动化测试
./scripts/package-app.sh  # 仅组装未签名的 Release .build/Poptrans.app（含 Logo 2 AppIcon.icns）
./scripts/package-dmg.sh  # 构建可分发 Release .dmg（含 Applications 快捷方式）与 .sha256
```

## 实机验收清单

<details>
<summary>展开端到端实机验收清单</summary>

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

</details>
