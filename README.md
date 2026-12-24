# TokenMonitor

Windows taskbar tray monitor for local AI coding-tool token usage.  
Windows 系统托盘中的本地 AI 编程工具 Token 额度监视器。

For detailed internals, RPC endpoints, OAuth refresh concurrency, and cache/migration rules, see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).  
关于内部架构、RPC 接口、OAuth 自动续期并发控制及缓存/迁移机制的详细说明，请参阅技术文档 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

## What it does / 功能特性

- Runs as a single-instance Windows system tray icon with a live 2-row status grid (`5h` top row, `7d` bottom row) and compact tooltip summary.  
  以单实例 Windows 系统托盘图标运行，支持动态双行状态格图标（上排 `5h`、下排 `7d`）与悬浮提示摘要。
- Shows a native WinForms dashboard for **Antigravity**, **Codex / ChatGPT**, and **Claude Code**, including detected subscription plans (`Plan`) and model-group sub-quotas (e.g. `Claude & GPT` under Antigravity).  
  为 **Antigravity**、**Codex / ChatGPT** 和 **Claude Code** 提供原生 WinForms 控制面板（Dashboard），支持展示订阅套餐（`Plan`）及模型分组子额度（如 Antigravity 下的 `Claude & GPT`）。
- Polls providers asynchronously in a background PowerShell runspace pool so the UI never freezes.  
  通过后台 PowerShell RunspacePool 异步轮询各 Provider，不阻塞界面线程。
- For providers with a query command configured (default for Antigravity, Codex/ChatGPT, and Claude Code), queries live local RPC or official usage APIs directly and skips full token summation.  
  对于配置了查询命令（Command）的 Provider（默认已为 Antigravity、Codex/ChatGPT 和 Claude Code 配置），直接查询本地 RPC 或官方用量接口，跳过全量日志计算。
- Calculates rolling 5-hour and 7-day usage from local JSON/JSONL logs when no query command is configured.  
  当未配置查询命令时，从本地 JSON/JSONL 日志计算 5 小时和 7 天滚动窗口用量：

```text
remaining % = max(0, quota - locally observed usage) / quota
```

- Stores settings in `%APPDATA%\TokenMonitor\settings.json` and automatically migrates built-in provider query commands when command versions increase.  
  配置存储在 `%APPDATA%\TokenMonitor\settings.json`，并在内置查询命令版本号升级时自动完成迁移。
- Stores the latest observed quotas in `%APPDATA%\TokenMonitor\quota-cache.json`, so the tray displays the last visible quota and reset countdown when a local service or endpoint is offline.  
  将最近一次可见额度缓存在 `%APPDATA%\TokenMonitor\quota-cache.json`，当本地服务或网络离线时仍可展示上次可见额度与恢复时间。

## Run / 运行

From this folder:  
在此目录下执行：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File .\start-token-monitor.ps1
```

Or run the compiled `TokenMonitor.exe` directly. Double-click the tray icon to open the Dashboard; right-click for `Dashboard`, `Refresh now`, `Settings`, `Open config`, and `Exit`.  
或直接运行编译后的 `TokenMonitor.exe`。双击托盘图标可打开控制面板（Dashboard）；右键菜单支持 `Dashboard`、`Refresh now`、`Settings`、`Open config` 和 `Exit`。

By default it refreshes every 1 minute (`RefreshSeconds = 60`, configurable from `10` to `3600`).  
默认每 1 分钟刷新一次（`RefreshSeconds = 60`，支持在 `10`–`3600` 秒范围内调整）。

## Release and Build / 发布与构建

The compilation of `TokenMonitor.exe` is automated on GitHub Actions using `ps2exe` on `windows-latest` runners. Compiled binaries under `bin/` are ignored by git.  
`TokenMonitor.exe` 的编译与发布已托管至 GitHub Actions（在 `windows-latest` 运行器上通过 `ps2exe` 编译），仓库不追踪 `bin/` 下的二进制产物。

### Local build / 本地构建

```powershell
.\build.ps1
```

### Trigger a new release / 触发新版本发布

Run the release script locally to increment the version in `build.ps1` and `README.md`, commit, tag, and push to GitHub:  
在本地运行发布脚本，自动递增版本号、提交并推送 Git 标签以触发 GitHub Actions 构建发布：

```powershell
.\release.ps1
```

Once triggered, GitHub Actions will:  
触发后，GitHub Actions 会自动执行：
- Check out the codebase / 检出代码
- Install `ps2exe` / 安装 `ps2exe`
- Compile `bin/TokenMonitor.exe` via `.\build.ps1` / 运行 `.\build.ps1` 编译 `bin/TokenMonitor.exe`
- Publish a GitHub Release with `TokenMonitor.exe` attached / 创建 GitHub Release 并上传 `TokenMonitor.exe`

## Configure quotas / 配置额度

Open `Settings` from the tray menu or Dashboard.  
从托盘菜单或 Dashboard 打开 `Settings`。

- `5h quota`: token budget for the rolling 5-hour window (used when no query command overrides percentages).  
  `5h quota`：5 小时滚动窗口的 Token 额度预算（未通过查询命令返回百分比时生效）。
- `7d quota`: token budget for the rolling 7-day window.  
  `7d quota`：7 天滚动窗口的 Token 额度预算。
- `Scan roots`: semicolon-separated files or folders to scan.  
  `Scan roots`：分号分隔的本地日志扫描根目录或文件路径。
- `File patterns`: usually `*.jsonl; *.json`.  
  `File patterns`：扫描文件通配符，通常为 `*.jsonl; *.json`。
- `Max file MB`: logs larger than this are skipped during refresh.  
  `Max file MB`：刷新时跳过超过此大小的日志文件。
- `Command JSON source`: optional PowerShell script that prints JSON to override locally scanned values.  
  `Command JSON source`：可选 PowerShell 查询脚本，输出 JSON 以覆盖本地扫描结果。
- `0` quota means unknown, so percentage displays as `n/a` unless provided by a query command.  
  限额设为 `0` 表示未知，若无查询命令返回百分比则显示 `n/a`。

Command JSON output supports:  
自定义命令输出的 JSON 支持以下字段：

```json
{
  "fiveHourUsed": 123456,
  "weeklyUsed": 456789,
  "fiveHourRemainingPercent": 87.5,
  "weeklyRemainingPercent": 64.0,
  "fiveHourResetAt": "2026-11-26T13:44:50Z",
  "weeklyResetAt": "2026-12-03T08:44:50Z",
  "plan": "Google AI Pro",
  "extraQuotas": []
}
```

You can also emit `fiveHourUsedPercent` and `weeklyUsedPercent`; TokenMonitor converts them to remaining percentages automatically.  
也可以输出 `fiveHourUsedPercent` 与 `weeklyUsedPercent`，程序会自动换算为剩余百分比。

Default scan roots:  
默认本地扫描路径：

```text
Antigravity:
%APPDATA%\Google\Antigravity
%LOCALAPPDATA%\Google\Antigravity
%APPDATA%\Antigravity

