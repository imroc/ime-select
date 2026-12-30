# ime-select

[English](README.en.md) | **简体中文**

[![Build](https://github.com/imroc/ime-select/actions/workflows/build.yml/badge.svg)](https://github.com/imroc/ime-select/actions/workflows/build.yml)
[![Release](https://github.com/imroc/ime-select/actions/workflows/release.yml/badge.svg)](https://github.com/imroc/ime-select/actions/workflows/release.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

`ime-select` 是一个极简的 macOS 输入法切换命令行工具（单文件 Swift，约 200 行，无第三方依赖）。

它通过 **TSM（Text Services Manager，macOS 负责应用与输入法通信的文本服务框架）消息通道**请「当前键盘焦点所在的 App」自己切换输入源——效果等同于你用鼠标在菜单栏点选输入法：旧输入法能正常收到失活通知并完成输入收尾（例如微信输入法会立刻关闭候选框、把已输入的拼音字母原样上屏），**不弹临时窗口、不强抢焦点、不依赖常驻后台守护进程**。

## 为什么写它？和 macism / im-select 有什么区别？

在日常使用中（尤其是 macOS 26 / 27 上），常见切换工具存在两类痛点：

1. **后台 `TISSelectInputSource` 切换竞态**：直接调系统后台接口切 ABC 这类普通键盘布局时，可能出现菜单栏图标变了、`macism` 查询也显示 ABC，但当前聚焦 App 里打字仍然是中文输入法的情况。
2. **切换中文输入源超时后的抢焦点副作用**：`macism` 4 对中文/日文等 CJKV 输入源会走 TSM，但请求是转发给常驻进程 `macism --serve` 处理的，一旦超时返回 `"fallback"` 会弹出一个极小的 `TemporaryWindow` 并 `activate` 抢焦点再退出。这会导致窗口闪一下，还会触发 Neovim 等编辑器连锁触发 `FocusLost` / `FocusGained` 事件，进一步发出互相打架的输入法切换指令。

`ime-select` 的做法很直接：**不管是 ABC 还是微信输入法，一律走 TSM 通道让焦点 App 自己切**；每次运行都是独立短生命周期进程，发完消息就退出；不弹任何窗口。

> **名字别混淆**：GitHub 上还有一个更早的开源项目 [`daipeihust/im-select`](https://github.com/daipeihust/im-select)（`im-select`，**少一个字母 `e`**），它底层走的是 `TISSelectInputSource`。本项目叫 `ime-select`（多一个 `e`），与它完全独立。

| 对比项 | `ime-select`（本项目） | `macism` 4 | `im-select`（daipeihust） |
| --- | --- | --- | --- |
| 切换通道 | **所有输入源（含 ABC）统一走 TSM 消息 7**，超时再兜底 TIS | CJKV 走 TSM（经后台 `--serve` 转发）；ABC 等非 CJKV 走后台 `TISSelectInputSource` | `TISSelectInputSource` |
| 切换 ABC 的可靠性 | 高（请焦点 App 自己切） | macOS 26/27 下偶发菜单栏变了但 App 未切 | 同左（依赖系统 TIS 后台接口） |
| 超时副作用 | 静默兜底 `TISSelectInputSource`，无窗口弹出 | 弹 `TemporaryWindow` 并强抢焦点约 150ms | 无窗口弹出，但中文输入源存在切换不彻底问题 |
| 进程模型 | 独立进程，即起即退 | 客户端 + 常驻 `macism --serve` | 独立进程 |
| 外部依赖 | 无（系统自带 Swift 即可编译） | Homebrew 安装 | Homebrew / 下载二进制 |

## 工作原理与透明度说明

`ime-select.swift` 的逻辑非常短，核心流程只有几步，欢迎审阅源码：

1. 用 `dlsym` 动态解析私有/未公开符号 `CPSGetKeyFocusProcess` 和 `GetProcessPID`，拿到当前拥有键盘焦点的进程 PID（若失败会初始化一次 `NSApplication.shared` 后重试）。
2. 用 `dlsym` 动态解析 `_CreateFlattenedInputSource`，把目标 `TISInputSource` 序列化成扁平字典，作为键 `tsmInputSourceSelectedInpSrcKey` 的载荷（XML plist）。
3. 通过 `CFMessagePortCreatePerProcessRemote` 连接焦点进程的 TSM 端口 `com.apple.tsm.portname`，发送消息 ID 为 `7` 的请求并同步等待回复（超时 0.3 秒）。
4. 首次未成功时隔 50ms 再试一次；两次都失败才回退到系统公开 API `TISSelectInputSource` 并在输出中标注 `tis-fallback`。

关于私有符号：以上私有符号通过 `dlsym` 运行时动态解析，不做链接期硬编码，因此编译不需要私有 SDK 头文件；若未来 macOS 移除这些符号，程序不会崩溃，而是自动走重试与 `TISSelectInputSource` 兜底。整个工具**不需要任何辅助功能（Accessibility）权限，也不需要 root 权限**（前提是安装目录对当前用户可写）。

## 安装

### 方式一：下载 Release 预编译二进制（最快）

前往 [Releases 页面](https://github.com/imroc/ime-select/releases) 下载对应架构的压缩包（每个 Release 的说明里也附有完整的二进制下载列表和 SHA-256 校验表）：

| 压缩包后缀 | 适用机型 | 说明 |
| --- | --- | --- |
| `macos-universal.tar.gz` | **所有 Mac（推荐）** | 通用二进制，同时包含 `arm64` 和 `x86_64`，Intel 和 Apple Silicon 都能跑 |
| `macos-arm64.tar.gz` | Apple Silicon（M1/M2/M3/M4 等） | 体积最小 |
| `macos-x86_64.tar.gz` | Intel Mac | 纯 Intel 架构 |

以 universal 版本为例（`<TAG>` 换成最新版本号，如 `v1.0.0`）：

```sh
TAG=v1.0.0
curl -LO "https://github.com/imroc/ime-select/releases/download/${TAG}/ime-select-${TAG#v}-macos-universal.tar.gz"
curl -LO "https://github.com/imroc/ime-select/releases/download/${TAG}/SHA256SUMS"
shasum -a 256 -c SHA256SUMS   # 校验下载完整性

tar -xzf "ime-select-${TAG#v}-macos-universal.tar.gz"
# 安装到系统目录（需要 sudo）
sudo install -m 755 ime-select /usr/local/bin/ime-select
sudo install -m 755 ime-select-nvim /usr/local/bin/ime-select-nvim
# 或者安装到用户目录免 sudo（确保 ~/.local/bin 在你的 PATH 里）：
# mkdir -p ~/.local/bin && install -m 755 ime-select ime-select-nvim ~/.local/bin/
```

**关于 Gatekeeper 首次拦截（重要）**：Release 里的二进制是本地编译后用 ad-hoc 签名（临时自签名，未购买 Apple 开发者证书公证）的，从网上下载后会带 macOS 的「隔离属性」（`com.apple.quarantine`）。如果首次运行时弹出「无法验证开发者」或被系统拦截，任选一种方式放行：

```sh
# 方式 A：去掉这个二进制文件的隔离属性（推荐，只针对你刚下载的文件）
sudo xattr -dr com.apple.quarantine /usr/local/bin/ime-select
```

方式 B：到「系统设置 → 隐私与安全性」里找到被拦截的提示，点「仍要打开」。

**注意**：`ime-select` 切换输入法时要求运行在**当前登录的图形桌面会话**里（向当前登录用户的焦点 App 发消息），用 `sudo` 运行命令本身去切输入源没有额外意义，直接以普通用户身份运行即可。

### 方式二：从源码编译安装（无 Gatekeeper 隔离烦恼）

依赖：macOS 10.15+（在 macOS 26 / 27 上实测通过），以及 Xcode Command Line Tools（自带 `swiftc`，若没装过先运行 `xcode-select --install`）。

```sh
git clone https://github.com/imroc/ime-select.git
cd ime-select

make                  # 编译出本机原生架构二进制 build/ime-select
make test             # 跑只读冒烟测试（不会切换你当前的输入法）
sudo make install     # 安装到 /usr/local/bin（同时安装 ime-select 与 ime-select-nvim）

# 不想用 sudo 就指定用户目录前缀：
# make install PREFIX="$HOME/.local"
```

卸载：`sudo make uninstall`（若安装时用了自定义 `PREFIX`，卸载时也带上相同的 `PREFIX`）。

补充：在 Apple Silicon Mac 上跑 `make build`（默认原生架构）只需要精简版 Command Line Tools；如果要本地执行 `make dist` 交叉编译出 `x86_64` 切片，精简 CLT 的 Swift 兼容运行库只含 arm64 会链接失败，需要安装完整 Xcode 并执行 `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`（使用 `-target x86_64-apple-macosx10.15` 交叉编译）。不装完整 Xcode 也没关系——直接推送 `v*` tag 让 GitHub Actions 的 `macos-latest` 运行器（预装完整 Xcode）统一构建三种架构。

## 用法

```text
ime-select                     # 切到默认英文键盘布局 ABC（com.apple.keylayout.ABC）
ime-select <输入源 ID>         # 切到指定的输入源 ID
ime-select --check             # 只读：输出 ime-select <版本> current=<当前输入源 ID>
ime-select --list              # 只读：列出本机已启用的输入源 ID（当前使用的源行首带 *）
ime-select -V | --version      # 只输出版本号，例如 ime-select 1.0.0
ime-select -h | --help         # 显示帮助
```

先跑 `ime-select --list` 查看你机器上装了哪些输入法以及它们的 ID（常见如 `com.apple.keylayout.ABC`、`com.tencent.inputmethod.wetype.pinyin` 微信输入法、`com.sogou.inputmethod.sogou.pinyin` 搜狗输入法）：

```text
$ ime-select --list
  com.apple.keylayout.ABC  (ABC)
* com.tencent.inputmethod.wetype.pinyin  (微信输入法)
```

`--check` 输出格式固定为单行 `ime-select <版本> current=<输入源 ID>`，方便脚本解析（例如 `ime-select --check | sed 's/.*current=//'`）。

### 切换输出与退出码

| 标准输出 / 场景 | 退出码 | 含义 |
| --- | --- | --- |
| `already-target` | `0` | 当前已经是目标输入源，直接短路退出（不发任何切换消息） |
| `tsm <耗时>ms` | `0` | 已通过 TSM 成功让焦点 App 完成切换，例如 `tsm 45.2ms` |
| `tis-fallback <耗时>ms` | `0` | TSM 两次尝试均超时/失败，已回退执行 `TISSelectInputSource` |
| 参数错误或找不到输入源（stderr 报错） | `2` | 输入源 ID 不存在，或传了未知选项、多余参数 |

## 集成示例

### 1. Neovim（推荐：零插件、20 行 autocmd，不丢记忆）

很多 Neovim 自动切换插件（包括上游 `im-select.nvim`）会在 `CmdlineLeave` 时把当前输入源无条件保存为「上次输入法」——结果你在 normal 模式敲一次 `:w` 再回车，`saved` 就被覆盖成了 ABC，之后按 `i` 进插入模式就再也不恢复中文了。

下面这段自包含配置**只记住非 ABC 的输入法**，且每个 Neovim 实例独立记忆、异步执行不卡编辑器：

```lua
local IME = "/usr/local/bin/ime-select" -- 若装在 ~/.local/bin 请改成对应路径
local default_im = "com.apple.keylayout.ABC"
local saved_im = "com.tencent.inputmethod.wetype.pinyin" -- 你的默认中文输入法 ID，可用 --list 查到

local function current_im()
  local out = vim.fn.system({ IME, "--check" })
  return vim.trim(out):match("current=(%S+)") or default_im
end

local function switch_to(id)
  if not id or id == "" or id == current_im() then return end
  if vim.system then
    vim.system({ IME, id }, { detach = true })
  else
    vim.fn.jobstart({ IME, id }, { detach = true })
  end
end

vim.api.nvim_create_augroup("ime-select-auto", { clear = true })
vim.api.nvim_create_autocmd("InsertLeave", {
  group = "ime-select-auto",
  callback = function()
    local cur = current_im()
    if cur ~= default_im then saved_im = cur end -- 只记非 ABC，绝不覆盖成英文
    switch_to(default_im)
  end,
})
vim.api.nvim_create_autocmd("InsertEnter", {
  group = "ime-select-auto",
  callback = function() switch_to(saved_im) end,
})
```

### 2. Neovim（配合 `keaising/im-select.nvim` 插件）

`im-select.nvim` 的调用约定是：**不带额外参数运行命令 = 查询当前输入源 ID；带参数运行 = 切换到该输入源**。而 `ime-select` 无参数时的语义是「切到 ABC」，所以直接写 `default_command = "ime-select"` 会把它的查询变成切换。**请使用随附的包装脚本 `ime-select-nvim`**（`make install` 时已一并安装）：

```lua
require("im_select").setup({
  default_command = "/usr/local/bin/ime-select-nvim", -- 包装脚本：无参查询、有参切换
  default_im_select = "com.apple.keylayout.ABC",
  -- 建议去掉默认的 CmdlineLeave：否则执行一次 :w 就会把保存的输入法覆盖成当前的 ABC
  set_default_events = { "InsertLeave" },
  set_previous_events = { "InsertEnter" },
  async_switch_im = true,
})
```

### 3. Karabiner-Elements：`Ctrl+Space` 在 ABC 和中文输入法之间切换

把下面这段 `manipulators` 合并到 `~/.config/karabiner/karabiner.json` 的 `profiles[].complex_modifications.rules` 里（把命令路径改成你实际的安装位置，例如 `/Users/你的用户名/.local/bin/ime-select` 或 `/usr/local/bin/ime-select`；Karabiner 保存后约 1 秒自动热加载）：

```json
{
  "description": "Ctrl+Space: 非 ABC → ABC；ABC → 微信输入法（TSM 收尾不闪窗）",
  "manipulators": [
    {
      "type": "basic",
      "from": {
        "key_code": "spacebar",
        "modifiers": { "mandatory": ["control"], "optional": ["any"] }
      },
      "conditions": [
        {
          "type": "input_source_unless",
          "input_sources": [{ "input_source_id": "^com\\.apple\\.keylayout\\.ABC$" }]
        }
      ],
      "to": [{ "shell_command": "/usr/local/bin/ime-select com.apple.keylayout.ABC" }]
    },
    {
      "type": "basic",
      "from": {
        "key_code": "spacebar",
        "modifiers": { "mandatory": ["control"], "optional": ["any"] }
      },
      "conditions": [
        {
          "type": "input_source_if",
          "input_sources": [{ "input_source_id": "^com\\.apple\\.keylayout\\.ABC$" }]
        }
      ],
      "to": [{ "shell_command": "/usr/local/bin/ime-select com.tencent.inputmethod.wetype.pinyin" }]
    }
  ]
}
```

如果你在用 macOS 的「自动切换到文稿的输入法」，建议在「系统设置 → 键盘 → 输入法」里把它关掉，否则应用/文稿切换时系统会自行覆盖输入源。

## Makefile 目标与发版

运行 `make help` 可随时查看所有目标与变量：

| 命令 | 作用 |
| --- | --- |
| `make` / `make build` | 编译当前机器原生架构到 `build/ime-select`（可 `make build ARCH=arm64` 指定交叉架构） |
| `make test` | 只读冒烟测试（`--help`/`--version`/`--check`/`--list`/错误退出码），**绝不切换输入法** |
| `make install` | 安装到 `$(PREFIX)/bin`（默认 `/usr/local`；`make install PREFIX=$HOME/.local` 免 sudo；支持 `DESTDIR`） |
| `make uninstall` | 卸载 `$(PREFIX)/bin` 下的 `ime-select` 和 `ime-select-nvim` |
| `make dist` | 分别编译 `arm64`、`x86_64` 并用 `lipo` 合成 `universal` 三份二进制，打包成 3 个 tar.gz 并生成 `SHA256SUMS` |
| `make release-notes` | 根据 `dist/SHA256SUMS` 生成含二进制下载链接表的中英双语发布说明 `dist/release-notes.md` |
| `make release` | 本地一键生成 Release 完整产物（三种架构包 + `SHA256SUMS` + `release-notes.md`），不联网 |
| `make publish` | 在 `make release` 基础上调用 `gh release create` 发布到 GitHub（默认不覆盖已存在的 Release，加 `FORCE=1` 强制覆盖更新） |
| `make clean` | 清理 `build/` 和 `dist/` |

### 发一个新版本（两种方式）

**方式 A：推 tag 由 GitHub Actions 全自动发布（推荐）**

```sh
# 1. 修改代码并提交
git add ... && git commit -m "feat: ..."
# 2. 打 tag 并推送（v 后面跟版本号）
git tag -a v1.0.1 -m "ime-select v1.0.1"
git push origin main
git push origin v1.0.1
```

推送 `v*` 格式的 tag 后，`.github/workflows/release.yml` 会在 `macos-latest` 运行器上自动完成：只读测试 → 编译三种架构 → 生成带下载列表的发布说明 → 创建 GitHub Release 并上传所有二进制与 `SHA256SUMS`。也支持在 Actions 页面手动触发（`workflow_dispatch`，可填已有 tag 重发覆盖）。

**方式 B：本地构建并发布（需要本机装 `gh` 并已 `gh auth login`）**

```sh
git tag -a v1.0.1 -m "ime-select v1.0.1"
git push origin main v1.0.1     # 建议先把代码和 tag 推上去

make release                    # 纯本地生成 dist/ 下全部产物和下载列表
make publish                    # 上传到 GitHub Release（若 tag 还没推到远端，gh 会基于默认分支创建）
# 重复发布/覆盖已有 release 时：
make publish FORCE=1
```

> 仓库还配有 `.github/workflows/build.yml`：每次 push 到 `main` 或提 PR 时自动编译并跑只读测试，保证主干随时可编译。CI 里**只会跑只读测试，绝不会切换 runner 的输入法**。

## 致谢与许可证

- TSM 消息 7 切换手法参考自开源项目 [laishulu/macism](https://github.com/laishulu/macism)（MIT License）中的 `TSMUtils.selectInFocusedApp`；该手法的最早公开讨论来自 [rime/squirrel#866](https://github.com/rime/squirrel/pull/866)。
- 感谢 Neovim 插件 [keaising/im-select.nvim](https://github.com/keaising/im-select.nvim) 提供的模式切换集成思路。

本项目基于 **MIT License** 开源，见 [LICENSE](LICENSE)（已包含 `laishulu` 的 MIT 版权署名）。
