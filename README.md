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
   - **Apple 本地翻译（macOS 15+，免费离线，推荐先开）**：在「Apple 本地翻译」中点击 **下载英语和简体中文**，等待双向均显示 **已下载**（完成首次就绪检查，无需预先下载全部语言）。如需离线翻译日语、韩语、法语、德语等其他语言，可按需展开下方的 **更多离线语言（译为简体中文）** 逐个下载。如仅使用本地翻译，可将 Google 每月额度设为 `0`（无需 Google 账户）。
   - **Google Cloud Translation v2（可选；macOS 14 必选）**：在 [Google Cloud Console](https://console.cloud.google.com/) 启用 **Cloud Translation API** 并在 **APIs & Services → Credentials** 创建 API Key（建议仅限制 Cloud Translation API）→ 粘贴并点击 **保存** → 点击 **测试连接** 验证网络与代理。
2. **授予系统权限**：在「系统设置 → 隐私与安全性」分别开启 Poptrans 的 **辅助功能** 与 **输入监控**（若系统提示退出重开，重新启动 Poptrans）。

---

### 3. 开始划词

在任意非终端应用（如浏览器、Typora、VS Code 等）中**鼠标拖选、双击选词或三击选段** → 点击选区旁浮现的圆形 **Trigger Badge** 展开译文卡片 → 一键 **复制** 译文。

> 默认屏蔽 7 款常见独立终端，避免误触；需要临时暂停或屏蔽当前应用，直接点菜单栏图标即可。

## 核心特性

- **轻量触发与自由缩放卡片**：鼠标拖选（位移 > 5px）、双击选词或三击选段后浮现圆形 **Trigger Badge**（Logo 2 矢量图标）；点击展开 **SplitTone Translation Card**（上方灰调原文支持 3 行折叠/展开，下方高对比译文与一键 `复制` 译文按钮，支持卡片内局部选词，自动跟随浅色/深色模式）。阅读长段落时，可拖拽卡片的**四条边与四个角**自由调整宽高（突破默认 `360pt` 高度上限并限制在当前屏幕可见区域内），正文实时重排、展开原文区域按比例增长、方向箭头持续贴合选区，关闭或重新划词后自动恢复紧凑默认尺寸。
- **多语言自动方向识别与来源标注**：无需手动切换语种——中文（简体与繁体，含夹杂英文代码标识符的中文句子）自动译为英文（`中文 → 英文`），其余任意语言（英语、含假名或常见纯汉字词的日语、韩语、法语、德语、俄语、阿拉伯语、泰语等；Google Cloud 支持 130+ 种语言，Apple 本地翻译支持 macOS 提供的离线语言）均自动译为简体中文，并在卡片顶部展示真实来源语种（如 `日语 → 中文`、`法语 → 中文`、`英语 → 中文`，加载中或无法识别时显示 `自动 → 中文`）。
- **混合选区捕获（ADR 0001）**：优先通过 macOS Accessibility 直读选区与坐标（零剪贴板操作）；在 VS Code、Antigravity、Sublime Text 等不暴露 `AXSelectedText` 的编辑器中，自动备份剪贴板、模拟 `⌘C` 读取，并以 `org.nspasteboard.TransientType` / `org.nspasteboard.ConcealedType` 标记还原，不污染 Raycast / Alfred / Paste 等剪贴板历史。
- **零干扰自动消退**：未点击的 Trigger Badge 在按键、滚轮、外部点击、切换应用或 3.5 秒无操作后立即隐藏；展开的 Translation Card 仅响应外部点击或 `Esc` 关闭，自动避开菜单栏与多显示器边界。
- **纯内存缓存**：最多保留 100 条会话级 LRU **Translation Cache**，重复划选同一文本零网络请求，保留原始来源语种与引擎归属，不落盘。
- **克制的控制面**：菜单栏固定 5 项（`暂停/恢复 Poptrans`、`屏蔽/取消屏蔽 "<当前应用>"`、`开机自动启动`、`设置…`、`退出 Poptrans`）。

## 翻译引擎与月度额度

- **路由优先级**：先查会话缓存；未命中时，在已配置 API Key 且 Google 额度允许的情况下优先使用 Google，否则自动回退至 Apple 本地翻译。
- **自动月度额度保护**：每月默认额度为 `480,000` 源字符（可设为 `0`–`500,000`，`0` 为停用 Google）。首次安装自动从 `0` 开始计数，并在美国洛杉矶时区每月第一天自动重置；如在其他工具中也消耗了同一账单账号额度，可在设置中按需展开「校准本月其他来源用量（可选）」微调。实际费用以 Google Cloud Billing 为准。
- **无感本地回退**：文本超过剩余额度、额度用完、未配置 Key 或 Google 请求失败（断网、超时、无权限、服务配额/错误）时，Poptrans 尝试 Apple 本地翻译一次。首次因额度切换至 Apple 时卡片提示一次（每账单月一次）；卡片底部始终标明实际引擎及 `缓存` 标记。
- **Apple 本地翻译与按需离线语言管理**：
  - 核心 `英语 ↔ 简体中文` 模型满足首次引导就绪门槛；在 macOS 15+ 设置中可按需展开 **更多离线语言（译为简体中文）**（折叠时显示 `已下载 X / N`），查看已去重（不含核心英语变体与不支持的中文目标）的 macOS 支持语言列表，并逐个触发系统下载授权与自动状态刷新。
  - 本地回退在设备端识别来源语种（含短英文单词如 `cat` 的英语回退保护，且绝不提交中文到简体中文），划词过程中不弹出系统下载框；当目标离线模型尚未下载或 Apple 暂不支持该语种（如希腊语、瑞典语）时，卡片会给出明确语种提示与 `设置…` 入口。
  - macOS 14 保持仅提示系统要求且由 Google Cloud 承接多语言翻译；macOS 15 的系统翻译 API 无法禁止模型就绪检查后被系统移除时弹出下载确认；macOS 26+ 使用仅限已安装模型的会话。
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
- [ ] **多语言云端翻译与来源标注**：配置 Google API Key 后，分别划选日语（含假名如 `日本語の翻訳` 与纯汉字如 `東京都渋谷区`）、韩语、法语、德语、俄语、繁体中文（`繁體中文介面設定`）与简体中文，确认翻译准确且卡片显示中文来源标签（如 `日语 → 中文`、`法语 → 中文`、`中文 → 英文`）。
- [ ] **按需下载离线语言与多语言离线回退**：在设置中展开 **更多离线语言（译为简体中文）** 并下载日语，将 Google 额度设为 `0` 后断网，确认日语离线译为简体中文并显示 `Apple 本地翻译` 与 `日语 → 中文`；划选未下载的法语确认出现法语专属缺失提示与 `设置…` 入口；划选 Apple 暂不支持的希腊语确认出现希腊语不支持提示；划选短英文 `cat` 确认离线英语翻译仍正常工作。
- [ ] **卡片自由缩放**：翻译长段落打开 Translation Card 后，分别拖拽四边与四角拉宽并拉高超过 `360pt`，确认正文实时重排、展开原文按比例扩大、箭头持续对齐、局部选词与边缘点击无误关闭；切换 `展开原文`/`收起` 确认手动尺寸保留；关闭后再划选单词确认恢复紧凑默认尺寸。
- [ ] **缺失语言恢复**：语言模型未安装时，确认回退错误包含设置入口。在设置中准备模型后重试。
- [ ] **重装保留额度**：签名覆盖安装前后核对月度估算用量。确认原有辅助功能和输入监控权限仍有效。

</details>