Codex / ChatGPT:
%USERPROFILE%\.codex\sessions
%USERPROFILE%\.codex\session_index.jsonl

Claude Code:
%USERPROFILE%\.claude\projects
%USERPROFILE%\.claude\sessions
```

## How live quota queries work / 实时额度查询机制

- **Antigravity** (`CommandVersion=11`): No Gemini web cookies are required. Start Antigravity (Hub or IDE) and TokenMonitor discovers active `language_server` instances by matching live PIDs against `%USERPROFILE%\.gemini\antigravity\daemon\*.json` (probing both `httpsPort` and `httpPort`, falling back to process `--csrf_token` inspection, `%APPDATA%\Antigravity\logs\main.log`, and `%APPDATA%\Antigravity IDE\logs\**\ls-main.log`). It calls local HTTP/HTTPS RPC `RetrieveUserQuotaSummary` for `Gemini Models` and sub-quotas (`Claude & GPT`), and calls `GetUserStatus` (with fallback to `Antigravity IDE\User\globalStorage\state.vscdb`) to detect the active plan. This intentionally does not call `https://gemini.google.com/usage`, because Gemini web quota and Antigravity quota are separate.  
  **Antigravity**（`CommandVersion=11`）：无需 Gemini 网页 Cookie。启动 Antigravity 后，TokenMonitor 会优先读取 `%USERPROFILE%\.gemini\antigravity\daemon\*.json` 并校验 `pid` 是否对应当前存活的 `language_server` 进程（同时兼容 `httpsPort` 与新版 `v2.42.0+` 的 `httpPort`，兼容回退命令行 `--csrf_token`、`%APPDATA%\Antigravity\logs\main.log` 与 `%APPDATA%\Antigravity IDE\logs\**\ls-main.log`），随后调用本地 HTTP/HTTPS RPC `RetrieveUserQuotaSummary` 获取 `Gemini Models` 及子配额组（如 `Claude & GPT`），并调用 `GetUserStatus`（回退至 `state.vscdb`）动态识别订阅套餐。不会调用 `https://gemini.google.com/usage`，因网页端与 Antigravity 额度独立计算。

- **Codex / ChatGPT** (`CommandVersion=3`): Uses the access token in `~/.codex/auth.json` (created by Codex CLI/app login) to query `https://chatgpt.com/backend-api/wham/usage` directly.  
  **Codex / ChatGPT**（`CommandVersion=3`）：读取登录生成的 `~/.codex/auth.json` 中的访问令牌，直接请求 `https://chatgpt.com/backend-api/wham/usage` 获取实时 5h/7d 用量与套餐类型。

