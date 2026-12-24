# TokenMonitor 技术架构与实现文档

本文档记录 `TokenMonitor` 的模块结构、轮询调度流程、各 AI 工具的实时额度采集实现、OAuth 自动续期与并发控制机制、配置迁移规则以及构建发布流程。

---

## 1. 仓库结构与职责划分

| 文件 | 职责 |
| :--- | :--- |
| [src/TokenMonitor.ps1](file:///c:/Users/duyin/Desktop/project/TokenMonitor/src/TokenMonitor.ps1) | 入口脚本（支持 `-Dump` / `-SelfTest` CLI 模式与 WinForms 托盘 GUI 模式）、单实例互斥、后台 RunspacePool 异步轮询、双行动态托盘图标绘制、Dashboard 与 Settings 窗体 |
| [src/TokenUsage.psm1](file:///c:/Users/duyin/Desktop/project/TokenMonitor/src/TokenUsage.psm1) | 核心数据引擎：默认 Provider 配置、内置查询命令模板（Antigravity / Codex / Claude）、配置读写与版本迁移、JSON/JSONL 日志解析、缓存读写与健康度计算 |
| [start-token-monitor.ps1](file:///c:/Users/duyin/Desktop/project/TokenMonitor/start-token-monitor.ps1) | 本地以 `-STA` 模式启动 `src/TokenMonitor.ps1` |
| [build.ps1](file:///c:/Users/duyin/Desktop/project/TokenMonitor/build.ps1) | 将 `TokenUsage.psm1` 与 `TokenMonitor.ps1` 合并为单文件临时脚本，通过 `ps2exe` 编译生成带图标的独立 `bin/TokenMonitor.exe` |
| [release.ps1](file:///c:/Users/duyin/Desktop/project/TokenMonitor/release.ps1) | 递增补丁版本号、更新 `build.ps1` 与 `README.md`、提交并打 `vX.Y.Z` 标签推送至 GitHub |
| [.github/workflows/release.yml](file:///c:/Users/duyin/Desktop/project/TokenMonitor/.github/workflows/release.yml) | GitHub Actions 在 `v*` 标签推送时自动在 `windows-latest` 编译并发布 GitHub Release |
| [tests/TokenUsage.Tests.ps1](file:///c:/Users/duyin/Desktop/project/TokenMonitor/tests/TokenUsage.Tests.ps1) | Pester v3.4.0 单元测试与回归测试套件（57 个用例） |

---

## 2. 运行时数据流与 GUI 调度

1. **单实例控制**：GUI 模式下通过命名互斥量 `Local\TokenMonitor_<SID_or_UserName>` 防止重复启动多个托盘实例。
2. **后台异步轮询**：
   - `RefreshTimer` 按 `RefreshSeconds`（默认 `60` 秒，范围 `10`–`3600` 秒）周期性触发 `Refresh-Usage`。
   - `Refresh-Usage` 重新读取 `%APPDATA%\TokenMonitor\settings.json`，并将 `Get-TokenUsageSnapshot` 投递到单线程 `RunspacePool`（`New-TokenMonitorWorkerPool`）中异步执行；`AsyncCheckTimer`（`100ms` 间隔）轮询完成状态后更新托盘图标、Tooltip 和 Dashboard，避免卡死 WinForms 消息循环。
3. **Provider 查询路径分流**（`Get-TokenUsageSnapshot`）：
   - **已配置 `Command`**：通过 `Invoke-TokenProviderCommand` 将命令文本写入临时 `.ps1` 文件，拉起隐藏窗口的子进程 `powershell.exe -NoProfile -ExecutionPolicy Bypass -File ...`（默认超时 `15s`）并解析标准输出 JSON。
     - 成功：更新 `%APPDATA%\TokenMonitor\quota-cache.json`（含 `Plan` 与 `ExtraQuotas` 子配额组）。
     - 失败：从 `quota-cache.json` 读取最近可见记录（若 `5h`/`7d` 恢复时间已过则该桶重置为 `100%`），并按需扫描 `ScanRoots` 中的本地 JSONL `rate_limits` 事件，若本地事件更新则优先采用，否则状态标记为 `Last visible ...; cached while local service is offline`，托盘名称附加 `(E)`。
   - **未配置 `Command`**：扫描 `ScanRoots` 下最近 7 天内修改且小于 `MaxFileSizeMB`（默认 `20 MB`）的 `*.jsonl` / `*.json` 文件，计算 `5h` 与 `7d` 滚动窗口 Token 消耗并结合手填限额计算剩余百分比。
4. **健康度与托盘图标渲染**：
   - 阈值判定（`Get-ProviderTokenHealth` / `Get-WindowHealthState`）：
     - `7d <= 0%` 时会强制将 `5h` 视作 `empty`（周额度耗尽则短窗也不可用）。
     - `<= 0%` → `empty`（红）；`7d <= 10%` 或 `5h <= 15%` → `low`（橙）；`<= 50%` → `medium`（黄）；`> 50%` → `good`（绿）。
   - `Update-DynamicTrayIcon` 按启用中的 Provider 顺序绘制双行色块矩阵（上排 `5h`、下排 `7d`），并配合 `Format-TokenUsageTooltip` 生成不超过 63 字符的托盘悬浮文本。

---

## 3. 各 Provider 额度查询实现细节

### 3.1 Antigravity（`CommandVersion=11`）

背景：
- 自 Antigravity Hub `v2.34.0` 起，主进程改用 `--read_host_bridge_token_from_stdin` 启动 `language_server.exe`，不再在进程命令行中明文传递 `--csrf_token`，`main.log` 中的认证参数也脱敏为 `#t=REDACTED`。
- 自 Antigravity `v2.42.0` 起，daemon 发现文件中的 `httpsPort` 变为 `0`，本地 RPC 改为仅在 `httpPort` 上以明文 HTTP（`http://127.0.0.1:<httpPort>`）监听。

`Get-DefaultAntigravityCommand` 采用“实时 daemon 发现优先 + 历史方式兜底”的双阶段探测：

1. **阶段一：daemon 发现文件（首选）**
   - 扫描 `%USERPROFILE%\.gemini\antigravity\daemon\*.json`（如 `hub_<httpPort>.json`），按 `LastWriteTime` 降序排列。
   - 先通过 `Get-Process` 收集当前存活的 `*language_server*` 进程 PID 集合，仅保留 `pid` 仍存活的 JSON 记录，过滤历史残留文件（防止 PID 复用或无效端口探测）。
   - 同时提取 `httpsPort`（若 `> 0`，按 `https` 探测）与 `httpPort`（若 `> 0`，按 `http` 探测）及 `csrfToken`，交由 `Test-AntigravityCandidate` 探测。
2. **阶段二：兼容回退（仅当阶段一未取得有效响应时执行）**
   - 检查命令行含 `--csrf_token` 的 `language_server` 进程及其监听端口（依次尝试 `https`/`http`）或 `main.log` 中的 `http(s)://127.0.0.1:<port>/`；
   - 解析 `%APPDATA%\Antigravity\logs\main.log`；
   - 解析 `%APPDATA%\Antigravity IDE\logs\**\ls-main.log`。
3. **本地 HTTP/HTTPS RPC 调用与去重**
   - `Test-AntigravityCandidate` 按 `Scheme|Port|Csrf` 去重后，先做 `600ms` 超时的 TCP 预连接检查，再请求：
     `POST http(s)://127.0.0.1:<Port>/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary`
     （请求头同时携带 `x-codeium-csrf-token` 与 `x-antigravity-csrf-token`，HTTPS 时忽略本地自签名证书，超时 `3s`）。
   - 解析 `Gemini Models`（或首个分组）的 `5h` 与 `weekly` 桶，并将其余分组（其中 `"Claude and GPT models"` 映射为 `"Claude & GPT"`）作为 `extraQuotas` 子行输出。
4. **订阅套餐动态识别**
   - 优先向命中的同一本地服务协议与端口调用 `POST .../exa.language_server_pb.LanguageServerService/GetUserStatus`，依次读取 `userStatus.userTier.name` 或 `userStatus.planStatus.planInfo.planName`。
   - 若失败，回退通过 `winsqlite3.dll` 读取 `%APPDATA%\Antigravity IDE\User\globalStorage\state.vscdb` 中的 `antigravityUnifiedStateSync.userStatus`，最终兜底为 `Google AI Pro`。

### 3.2 Codex / ChatGPT（`CommandVersion=3`）

- 读取 `%USERPROFILE%\.codex\auth.json` 中的 `tokens.access_token`。
- 请求 `GET https://chatgpt.com/backend-api/wham/usage`（携带 `Authorization: Bearer ...`）。
- 根据 `rate_limit.primary_window` / `secondary_window` 的 `limit_window_seconds`（`<= 86400` 归入 `5h`，`> 86400` 归入 `7d`）映射已用百分比与重置时间，并将 `plan_type` 映射为 `ChatGPT Team` / `Plus` / `Pro` / `Free` / `Enterprise`。

### 3.3 Claude Code（`CommandVersion=9`）

#### 主路径：OAuth 查询与无干扰自动续期

1. **凭据读取与按需触发**：
   - 读取 `%CLAUDE_CONFIG_DIR%\.credentials.json`（未设置则读 `%USERPROFILE%\.claude\.credentials.json`）中的 `claudeAiOauth`。
   - **零干扰原则**：当 `accessToken` 未过期（`expiresAt > nowMs`）且 `/api/oauth/usage` 未返回 `401` 时，仅发起只读请求，不触发刷新、不写盘、不加锁。
2. **安全刷新流程（`Invoke-ClaudeOauthRefresh`）**：
   - 当检测到 `expiresAt <= nowMs` 或 `/api/oauth/usage` 返回 `401` 时进入刷新流程：
     1. 获取 Windows 命名互斥量 `Local\TokenMonitor_ClaudeOAuthRefresh`（等待上限 `5s`），避免并发轮询重复提交同一条一次性 `refreshToken`。
     2. 若发现 Claude CLI 正在使用 `.oauth_refresh.lock` 目录持锁（`proper-lockfile` 机制），短等最多 `2s`（`4 x 500ms`）避让，**不主动创建或删除 `.oauth_refresh.lock`**。
     3. 重读一次 `.credentials.json`：若 `accessToken` 已被其他进程更新且未过期，直接返回磁盘上的新凭据，不再发刷新请求。
     4. 校验 `refreshToken` 存在且 `refreshTokenExpiresAt` 未过期，随后发送请求：
        - `POST https://platform.claude.com/v1/oauth/token`
        - 请求头：`Content-Type: application/json`、`User-Agent: axios/1.15.2`、`Accept: application/json`（注意：此处需使用与 Claude CLI HTTP 客户端一致的 UA，实测 `claude-code/...` 或空 UA 会触发边缘 `429 Too Many Requests`）
        - 请求体：`grant_type=refresh_token`、`refresh_token`、`client_id`（默认 `9d1c250a-e61b-44d9-88ed-5944d1962f5e`）、`scope`。
     5. **并发撞车恢复**：若服务端返回错误（如并发竞争导致 `invalid_grant`），会再次重读 `.credentials.json`；若发现磁盘上的 `accessToken` 刚被 CLI 刷新，则自动采纳新凭据。
3. **CAS 原子回写（`Save-ClaudeCredentialsCas`）**：
   - Anthropic 刷新接口会轮换返回新的 `refresh_token`（旧值失效）。
   - 回写前再次重读 `.credentials.json`，确认磁盘上的 `refreshToken` 仍等于本次提交的 `$PostedRefreshToken`（Compare-And-Swap）；若已被外部进程改写则放弃覆盖并采纳磁盘版本。
   - 保留 `subscriptionType`、`rateLimitTier` 等原有字段，仅更新 `accessToken`、`refreshToken`、`expiresAt`、`refreshTokenExpiresAt`（若返回）和 `scopes`（若返回），以**无 BOM UTF-8 单行紧凑 JSON** 写入同目录临时文件后通过 `[System.IO.File]::Replace`（失败回退 `Copy`）原子替换原文件。
4. **用量查询（`Invoke-ClaudeUsage`）**：
   - 请求 `GET https://api.anthropic.com/api/oauth/usage`（携带 `Authorization: Bearer ...`、`User-Agent: claude-code/2.1.331`、`anthropic-beta: oauth-2025-04-20`），解析 `five_hour`、`seven_day` 以及按模型分组的 `limits`（`extraQuotas`）。

#### 备选路径：桌面端 / 浏览器 Cookie 兜底（`ClaudeCookieReader v4`）

- 当 OAuth 主路径不可用时，编译并调用 `%APPDATA%\TokenMonitor\claude-cookie-helper.cs` 中的 `ClaudeCookieReader::ExtractSessionKeyFromAnySource()`：
  1. 扫描新版 Claude Desktop 目录 `%LOCALAPPDATA%\Claude-Data\claude_*\Network\Cookies` 及旧版 MSIX 目录 `%LOCALAPPDATA%\Packages\Claude_*\LocalCache\Roaming\Claude\Network\Cookies`；
  2. 扫描 Edge 与 Chrome 常见 Profile（`Default`、`Profile 1..3`）。
- 通过 `CryptUnprotectData`（DPAPI）解开 `Local State` 中的 `encrypted_key`，再通过 `bcrypt.dll` AES-GCM 解密 `v10` 前缀的 `claude.ai` `sessionKey` Cookie（注：当 Claude Desktop 或浏览器正在运行且 Chromium 独占锁定 `Cookies` 文件，或浏览器启用 `v20` `app_bound_encrypted_key` 时，会安全跳过而不影响宿主应用运行）。
- 提取到 `sessionKey`（或命中 `%APPDATA%\TokenMonitor\claude-sessionkey.cache`）后请求 `https://claude.ai/api/organizations` 与 `.../usage`，套餐名优先复用 `.credentials.json` 识别结果。

---

## 4. 设置自动迁移与版本控制

`Read-TokenMonitorSettings` 在每次加载配置时检查以下条件并按需自动迁移（幂等，未变化时不重写文件）：

| Provider | 触发迁移条件 | 目标版本标记 |
| :--- | :--- | :--- |
| `antigravity` | 命令为空、含废弃接口（`gemini.google.com/usage` / `v1internal:retrieveUserQuota`）、缺少 `RetrieveUserQuotaSummary` 或版本号低于 `11` | `# TokenMonitorAntigravityQuotaCommandVersion=11` |
| `codex` | 命令为空或版本号低于 `3` | `# TokenMonitorCodexQuotaCommandVersion=3` |
| `claude` | 命令为空，或使用 `api/oauth/usage` 接口但缺少 `fiveHourResetAt` / 版本号低于 `9` | `# TokenMonitorClaudeQuotaCommandVersion=9` |

全局辅助文件 `%APPDATA%\TokenMonitor\claude-cookie-helper.cs` 通过首行注释 `// TokenMonitor Claude Cookie Helper v4` 进行版本比对并在变化时自动更新。

---

## 5. 测试、编译与发布

- **单元测试**：运行 `Invoke-Pester -Path .\tests\TokenUsage.Tests.ps1 -PassThru`（需 Pester v3.4.0，共 57 个用例），覆盖路径展开、时间戳解析、JSON/JSONL 提取、健康度、窗口聚合、格式化、Settings 读写无 `NULL` 泄漏、Antigravity `v3`/`v9`/`v10` → `v11` 迁移、Claude `v6`/`v8` → `v9` 迁移、生成命令语法检查及缓存读写。
- **本地构建**：`.\build.ps1` 会将 `TokenUsage.psm1`（剥离 `Export-ModuleMember`）内联注入 `TokenMonitor.ps1` 生成 `src/TokenMonitor.merged.ps1`，再调用 `Invoke-ps2exe`（`-STA -noConsole`）输出 `bin/TokenMonitor.exe` 并清理临时文件。
- **CI 发布**：执行 `.\release.ps1` 自动递增版本号、打 `v*` 标签并推送后，`.github/workflows/release.yml` 会在 `windows-latest` 跑 `.\build.ps1` 并发布 Release 附件 `TokenMonitor.exe`。
