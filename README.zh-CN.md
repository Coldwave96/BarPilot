<div align="center">

<img src="assets/icon_source.png" width="96" alt="BarPilot 图标" />

# BarPilot

**采用终端 / CLI 美学的 macOS Touch Bar 效率工具：内置 6 款原创像素电子宠物、自带 Key 的流式 AI 动作，以及统一的 AI Coding Agent 状态钩子。**

[English](README.md) | **简体中文**

<p>
  <img src="https://img.shields.io/badge/macOS-12%2B-0D1117?style=flat-square&logo=apple&logoColor=white" alt="macOS 12+" />
  <img src="https://img.shields.io/badge/arch-arm64%20%7C%20x86__64-3FB950?style=flat-square" alt="Universal arm64 | x86_64" />
  <img src="https://img.shields.io/badge/Swift-AppKit%20%7C%20SwiftUI-D29922?style=flat-square&logo=swift&logoColor=white" alt="Swift AppKit SwiftUI" />
  <img src="https://img.shields.io/github/v/release/Coldwave96/BarPilot?style=flat-square&color=58A6FF&label=release" alt="GitHub Release" />
  <img src="https://img.shields.io/badge/license-MIT-30363D?style=flat-square" alt="MIT License" />
</p>

<img src="docs/images/hero-touchbar-pets.png" width="100%" alt="BarPilot 触控栏默认布局与 6 款原创像素宠物" />

</div>

---