- **Claude Code** (`CommandVersion=9`): Uses OAuth credentials in `~/.claude/.credentials.json` (or `%CLAUDE_CONFIG_DIR%\.credentials.json`) to query `https://api.anthropic.com/api/oauth/usage`. When `accessToken` expires (or returns HTTP `401`), TokenMonitor automatically refreshes it via `https://platform.claude.com/v1/oauth/token` using `refreshToken` without disturbing running Claude Desktop or CLI sessions: it acquires `Local\TokenMonitor_ClaudeOAuthRefresh`, waits briefly if Claude CLI holds `.oauth_refresh.lock`, re-reads disk before/after refresh, and atomically writes back rotated tokens using a Compare-And-Swap (CAS) check and BOM-free UTF-8 JSON. If OAuth fails, it falls back non-blockingly to `ClaudeCookieReader` (`v4`, scanning `%LOCALAPPDATA%\Claude-Data\claude_*`, legacy MSIX `Packages\Claude_*`, Edge, and Chrome for `claude.ai` `sessionKey`).  
  **Claude Code**（`CommandVersion=9`）：使用 `~/.claude/.credentials.json` 中的 OAuth 凭据请求 `https://api.anthropic.com/api/oauth/usage`。当 `accessToken` 过期或返回 `401` 时，后台会自动通过 `https://platform.claude.com/v1/oauth/token` 使用 `refreshToken` 续期：刷新过程通过本地互斥锁 `Local\TokenMonitor_ClaudeOAuthRefresh`、避让 Claude CLI 的 `.oauth_refresh.lock`、重读盘校验以及无 BOM UTF-8 的 CAS 原子写回，确保不会干扰运行中的 Claude Desktop App 或命令行会话。若 OAuth 失败，则非阻塞回退至 `ClaudeCookieReader`（`v4`，扫描 `%LOCALAPPDATA%\Claude-Data\claude_*`、旧版 MSIX 路径、Edge 与 Chrome）并请求 `claude.ai/api/organizations`。

## CLI checks / 命令行检查

Print current usage snapshot without starting the tray app:  
不启动托盘程序，直接在终端打印当前额度快照：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\src\TokenMonitor.ps1 -Dump
```

Create/check default settings and print the settings file path:  
检查/初始化默认配置文件并输出路径：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\src\TokenMonitor.ps1 -SelfTest
```

## Cache behavior / 缓存行为

When a provider query command fails (for example while Antigravity is closed), TokenMonitor reads the last visible state from `%APPDATA%\TokenMonitor\quota-cache.json`. If a cached bucket's reset timestamp has passed, that bucket resets to `100%`; otherwise cached percentages remain pinned at the last observed value rather than being estimated upward over time. Local JSONL `rate_limits` events are also checked if newer than the cache.  
当某 Provider 查询命令失败（例如 Antigravity 未运行时），TokenMonitor 会读取 `%APPDATA%\TokenMonitor\quota-cache.json` 中最后一次可见的额度记录；若恢复时间已过，对应窗口自动重置为 `100%`，否则保持上次可见数值（不向上估算），并在存在更新的本地 JSONL `rate_limits` 日志时优先使用本地记录。

## Tests / 测试

The project ships a Pester v3.4.0 test suite covering path expansion, date/time parsing, JSON/JSONL log parsing, health calculations, window aggregation, formatters, settings migration/regression, command syntax validation, and quota cache behavior.  
项目内置 Pester v3.4.0 测试套件，覆盖路径展开、日期转换、日志解析、健康度计算、窗口聚合、格式化器、设置迁移与回归用例、内置查询脚本语法校验以及缓存逻辑。

### Prerequisites / 前置条件

Pester v3.4.0 is required (shipped with Windows PowerShell 5.1):  
需要 Pester v3.4.0（Windows PowerShell 5.1 默认版本）：

```powershell
Get-Module -ListAvailable Pester | Select-Object Name, Version
```

If missing:  
若未安装：

```powershell
Install-Module -Name Pester -MinimumVersion 3.4.0 -MaximumVersion 3.4.0 -Scope CurrentUser -Force
```

### Run tests / 运行测试

```powershell
Invoke-Pester -Path .\tests\TokenUsage.Tests.ps1 -PassThru | Select-Object TotalCount, PassedCount, FailedCount
```

All 57 tests should pass, including regression cases for:  
全部 57 个测试应通过，包含以下关键回归测试：

- `Save-TokenMonitorSettings` / `Save-TokenMonitorQuotaCache` produce no stray `NULL` pipeline output.  
  `Save-TokenMonitorSettings` / `Save-TokenMonitorQuotaCache` 不向管道输出多余 `NULL`。
- `Read-TokenMonitorSettings` returns a single settings object and stays idempotent on repeated reads.  
  `Read-TokenMonitorSettings` 返回单个设置对象，且重复读取保持幂等不反复触发迁移。
- Automatic migration of Antigravity (`v3` / `v9` / `v10` → `v11`) and Claude (`v6` / `v8` → `v9`) query commands, plus PowerShell parser validation of generated scripts.  
  Antigravity（`v3` / `v9` / `v10` → `v11`）与 Claude（`v6` / `v8` → `v9`）查询命令自动迁移，以及生成脚本的 PowerShell 语法校验。


