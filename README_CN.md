# KnowType / 知键

[![CI](https://github.com/zzqDeco/KnowType/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/zzqDeco/KnowType/actions/workflows/ci.yml)

[English](README.md)

KnowType 是一款面向 macOS 的中英文输入法，使用 Swift 编写。它的 AI
能力围绕一个严格规则展开：纠错可以优化正在输入的前缀，但延续不能改写
已经锁定的前缀。

| 项目 | 当前状态 |
|---|---|
| 语言 | Swift 6（`swift-tools-version: 6.0`） |
| 平台 | macOS 13+（Universal 2：`arm64` + `x86_64`） |
| 核心包 | Swift Package Manager |
| 输入法宿主 | AppKit + InputMethodKit |
| 设置 UI | SwiftUI（内置 `KnowType 设置...`） |
| 分发方式 | Developer ID 签名并经 Apple 公证的 `.pkg` 安装包 |
| 开发主干 | `main` |

## 为什么做 KnowType

KnowType 把“把我打错的内容变准确”和“顺着我确认的内容继续写”分开处理。

```text
原始输入 -> 纠错 -> 锁定前缀 -> 延续 -> 上屏
```

例子：

```text
原始输入：       wo jue de zhege fagnan
锁定前缀：       我觉得这个方案
延续候选：       还有进一步优化空间
Tab 上屏：       我觉得这个方案还有进一步优化空间
```

这里 AI 延续只负责 `还有进一步优化空间`，不能把已经锁定的前缀改写成
另一句话。

## 功能

- 中文输入优先：生产 IMK 热路径使用内置 `librime` 负责同步拼音转换、
  Space 上屏、数字选词和翻页。
- 本地候选学习：最近选择过的前缀仅在当前会话内存中保留，并经脱敏汇总后用于本地词法上下文，不落盘也不将原始记录发送给 provider。
- 前缀锁定的 AI 推荐：第一候选固定为 Rime 转换，第二候选固定为 AI 推荐；
  已锁定前缀永不改写。
- macOS 输入法流程：marked text、候选选择、翻页、标点处理，以及紧凑、
  原生风格并能覆盖 Spotlight/search 浮层的 AppKit 候选窗。
- 多 provider 兼容：OpenAI-compatible chat、OpenAI Responses、
  Anthropic Messages、Gemini native、Ollama native 和 custom HTTP 都归一化到
  同一套 provider 接口。
- 隐私保护：纠错会保护 URL、邮箱、路径、命令、代码片段和受保护 app
  场景不被改写；实时 AI 只在 raw input 或已确认前缀疑似 secret 时硬禁用。
- Rime 方案与词库：通过 `scripts/prepare-rime-artifacts.sh` 获取固定版本的
  `rime-prelude` 与 `rime-pinyin-simp`；早期内置 seed 词库与
  `knowtype-lexicon-tool` 已退役。

## 当前状态

KnowType 包含 Swift 6 核心包、单元测试、内置 `librime` 与输入源辅助工具的
Universal 2（`arm64` + `x86_64`）InputMethodKit 应用包、进程内 SwiftUI
设置窗口（`KnowType 设置...`）、事务式 provider profile 存储、Keychain API key
存储，以及自动化签名与 Apple 公证 `.pkg` 发布流水线。

GitHub Releases 默认发布经 Developer ID 签名和 Apple 公证的 Universal 2 安装包
`KnowType-vX.Y.Z-macos.pkg`（安装到 `/Library/Input Methods/KnowType.app`），
以及校验文件 `KnowType-vX.Y.Z-macos.pkg.sha256`、已装订公证票据的应用归档
`KnowType-vX.Y.Z-macos-app.zip`（含 `.sha256`）和旁路清单
`release-manifest-pkg.json`、`release-manifest-zip.json`。

当前不包含自动更新程序或 Mac App Store 分发。

## 安装方式

### 标准 macOS 安装包（推荐）

1. 从 GitHub Releases 下载 `KnowType-vX.Y.Z-macos.pkg`（可选同时下载
   `KnowType-vX.Y.Z-macos.pkg.sha256`）。
2. 校验下载文件完整性（可选）：

```bash
cd ~/Downloads
shasum -a 256 -c KnowType-vX.Y.Z-macos.pkg.sha256
```

3. 双击打开 `KnowType-vX.Y.Z-macos.pkg` 并按 macOS 安装器提示完成安装。
   KnowType 会固定安装到 `/Library/Input Methods/KnowType.app`（禁止重定位），
   自动迁移清理旧版用户目录 `~/Library/Input Methods/KnowType.app`，并通过官方
   Carbon TIS API 完成输入源注册与启用。
4. 若输入法尚未启用，打开 **系统设置 > 键盘 > 输入源** 添加 **知键 / KnowType**，
   再从系统输入法菜单选择使用。
5. 从输入法菜单点击 **KnowType 设置...**，即可一站式配置 AI Provider、查看运行状态
   与可选“辅助功能”权限状态、打开编辑 `ENV.md` / `CORRECTION.md`，以及重建或清空
   已采纳 AI 学习记录。

如需卸载系统级或本地开发版（所有位于 `~/Library/Application Support/KnowType/` 的
用户数据与钥匙串密钥都会完整保留）：

```bash
./scripts/uninstall-inputmethod.sh
```

或手动移除 `/Library/Input Methods/KnowType.app` 并清理安装器收据：

```bash
sudo rm -rf "/Library/Input Methods/KnowType.app"
sudo pkgutil --forget com.knowtype.inputmethod.KnowType.pkg
```

## 快速开始

要求：

- macOS 13 或更新版本
- Swift 6 工具链（`swift-tools-version: 6.0`，支持 Xcode 16+ / Swift 6.2）

构建和测试：

```bash
swift build
swift test
```

## 本地开发安装

构建并安装本地开发 bundle 到 `~/Library/Input Methods`：

```bash
./scripts/prepare-rime-artifacts.sh
./scripts/build-inputmethod-bundle.sh --configuration release
./scripts/install-inputmethod.sh
./scripts/diagnose-inputmethod.sh
```

如需在本地构建 Universal 2（`arm64` + `x86_64`）bundle，可传入 `--universal`；
如需在本地构建未签名 `.pkg` 进行冒烟验证，可运行
`./scripts/package-pkg.sh --version X.Y.Z --skip-sign`。

本地安装脚本会刷新传统 InputMethodKit app 注册，清理过期的 `.Mode`
开发状态，从已安装 app 上下文注册并启用 KnowType parent input method 与可见 `.Hans` 输入模式，并修复 history 但不会把 KnowType 移到当前保留输入源之前；默认安装不改 selected preference，不会启动已安装的输入法 host，不会自动选择 KnowType，也不会在安装阶段初始化
Rime 用户数据。即使 macOS 在刷新 TIS 或 LaunchServices 状态时预热启动 host，controller 冷启动
也会把 Rime session、provider profile、AI learning/profile 文件、`ENV.md` 和 `CORRECTION.md`
延迟到真实输入、AI 请求或显式维护动作时才初始化。推荐用
`./scripts/install-inputmethod.sh --configuration release` 做本地打字测试，不要直接注册
`dist/KnowType.app`。安装脚本会把 source bundle 复制到
`~/Library/Input Methods/KnowType.app`，清理 source、临时解包和 backup 路径上的 stale
LaunchServices 记录，并且只注册这个 canonical installed target。替换前，安装脚本会先
switch-away，disable 既有 KnowType 输入源行，重启 text-input menu agents，并对仍在运行的
`KnowTypeInputMethodApp` 发送 `TERM`。如果 host 仍不退出，请手动退出，或在本地开发时显式传
`--force-stop-host`。KnowType 使用成熟 macOS IMK 形态：
`com.knowtype.inputmethod.KnowType` 是不可直接选择的 parent input method，
`com.knowtype.inputmethod.KnowType.Hans` 是唯一用户可选的可见输入模式；旧 `.Mode`
记录以及 parent-only selected/history 行只作为历史缓存清理对象。System Settings
和右上角输入法菜单里应只显示一个用户可选的 `知键`。

`scripts/install-inputmethod.sh` 默认使用 release 构建，方便本地打字测试覆盖优化后的热路径。
Rime runtime 文件会打包在 `KnowType.app` 中；如果文件缺失或加载失败，KnowType 会保留
raw 输入可用并报告 degraded conversion state，而不是回退到已经退役的自研转换器。

覆盖安装会先在 `~/Library/Application Support/KnowType/Backups/` 创建 best-effort 的
app 级回滚备份（`KnowType.app.zip` 与精简 `manifest.json`），并把当前安装来源、版本、build、
commit/tag 和备份 id 写入 `~/Library/Application Support/KnowType/install-state.json`。
备份仅包含 `KnowType.app`，不会复制、回滚或改写 Rime userdb、provider 配置、Keychain secret 或
AI 上下文文档。若现有已安装的 `KnowType.app` 签名损坏，备份会打印警告
并跳过，不会阻断重装或卸载恢复。回滚会在原子替换前验证 `codesign --verify --deep --strict`
及 manifest 中的版本/build 元数据。

KnowType 的专属设置入口对齐 McBopomofo、OpenVanilla 这类原生 IMK 输入法：先在
macOS 输入法菜单中选中 KnowType，然后点击 `KnowType 设置...`。它会打开简体中文的
macOS 原生 sidebar 和 grouped settings 页面；默认首页是面向普通用户的“概览”，用于
查看输入法、AI 续写、Rime 用户数据与隐私状态；AI 续写页直接提供核心服务配置（协议、Base URL、
模型、API Key、删除配置、显式清除 API Key、只读连接测试与配置损坏恢复），超时、
自定义请求头和 Custom HTTP 模板位于可折叠的“高级参数”中；“输入体验”页展示可选的
“辅助功能（可选）”权限状态（附带跳转系统设置按钮），其“恢复默认设置”仅重置标点与
全半角偏好，不会改动 AI 续写或候选窗设置；“隐私与数据”页内置自包含操作入口，可直接
打开编辑 `ENV.md` / `CORRECTION.md`、重建学习摘要或清空已采纳学习与反馈记录；日志
与诊断信息集中在“高级”故障排查页。
KnowType 不安装独立 Settings app 或系统设置 PreferencePane（`KnowTypeDemo`、
`KnowTypeSettingsApp` 与 `KnowTypePreferencePane` 均已退役；安装与卸载脚本仅在
确认非 symlink 且 bundle ID 为 `com.knowtype.preferencepane` 后安全清理旧版残留
`KnowType.prefPane`）。

首次安装或 mode id 迁移后，macOS 仍可能要求通过系统设置完成第三方输入源授权。
打开“系统设置 > 键盘 > 输入源”，移除过期的 KnowType/知键条目，重新添加
`知键` / `KnowType`，如果系统弹出允许提示则点击允许。如果菜单仍显示旧条目，注销再登录以清理
Text Input Source 缓存。这个边界与成熟 IMK 输入法一致：安装流程使用 TIS 注册和启用，
受保护的第三方输入源授权行由系统设置写入。

安装后先激活目标 app，再从 macOS 输入法菜单选择 KnowType；也可以在目标 app 激活时运行：

```bash
./scripts/select-inputmethod.sh --require-selected
```

手动验收必须看真实 macOS 输入法菜单：右上角应有 `K` 图标，菜单里应有 `知键` /
`KnowType` 条目。只看 helper selection 成功还不够。

移除本地 bundle：

```bash
./scripts/uninstall-inputmethod.sh
```

列出或恢复本地回滚点：

```bash
./scripts/rollback-inputmethod.sh --list
./scripts/rollback-inputmethod.sh --latest
```

回滚会保留 profile 内容和 Keychain secret。若目标备份早于 provider storage
generation 2，当前 app 会先把最新 profile 元数据无损转换为旧版可读的数字 schema，
再发布旧 app；无法证明转换安全时会直接拒绝回滚。

本地 IME 行为仍需要在真实 host app 中打字验证。

GitHub Releases 发布的已装订公证票据应用归档 zip 也可通过脚本安装到
`~/Library/Input Methods` 用于本地开发调试：

```bash
./scripts/install-inputmethod.sh --from-release-zip ~/Downloads/KnowType-vX.Y.Z-macos-app.zip
```

## 配置

所有属于用户的 KnowType 数据统一存放在单个 Application Support 目录下（API Key
单独存放在 macOS 钥匙串中）：

```text
~/Library/Application Support/KnowType/
  providers.v2.json              事务式 Provider 配置元数据（0600）
  Rime/                          原生 librime 用户词库与运行状态
  AI/
    ENV.md                       本地上下文记忆与 User Notes
    CORRECTION.md                用户可编辑的 AI 纠偏说明
    LEXICAL_PROFILE.md           本地 top-K 词汇画像镜像
    lexical-profile.json         规范化本地词汇画像
    accepted-ai-learning.jsonl   有界已采纳 AI 学习滑窗
    accepted-ai-feedback.jsonl   有界采纳后编辑反馈滑窗
    events/                      待处理与已归档的 Context Digest 批次
  Backups/                       本地开发覆盖安装的回滚归档
  install-state.json             本地开发安装状态元数据
```

Provider profile 以 `0600` 权限的 JSON 元数据保存，API key 单独保存在 macOS
钥匙串的稳定按配置命名账户中（`knowtype.provider.<profileID>.apiKey`，并向后兼容
读取旧版凭据引用）。Profile 文件使用带 revision 的事务格式，多个设置窗口不会静默覆盖
彼此的修改。Base URL 可以保留运行时兼容所需的 query，但不能包含 userinfo 或 fragment；
诊断输出会移除 userinfo、query 和 fragment。
运行中的输入法 host 会观察已提交的 profile revision。下一次满足条件的推荐或
context digest 会直接使用新 provider，无需重启 host。配置变更会主动取消旧的
in-flight 任务并用 generation fence 丢弃过期结果；若已经开始的 transport 拒绝取消，
会在对应 lane 上保持租约直到其实际结束。caller-visible hard timeout 会立即返回；
普通按键热路径不会轮询 provider 文件。运行时 profile 加载严格保持只读（退役默认
model 迁移仅在内存中生效；设置页加载或显式保存时会执行带 revision 的持久迁移）。

```text
~/Library/Application Support/KnowType/providers.v2.json
```

全新安装只写入 `providers.v2.json`，不再在旧路径生成伪 `providers.json` tombstone；
删除 `providers.v2.json` 即可干净重置配置。若存在旧版 v1 `providers.json`，首次升级
或保存会先把原始内容备份到 `providers.legacy.json`（`0600`）并单向迁移到
`providers.v2.json`。若配置文件损坏无法加载，AI 设置页提供“重新加载配置”与“备份并恢复
默认配置”（将损坏文件备份为 `.corrupt.<时间戳>.bak`）两个显式恢复入口。

Rime 用户数据目录（由原生 `librime` 管理；第三方大词库数据不会提交到本仓库）：

```text
~/Library/Application Support/KnowType/Rime
```

当 `providers.v2.json` 处于未初始化空状态（`isUninitializedEmpty`，即缺失或 `revision == 0 && profiles.isEmpty`）时，KnowType 会使用本地 OpenAI-compatible
默认 profile：`http://127.0.0.1:8317/v1`，不内置 API key。远程
OpenAI-compatible profile 必须显式填写 model ID；本地 OpenAI-compatible
profile 可以留空 model，并通过 `/v1/models` 发现。

新建 Anthropic 和 Gemini profile 分别使用 `claude-haiku-4-5-20251001` 与
`gemini-3.5-flash`。已有 profile 只有在 model 精确等于退役模板 ID、且 endpoint
仍是对应官方 API 时才会按 revision 一次性更新；自定义代理 endpoint 保留原 model。
Custom HTTP body placeholder 只对原始模板扫描一次，因此用户输入中的 placeholder
字面量不会被二次替换；未知或未闭合的 `{{...}}` 会在发请求前报模板无效。

以版本路径段结尾的 Base URL（如火山方舟 `/api/v3`、`/api/plan/v3` 或 `/api/paas/v4`）
会自动识别为已含版本号，不再重复拼接 `/v1/`；而像火山方舟 Anthropic 协议的
`/api/plan` 等非版本路径仍会正常拼接 `/v1/messages`。直连火山方舟 / BytePlus ModelArk
域名（`ark.*.volces.com`、`ark.*.volcengine.com`、`ark.*.bytepluses.com`）时，
OpenAI Chat、OpenAI Responses 与 Anthropic Messages 适配器默认发送
`thinking: { type: "disabled" }` 以降低实时续写延迟；若特定模型不支持关闭思考，
会自动回退并在当前会话缓存该能力结果。

AI 上下文文件位于 `~/Library/Application Support/KnowType/AI/`（若旧路径
`~/.knowtype/` 存在 `ENV.md` 或 `CORRECTION.md` 且新目标尚未创建，会在首次加载时自动执行
一次性无损复制）。`ENV.md` 保存 AI 推荐槽使用的本地上下文
记忆，`CORRECTION.md` 保存用户可编辑的 AI 纠错说明，`LEXICAL_PROFILE.md`
是由 Rime userdb 词频、KnowType 近期提交、选择历史，以及用户明确接受过的
AI 推荐摘要合成的本地 top-K 词汇画像镜像。`ENV.md` 与 `CORRECTION.md` 在
用户笔记超过 4 KiB UTF-8 预算时采用 fail-open 策略，在内存中按合法 UTF-8
scalar 边界平滑截断而不会禁用 AI，并通过文件 `stat` 元数据缓存读取结果，
读取时不再反复修改文件权限。用户接受 AI 推荐后立即发生、且光标范围可验证的
编辑会单独汇总为本地 AI feedback；普通 Backspace 不会自动当成负反馈。
Accepted-AI 与 feedback 历史均以最近 500 条记录的滑窗保存在本机，按需懒加载
（不阻塞 IMK 启动）、提供无锁 `stat` 缓存读取，且在遇到损坏的 JSONL 行时
fail-open：跳过无法解码的行、记录不含原文的告警计数，并在后续压缩或 `rebuild`
时自动清理自愈。
Learning 和 feedback 历史只保存在本机 Application Support，不会直接注入
provider 请求；canonical lexical profile JSON 位于
`~/Library/Application Support/KnowType/AI/`，传统输入引擎不依赖这些文件。
可以用 `./scripts/accepted-learning.sh status`、`rebuild` 或 `clear --yes`
（支持 `--app-support-dir PATH` 与 `KNOWTYPE_APP_SUPPORT_DIR`）
查看、重建或删除 accepted-AI learning/feedback 数据。`rebuild` 会跳过损坏的
JSONL 行、重写有效滑窗记录、清理过期的派生词汇画像缓存（`lexical-profile.json` 与
`LEXICAL_PROFILE.md`）并输出跳过计数告警；显式确认的 `clear --yes` 会
删除 accepted-AI learning 与 feedback 文件，并一并移除派生的词汇画像缓存
（`lexical-profile.json` 与 `LEXICAL_PROFILE.md`，后续打字会按 Rime userdb
自动重建），确保历史或已淘汰的 accepted-AI 提交不会残留，且不会删除
Rime、provider、Keychain、ENV 或 CORRECTION 数据。
已提交的 Context Digest 事件会先以 JSONL 保存在本机
`~/Library/Application Support/KnowType/AI/events/`。事件文本字段最多保留 2048 个 Unicode scalar；raw input
或 locked prefix 超过 4 KiB UTF-8 时跳过 AI 且不做语义截断。pending 最多保留
500 条或 1 MiB，溢出后丢弃最旧的派生事件。每次 provider digest 最多处理
最旧的 50 条或 48 KiB。生产环境只有在 pending 达到 50 条或最旧 pending 已满
24 小时时才处理；成功 digest 最多每 6 小时一次，滚动 24 小时最多 4 次。调度状态
（`ENV.digest-schedule.json`）跨重启 best-effort 持久化，若文件损坏或存在
未来时间戳则自动 fail-open（输出 `context_schedule_reset` 诊断并重置，不阻塞
事件记录）。`ENV.md` 仅更新受管的 generated 区块并保留 `User Notes`，用户手改
标题或标记时读取路径会平滑提取可用内容并在下次 digest 写入时自动规范化；非法
digest candidate 会在写入和归档前被拒绝。已处理的事件批次会移入
`events/processed/`，该目录的保留目标为 7 天、100 个文件和 10 MiB。每次成功的
本地归档后都会执行 best-effort 清理并保护本次归档；启动和安装时不会清理或写入
历史数据。Recommendation 与 digest 使用各自的逻辑/HTTP 预算，并在共享的 privacy-safe
provider identity gate 上按 `.interactive` / `.background` 分 lane 隔离 single-flight
与普通重试冷却，后台长上下文 digest 不会以 busy 阻塞实时打字推荐；429 限流与
401/403 鉴权冷却仍在同一 provider identity 上跨 lane 共享。有效的标准 `Retry-After`
header 优先于受限结构化 JSON 错误体中的数字恢复字段，提示范围统一收敛在 1 秒到
30 分钟；无提示 429 按 15s、30s、60s、180s、300s（5 分钟上限）退避，并在冷却自然过期后
重置。超时/5xx/传输类可重试错误需连续失败 3 次才触发 15s 到 180s 的分 lane 冷却；
模型输出解析失败仅记录诊断、永不触发全局冷却；鉴权错误连续失败 2 次后触发 60s 共享冷却
并在配置变更时立即清除。原始错误体不会进入日志或诊断。Digest 成功预算不限制
realtime recommendation。本地 gate 缓存文件（`provider-request-gate.json`）采用
best-effort fail-open 策略：文件损坏或不可读时仅输出隐私安全的重置诊断
（`provider_gate_persistence_reset`）并清理损坏缓存后继续正常工作，不再永久锁死 AI。
Context 和 gate 诊断仅包含计数、时长和缩短后的哈希，不包含输入原文、notes、candidate、
provider 输出、配置或 Key。
实时 AI 推荐使用任务专属的后缀生成 prompt，runtime 超时为 10 秒；可用时
优先使用 provider 级结构化 JSON Schema 输出，并通过 macOS unified logging
输出不含原文的子状态诊断。Rime 正在 composition 时，当前页候选不会发送给
实时 AI 请求；未选择的候选不会被当成 locked prefix。还没有 locked prefix 时，
AI 会基于 raw input、上下文文档和持久 `LEXICAL_PROFILE.md` 返回可直接上屏的
完整推荐，而不是拼到第一候选后的后缀。
日志可以区分 schema 降级、结构化解析失败、prefix-lock sanitizer 拒绝、
prefix 太短等原因。查看命令：
`log stream --predicate 'subsystem == "com.knowtype.inputmethod.KnowType" && category == "ai"' --style compact`。

## 调试诊断

Debug 输出默认关闭。开启后，诊断只使用隐私安全的 key/value 字段：id、长度、
revision、generation、reason、耗时、bundle id、write mode、anchor source
以及 handled/pass-through 状态。日志不会记录 raw input、preedit、候选文本、
上屏文本、prompt、provider 输出、context body 或 API key。

使用 `KNOWTYPE_PERF_DEBUG=1` 可以打开关键性能链路，也可以按问题组合更窄的开关，
例如 `KNOWTYPE_AI_DEBUG=1`、`KNOWTYPE_PANEL_DEBUG=1`、
`KNOWTYPE_TURN_DEBUG=1`、`KNOWTYPE_CLIENT_WRITE_DEBUG=1` 和
`KNOWTYPE_ANCHOR_DEBUG=1`。

```bash
launchctl setenv KNOWTYPE_PERF_DEBUG 1
log stream --predicate 'subsystem == "com.knowtype.inputmethod.KnowType"' --style compact
```

排查 AI 请求取消和 token 消耗时，可以用
`python3 scripts/summarize-ai-debug-log.py /tmp/knowtype-ai-debug.log`
汇总已捕获日志。

验收结束后清理调试变量：

```bash
launchctl unsetenv KNOWTYPE_PERF_DEBUG
launchctl unsetenv KNOWTYPE_AI_DEBUG
launchctl unsetenv KNOWTYPE_PANEL_DEBUG
launchctl unsetenv KNOWTYPE_TURN_DEBUG
launchctl unsetenv KNOWTYPE_CLIENT_WRITE_DEBUG
launchctl unsetenv KNOWTYPE_ANCHOR_DEBUG
```

## 输入行为

| 快捷键 | 行为 |
|---|---|
| `Space` | composition 活跃时提交 Rime 当前高亮候选；没有 active composition 时输入普通空格，全角模式下输入 U+3000。 |
| `1...9` | 原生 Rime composition 活跃时选择当前页候选，即使自绘候选窗暂时隐藏；没有 active composition 时按字符宽度输入半角或全角数字。 |
| 方向键、`PageUp` / `PageDown`、`-` / `=`、`,` / `.` | 在当前 Rime 页内移动选择；到候选列表边界且还有上一页或下一页时翻页；不能翻页时回退到普通标点提交路径。当前页首项按左/上会到上一页最后一项。 |
| `Return` / `Enter` | 提交原始 composition。 |
| `Tab` | 第二候选位的 AI 推荐 ready 时提交 AI 推荐；pending 或 unavailable 时保持 composition。 |
| `0` | 有纠错候选可见时提交原始 composition；没有 active composition 时输入 `0`，或在兼容宿主中直通给宿主。 |
| 普通标点 | composition 活跃时先交给 Rime schema 处理；Rime 不处理时只生成最终 direct 输出或有序符号候选。空闲半角 ASCII 由宿主兼容 writer 决定由 KnowType 插入还是交还宿主；直通时不会打开符号 session。 |
| `/` 等多义符号 | 中文标点模式下打开符号 composition。inline 宿主以 marked text 预览当前符号；commit-only 宿主保留 placeholder，并在候选窗顶部显示同一预览。`Space`、Return、当前页有效数字或鼠标选择提交；`Escape`、Backspace 取消；再次按相同 trigger 会移动到下一候选。候选活动期间方向键和翻页命令均被消费，包括首尾边界；其他 printable 输入会先提交当前符号，再正常处理一次原按键。 |
| Command/Control 宿主快捷键 | 在把快捷键交给当前宿主前，提交活跃文字 composition 的原始文本（或取消已打开的符号 composition）；功能键等无害忽略按键会保留活跃 composition 不被清空。 |
| `Option + .` | 中文输入模式下手动切换中文/英文标点，覆盖持续到下一次中英切换；ASCII 模式下保持英文标点并仅重显状态。 |
| `Option + /` | 切换进程级中文/ASCII 输入模式，同时恢复中文/英文标点联动；所有 App 共享。 |
| `Shift + Space` | 切换进程级半角/全角字符，不改变中英输入或标点模式。全角会转换 ASCII `!` 到 `~` 及普通空格，不转换控制字符、Tab 或换行。 |
| `Option + 1` | 显式提交 ready AI 推荐。 |
| `Option + 2...9` | legacy continuation 行存在时提交对应延续。 |

中英输入、标点语言和字符宽度仍是三层状态，但中英输入与标点采用可预测的全局
联动：中文输入默认中文标点，ASCII 输入始终英文标点，`Option + /` 每次切换都会
恢复联动。中文阶段可用 `Option + .` 临时改成英文标点，该手动覆盖到下一次中英
切换时失效；全半角始终独立。当前输入法 host 运行期间所有 App 共享状态，host
重启后重新从“中文 + 中文标点 + 已保存全局宽度”开始。原生 Rime session 创建及
进程模式 generation 变化时会同步 `ascii_mode`、`ascii_punct` 和 `full_shape`。紧邻 ASCII 数字后的 `.`
固定输出半角点，适配小数和编号，即使当前为中文标点或全角；逗号、选区和未知
光标上下文仍走普通标点规则。中文引号会读取光标前字符：空白或开标点输出开引号，
文本、数字或闭标点输出闭引号；上下文未知时才使用 session 内交替。外部删除、
焦点或选区变化、模式 generation 变化都会重置该 fallback。模式切换后会短暂显示
类似 `中 · 中文标点 · 半角` 的状态行。

宿主兼容策略优先保证不吞普通输入。标准 AppKit 风格文本框、浏览器、编辑器、
IDE、Electron shell 和未知客户端默认都使用 inline attributed marked text，
因此 raw preedit 会显示在当前宿主输入框内。宿主身份不再改变全局中英或标点
状态。KnowType 只向 InputMethodKit 注册 key-down 事件，以保留 IMK 的默认行为：
用户点击 marked range 外部时提交 active composition。快捷键修饰键仍从 key-down
flags 读取。InputMethodKit responder 导航命令只在符号候选活动时单独处理，避免
同一次方向键继续移动宿主光标或选区。文字 composition 会在符号 session 打开前先
完整提交；取消符号不会恢复或删除已经提交的文字。显式 commit 会确认当前符号；
点击外部或 deactivate 只有在焦点与宿主身份（host identity 与 bundle）仍与
session 打开时一致时才确认，宿主上下文变化或缺失时会取消且不写入。reset、
close、宿主快捷键和输入模式变化也会取消。符号 session 不启动 AI、Rime 学习或 Provider context。inline
宿主以 marked text 显示当前符号；终端类或 override commit-only 宿主保留 U+3000
carrier，并在候选窗 preedit 行显示同一当前符号。选择变化会同步更新预览，首尾
边界未移动时不会重复改写 mark。已打开的符号 session 在偏好刷新后仍沿用创建时
的分页大小，保证候选窗分页与数字选择一致。焦点生命周期会先同步共享输入模式，模式已变化时取消
旧符号而不提交；兼容直通的标点会在读取文档上下文或改变引号状态前交还宿主。
因此 Terminal、iTerm、MacVim 和 Emacs 风格宿主也默认进入中文模式；
它们的中文 composition 使用带 marked attributes 的全角空格 attributed marked-text placeholder 稳住宿主
composition 和候选窗 anchor；真实 raw/preedit 会显示在 KnowType 候选窗候选行
上方，符号 composition 也在同一位置显示当前符号，确认时再通过 `insertText`
上屏。切到 ASCII 后，空闲半角 printable 输入会直通
当前宿主；全角 printable 输入由 KnowType 转换后插入。仍可用 UserDefaults override 将任意
bundle 强制回 `commitOnlyComposition`，用于处理真实不兼容 inline marked text 的宿主。

候选窗显示 Rime 前缀候选、符号候选、固定 AI 推荐状态行、模式状态行、
终端/override commit-only placeholder 宿主中的真实 preedit，以及没有建议时的 raw input。preedit 行没有
快捷键、不可选、不能提交；inline 宿主不会额外显示这一行，避免和宿主输入框里的
preedit 重复。它是紧凑的 AppKit 自绘 panel，使用 macOS 材质、系统高亮色、鼠标
hover/click 选择、一次 trackpad 手势最多翻一页，并支持 VoiceOver press 提交启用的
候选行；禁用状态行只读、不能提交。配置 provider 后，
KnowType 会先发布 Rime 前缀候选，再异步更新 provider-backed AI 推荐。Provider
失败时，不会把固定本地 fallback 文本伪装成 AI 输出。

候选窗第一项固定为 Rime 转换推荐，第二项固定为 AI 推荐状态。Provider 返回后
只更新第二项，不重排 Rime 候选列表。Ready AI 使用 Tab 或显式 Option+数字，不占用
普通数字选词。Pending、unavailable 或 ineligible AI 状态会显示为更弱的状态行，
没有数字快捷键，也不会响应点击提交。

## 隐私

Level 0 纠错保护用于避免把本应原样提交的文本改写，例如 URL、路径、命令、
代码片段和受保护 app 场景。

纠错保护输入包括：

- URL、`www.` 地址、显式路径/端口地址以及已知裸域名（如 `github.com`、
  `openai.com`、`go.dev`、`nic.bar`）。未知裸点分词以及代码前缀短 TLD token
  （如 `Mr.Smith`、`ok.thanks`、`v1.beta`、`account.id`、`user.io`、`data.ai`、
  `config.dev`、`item.to`、`foo.bar`、`self.coordinator`）不归类为 URL；点分调用仍按代码保护。显式 scheme、`www.`、路径和端口优先按 URL 处理。这是词法规则，不做 DNS 验证；内部 `camelCase`/`snake_case` token 保护不变。
- 邮箱格式输入
- 多段绝对路径、带扩展名/隐藏文件绝对路径、`~/` 路径和相对路径（`./`、`../`）；`/help`、`/今天` 等单段斜杠命令不会误判为文件路径
- `swift test`、`git status` 等命令类输入
- 包含大括号、`=>`、代码形态分号或函数/方法调用（如 `console.log("x")`）的代码片段；英文句中自然分号（如 `I agree; however, we should wait`）不触发代码保护
- 通过 bundle identifier 识别的 Terminal、iTerm 和 Xcode 会话

实时 AI 推荐使用更窄的云端隐私门禁：只有 raw input 或已确认前缀疑似包含
API key、Bearer token、JWT、私钥、明确凭据赋值或凭据 query 参数时才显示
`AI 已禁用`（`max_token: 4096` 等用量参数、`password: required` / `token: 数量太多`
等自然语言或 schema 文案以及普通 `?key=...` 参数不会误触发）。
Accepted AI learning 与本地词汇画像同样只拦截 secret-like 及独立 URL/路径/邮箱内容：
疑似 credential 的文本不会被记录，普通英文词、技术 token（`Swift`、`FastAPI`、
`macOS`、`KnowType`、`JSON`、`camelCase`、`snake_case`）和开发者句段可以正常保留在本地摘要中用于后续推荐。AI feedback learning 同样只拦截 secret-like 内容，并且只记录可验证的 post-accept edit。

`API`、`JSON`、`FastAPI`、`iOS`、`macOS`、`InputMethodKit`、
`snake_case`、`camelCase` 等技术 token 会被保留或规范化。

## 开发

仓库结构：

```text
Sources/KnowTypeCore/           产品模型、保护规则、纠错、延续
Sources/KnowTypeDesignSystem/   共享设计 Token 与 CandidatePanelTheme（桥接 AppKit / SwiftUI）
Sources/KnowTypeProviders/      Provider profile、运行时加载、adapter
Sources/KnowTypeAI/             AI 推荐、上下文记忆、纠错说明
Sources/KnowTypeInputMethod/    IMK controller、会话动作、模块化 AppKit 候选窗（UI/）
Sources/KnowTypeInputMethodApp/ 本地 macOS 输入法 app 入口
Sources/KnowTypeSettingsUI/     共享 SwiftUI 设置 UI 与可复用基础组件（Components/）
Tests/                          单元测试
Resources/                      macOS bundle 资源
```

分支流程：

- `main`：唯一持续开发主干分支（`dev` 已退役）
- 主题分支：`feat/<desc>`（或 `feature/<desc>`）、`fix/<desc>`、`docs/<desc>`、
  `refactor/<desc>`、`test/<desc>`、`chore/<desc>`
- `release/vX.Y.Z`：永久只读发布归档分支，直接从最新 `main` 切出（推送新的
  `release/vX.Y.Z` 分支会触发 `.github/workflows/release.yml` 校验、构建、打包，
  自动打不可变 annotated tag `vX.Y.Z` 并发布 GitHub Release；已发布的 release 分支与
  tag 永不删除或改写，修复问题统一发新版本）

使用 Conventional Commits，主题 PR 直接提向 `main`（必过 `macos-latest` 上的
`Swift build and test` CI，采用 squash 或 rebase 合入）。代码变更运行
`swift test`；输入法热路径变更还要运行 `./scripts/perf-input-hotpath.sh`。文档-only
变更至少运行 `git diff --check`。

### 发布流水线 Secrets

`.github/workflows/release.yml` 自动化 Developer ID 签名与 Apple 公证需要在仓库
GitHub Actions Secrets 中配置以下凭据：

| Secret | 用途 |
|---|---|
| `MACOS_DEV_ID_APP_P12_BASE64` | Base64 编码的 `Developer ID Application` 证书与私钥 `.p12` |
| `MACOS_DEV_ID_APP_P12_PASSWORD` | `Developer ID Application` `.p12` 密码 |
| `MACOS_DEV_ID_INSTALLER_P12_BASE64` | Base64 编码的 `Developer ID Installer` 证书与私钥 `.p12` |
| `MACOS_DEV_ID_INSTALLER_P12_PASSWORD` | `Developer ID Installer` `.p12` 密码 |
| `APPLE_TEAM_ID` | 10 位 Apple Developer Team ID |
| `APPLE_NOTARY_KEY_P8_BASE64` | *（推荐鉴权）* Base64 编码的 App Store Connect API `.p8` 私钥 |
| `APPLE_NOTARY_KEY_ID` | *（推荐鉴权）* App Store Connect API Key ID |
| `APPLE_NOTARY_ISSUER_ID` | *（推荐鉴权）* App Store Connect API Issuer ID |
| `APPLE_ID` | *（备选鉴权）* 未配置 API Key 时使用的 Apple ID 邮箱 |
| `APPLE_APP_SPECIFIC_PASSWORD` | *（备选鉴权）* 与 `APPLE_ID` 配套的 App 专用密码 |

## Roadmap / Non-Goals

当前 non-goals：

- 自动更新或 Mac App Store 分发
- 不依赖授权本地词库就宣称完整真实世界拼音覆盖
- 对所有 macOS host app 做通用兼容性承诺
- 把本地 fallback 延续伪装成配置 provider 的输出
- 改写锁定前缀

## License

基于 [MIT License](LICENSE) 开源。