BarPilot 是基于 [Toxblh/MTMR](https://github.com/Toxblh/MTMR)（MIT License）深度二次开发的自用 macOS Touch Bar 工具，整体界面统一采用 **终端 / CLI 美学**（`#0D1117` 深色画布、`#161B22` `1px` 框线面板、`#3FB950` 荧光绿、`#D29922` 琥珀色点缀与等宽字体）。

## 核心特性

### 1. 重新设计的 Touch Bar 布局

- **左侧**：退出触控栏（`×`）、动态漫步电子宠物（`pilotPet`）、免 Key **Open-Meteo** 天气（`weather`，支持指定城市或 6 小时缓存的 IP 粗定位，**无需申请系统定位权限**）。
- **中间**：通用 AI 快捷操作（翻译 / 润色 / 解释代码 / 总结）与按前台应用自动切换的 `matchAppId` 专属动作（VS Code、iTerm2、Terminal）；两类按钮同时可见时，自动插入 `1pt × 16pt` 细竖线分隔符。
- **右侧**：动态 **亮度滑块**（灯泡光芒随亮度实时变化）、联动 **静音键**（`speaker.slash` ↔ `speaker.wave.1~3`）、动态 **音量滑块**（1~3 道波纹随音量缩放）以及一键 **锁屏键**（`lock.fill`）。

### 2. 六款原创 16×16 像素电子宠物（`pilotPet`）

全部使用 CoreGraphics 像素矩阵原生绘制（`interpolationQuality = .none`），帧率严格限制在 `≤ 12 FPS`；在息屏、锁屏、遮挡或离屏时自动停止定时器，保持严格 **`0 FPS`** 省电待机。

| 物种 | ID | 运动方式 | 特点 |
| --- | --- | --- | --- |
| **飞行员猫** | `aviatorCat` | 直立漫步 | 经典护目镜与皮质飞行帽 |
| **像素柴犬** | `shiba` | 四足小跑 | 红领巾四足柴犬 |
| **小企鹅** | `penguin` | 左右摇摆 | 冰蓝围巾与金色喙 |
| **迷你机器人** | `miniBot` | 轻快巡游 | 发光面罩与胸口 LED |
| **锦鲤** | `koi` | **持续游动** | 红白锦鲤摆尾游动，带 `±1.5pt` 水波起伏 |
| **老鹰** | `eagle` | **持续飞翔** | 白头苍鹰扇翅滑翔，带高空弧线起伏 |

- **戳哪儿就去哪儿**：待机时点宠物会冒爱心并轻振，点旁边则会走、游或飞过去。
- **任务切换**：有多个活跃任务时会显示数量。在宠物上左右滑切换任务，点按可返回当前任务对应的应用。
- **收工彩蛋**：每种宠物有自己的成功动画。其他任务完成时边框会短暂亮起，不遮盖正在查看的任务；取消命令不会庆祝。
- **像素小窝**：闲置背景复用天气控件的近期数据，能表现雨雪；没有近期天气时按本地昼夜切换，不额外发送请求。
- **零压力收藏**：第一次摸宠物解锁爱心徽章，第一次成功完成已上报的任务解锁飞行星章。可在菜单栏的 **电子宠物 → 配饰** 里佩戴或取下，不需要喂食或签到。
- **蓝牙音频输出**：打开菜单栏的 **电子宠物 → 显示蓝牙音频输出** 后，当 Mac 的默认输出是蓝牙设备时，闲置的宠物旁会显示耳机标记。无需额外权限或插件，不检测播放状态、电量或佩戴状态。

<div align="center">
  <img src="docs/images/preferences-pets.png" width="88%" alt="BarPilot 电子宠物偏好设置" />
</div>

### 3. BYOK AI 动作与选区锚定终端悬浮窗（`aiAction`）

- **多配置集（Profiles）**：内置 **OpenAI**、**DeepSeek**、**Ollama (Local)** 及自定义 OpenAI 兼容接口模板。
- **Keychain 安全存储**：各 Profile 的 API Key 仅存放在 macOS 钥匙串（`com.coldwave96.BarPilot.ai`），打开设置仅做元数据存在性检查，**绝不频繁弹出密码授权窗**；本地接口（`localhost` / `127.0.0.1`）免 Key 可用。
- **隐私优先输入**：通过 `SensitiveAppGuard` 自动拦截密码管理器；优先以**辅助功能只读方式**读取选中文本与屏幕坐标（绝不模拟 `⌘C`），无选区时回退纯文本剪贴板。
- **智能定位与流式 Markdown**：默认弹出在**选中文字下方**，靠近屏幕边缘自动翻转、剪贴板触发回退至鼠标指针附近，可在设置中通过 3×2 网格切换 6 种弹出位置；支持思考模型 `Thinking…` 状态、终端风等宽 Markdown 渲染、**停止 / 重试 / `Enter` 复制原始 Markdown / `Esc` 关闭**，关闭后自动归还焦点。

<p align="center">
  <img src="docs/images/preferences-ai.png" width="59%" alt="BarPilot AI 配置偏好设置" />
  <img src="docs/images/ai-floating-panel.png" width="38%" alt="BarPilot AI 终端悬浮窗" />
</p>

### 4. 多源 Status Bus 与统一 AI Agent 钩子

BarPilot 在本机监听 Unix Domain Socket（`~/Library/Application Support/BarPilot/barpilot.sock`，权限 `0600`），接收单行 JSON 状态消息，数据完全留在本机不联网。多任务并行时按优先级自动仲裁：

`waiting > error > working > done > idle`

- **内置 `zsh` 钩子**（`barpilot-zsh.zsh`）：自动监听执行超过 5 秒的终端命令，上报 `working` / `done` / `error`。
- **统一 `agent-hook.sh` 适配脚本**：一个脚本同时支持 **Claude Code**（`~/.claude/settings.json`）、**OpenAI Codex CLI**（`~/.codex/hooks.json` 与 `~/.codex/config.toml` 的 `notify`）和 **Antigravity**（`~/.gemini/config/hooks.json` / `.agents/hooks.json`），各自使用独立 `source` 互不覆盖；对于 Antigravity，即便 BarPilot 未启动也会严格输出合法 protojson。
- **一键同步与复制**：在偏好设置或菜单栏点击复制 Hook 时，会自动将脚本同步至 `~/Library/Application Support/BarPilot/hooks/` 并赋予可执行权限。

<div align="center">
  <img src="docs/images/preferences-hooks.png" width="88%" alt="BarPilot Status Bus 与统一 AI Agent 钩子设置" />
</div>

### 5. 精简菜单栏与实时自定编辑器

点击顶部菜单栏护目镜图标即可快速操作：
- **核心入口**：`偏好设置…`（`⌘,`）、`自定触控栏…`（`⌘K`）、`重新加载配置`（`⌘R`）。
- **快捷子菜单**：**电子宠物 ▸**（6 款宠物带像素预览图秒切 + 重置宠物为待机）、**AI 配置 ▸**（即时切换 Profile）、**复制钩子 ▸**（`zsh` / Claude Code / Codex / Antigravity / 测试命令）。
- **常用开关与语言**：开机启动、触觉反馈、隐藏控制条、黑名单切换当前应用、中英文实时切换。

---

## 安装方式

### 方式一：GitHub Releases 下载（Universal 双架构）

前往 [Releases](https://github.com/Coldwave96/BarPilot/releases) 下载 `BarPilot-<version>-universal.dmg`（同时支持 **Apple Silicon `arm64`** 与 **Intel `x86_64`**），拖入 `/Applications` 后，若因自签名提示无法打开，执行一次：

```bash
xattr -dr com.apple.quarantine /Applications/BarPilot.app
```

### 方式二：本地编译安装

环境要求：**macOS 12+**、**Xcode**；建议在钥匙串配置名为 `LocalDevCert` 的本地自签名证书（可让重编译后辅助功能与 Keychain 授权保持稳定）。

```bash
# Release 编译、LocalDevCert 签名校验并安装启动至 /Applications/BarPilot.app
./scripts/install.sh

# Debug 编译并运行（本地开发调试）
./scripts/dev.sh
```

---

## 快速上手

1. **授予辅助功能权限**：首次启动允许辅助功能权限，以便 AI 动作只读获取选中文字与坐标。
2. **配置 AI**：打开 **偏好设置 → `$ ai`**，选择预设模板（OpenAI / DeepSeek / Ollama / 自定义），保存 API Key 至 Keychain 并点击“测试连接”。
3. **接入终端与 AI 工具**：通过 **菜单栏 → 复制钩子 ▸** 或 **偏好设置 → `$ hooks`**：
   - 将 `zsh` 加载命令粘贴进 `~/.zshrc` 并重开终端；
   - 将对应 JSON 块合并进 `~/.claude/settings.json`、`~/.codex/hooks.json` 或 `~/.gemini/config/hooks.json`（`.agents/hooks.json`）。
4. **切换电子宠物**：在 **菜单栏 → 电子宠物 ▸** 中随时切换（推荐试试 **锦鲤** 和 **老鹰**！）。

---

## Status Bus 协议

向 `~/Library/Application Support/BarPilot/barpilot.sock` 发送一行 JSON：

```json
{"state":"working","label":"Building","app":"com.microsoft.VSCode","ttl":120,"source":"ci-build"}
```

| 字段 | 必填 | 说明 |
| --- | --- | --- |
| `state` | 是 | `idle`、`working`、`waiting`、`done` 或 `error` |
| `label` | 否 | 显示在宠物旁的简短状态文字 |
| `app` | 否 | 点击宠物后激活的目标应用 Bundle ID |
| `ttl` | 否 | 过期时间（秒）；`done` 默认 `4s` |
| `source` | 否 | 多源并发仲裁用的独立来源标识 |

仓库 `scripts/` 目录自带便捷命令行工具：

```bash
# 手动推送一条状态
./scripts/bp-notify.sh working "Compiling" "com.googlecode.iterm2" 120 my-build

# 包裹任意命令：执行时上报 working，结束后按退出码上报 done / error
./scripts/bp-wrap.sh xcodebuild test
```

---

## 开发、测试与发布

```bash
# 运行全量单元测试（96 项：宠物、AI 客户端、Keychain、StatusBus、布局、本地化）
xcodebuild test -project BarPilot.xcodeproj -scheme BarPilot -configuration Debug -arch x86_64 -derivedDataPath .build

# 校验内置 SVG 与 SF Symbols 图标目录
python3 -I assets/icons/build-assets.py --check
```

推送版本标签（如 `git tag v0.2.0 && git push origin v0.2.0`）或手动触发 **Release** 工作流后，GitHub Actions 会自动跑完单元测试并发布 **Universal（`arm64` + `x86_64`）** `BarPilot-<version>-universal.dmg`、`BarPilot-<version>-universal.zip` 与 `SHA256SUMS.txt`。

---

## 致谢与协议

MIT License — 基于 [Toxblh/MTMR](https://github.com/Toxblh/MTMR) 开发，完整原始版权与许可声明见 [LICENSE](LICENSE)。
