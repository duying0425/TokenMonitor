Set-StrictMode -Version Latest

$script:TimestampFields = @(
    'timestamp',
    'created_at',
    'createdAt',
    'started_at',
    'startedAt',
    'updated_at',
    'updatedAt',
    'time',
    'date'
)

$script:TotalTokenFields = @(
    'total_tokens',
    'totalTokens'
)

$script:PartTokenFields = @(
    'input_tokens',
    'inputTokens',
    'output_tokens',
    'outputTokens',
    'cached_input_tokens',
    'cachedInputTokens',
    'prompt_tokens',
    'promptTokens',
    'completion_tokens',
    'completionTokens',
    'cache_creation_input_tokens',
    'cacheCreationInputTokens',
    'cache_read_input_tokens',
    'cacheReadInputTokens',
    'cached_tokens',
    'cachedTokens',
    'reasoning_tokens',
    'reasoningTokens',
    'reasoning_output_tokens',
    'reasoningOutputTokens'
)

function Get-TokenMonitorAppDir {
    $path = Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'TokenMonitor'
    if (-not (Test-Path -LiteralPath $path)) {
        New-Item -ItemType Directory -Path $path -Force | Out-Null
    }
    return $path
}

function Get-TokenMonitorSettingsPath {
    return (Join-Path (Get-TokenMonitorAppDir) 'settings.json')
}

function Get-TokenMonitorQuotaCachePath {
    return (Join-Path (Get-TokenMonitorAppDir) 'quota-cache.json')
}

function New-ProviderConfig {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string[]]$ScanRoots,
        [long]$FiveHourLimit = 0,
        [long]$WeeklyLimit = 0,
        [bool]$Enabled = $true,
        [string]$Command = ''
    )

    return [ordered]@{
        Id = $Id
        Name = $Name
        Enabled = $Enabled
        FiveHourLimit = $FiveHourLimit
        WeeklyLimit = $WeeklyLimit
        ScanRoots = $ScanRoots
        FilePatterns = @('*.jsonl', '*.json')
        Command = $Command
        CommandTimeoutSeconds = 15
    }
}

function Get-AntigravityDynamicPlan {
    try {
        $vscdb = Join-Path $env:APPDATA "Antigravity IDE\User\globalStorage\state.vscdb"
        if (-not (Test-Path -LiteralPath $vscdb)) { return 'Google AI Pro' }
        if (-not ('WinSqlite_AG' -as [type])) {
            $sig = @"
[System.Runtime.InteropServices.DllImport("winsqlite3.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
public static extern int sqlite3_open16(string filename, out System.IntPtr db);
[System.Runtime.InteropServices.DllImport("winsqlite3.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
public static extern int sqlite3_prepare16_v2(System.IntPtr db, string zSql, int nByte, out System.IntPtr ppStmt, System.IntPtr pzTail);
[System.Runtime.InteropServices.DllImport("winsqlite3.dll")]
public static extern int sqlite3_step(System.IntPtr pStmt);
[System.Runtime.InteropServices.DllImport("winsqlite3.dll")]
public static extern System.IntPtr sqlite3_column_text16(System.IntPtr pStmt, int iCol);
[System.Runtime.InteropServices.DllImport("winsqlite3.dll")]
public static extern int sqlite3_finalize(System.IntPtr pStmt);
[System.Runtime.InteropServices.DllImport("winsqlite3.dll")]
public static extern int sqlite3_close(System.IntPtr db);
"@
            Add-Type -MemberDefinition $sig -Name "WinSqlite_AG" -Namespace "Win32" -ErrorAction SilentlyContinue
        }
        if ('WinSqlite_AG' -as [type]) {
            $db = [System.IntPtr]::Zero
            if ([Win32.WinSqlite_AG]::sqlite3_open16($vscdb, [ref]$db) -eq 0) {
                $stmt = [System.IntPtr]::Zero
                $sql = "SELECT value FROM ItemTable WHERE key = 'antigravityUnifiedStateSync.userStatus'"
                if ([Win32.WinSqlite_AG]::sqlite3_prepare16_v2($db, $sql, -1, [ref]$stmt, [System.IntPtr]::Zero) -eq 0) {
                    if ([Win32.WinSqlite_AG]::sqlite3_step($stmt) -eq 100) {
                        $ptr = [Win32.WinSqlite_AG]::sqlite3_column_text16($stmt, 0)
                        $val = [System.Runtime.InteropServices.Marshal]::PtrToStringUni($ptr)
                        if ($val) {
                            $d1 = [Convert]::FromBase64String($val)
                            $str1 = [System.Text.Encoding]::ASCII.GetString($d1)
                            $m = [regex]::Match($str1, "ogKi[A-Za-z0-9+/=]{40,}")
                            if ($m.Success) {
                                $d2 = [Convert]::FromBase64String($m.Value)
                                $str2 = [System.Text.Encoding]::UTF8.GetString($d2)
                                $planM = [regex]::Match($str2, "g1-[a-zA-Z0-9_-]+-tier.*?((?:Google AI|Google)[^\x00-\x1f\x7f-\xff]+)")
                                if ($planM.Success) {
                                    [void][Win32.WinSqlite_AG]::sqlite3_finalize($stmt)
                                    [void][Win32.WinSqlite_AG]::sqlite3_close($db)
                                    return $planM.Groups[1].Value
                                }
                            }
                        }
                    }
                    [void][Win32.WinSqlite_AG]::sqlite3_finalize($stmt)
                }
                [void][Win32.WinSqlite_AG]::sqlite3_close($db)
            }
        }
    }
    catch {}
    return 'Google AI Pro'
}

function Get-DefaultAntigravityCommand {
    return @'
# TokenMonitorAntigravityQuotaCommandVersion=11
try {
    [System.Net.ServicePointManager]::ServerCertificateValidationCallback = { $true }
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12

    $seen = @{}

    function Test-AntigravityCandidate {
        param($Candidate)

        if (-not $Candidate -or [string]::IsNullOrWhiteSpace([string]$Candidate.Port) -or [string]::IsNullOrWhiteSpace([string]$Candidate.Csrf)) {
            return $null
        }
        $scheme = if ($Candidate.PSObject.Properties['Scheme'] -and -not [string]::IsNullOrWhiteSpace([string]$Candidate.Scheme)) {
            ([string]$Candidate.Scheme).ToLowerInvariant()
        } else {
            'https'
        }
        if ($scheme -ne 'http' -and $scheme -ne 'https') {
            $scheme = 'https'
        }
        $key = "$scheme|$($Candidate.Port)|$($Candidate.Csrf)"
        if ($seen.ContainsKey($key)) {
            return $null
        }
        $seen[$key] = $true

        $tcp = New-Object System.Net.Sockets.TcpClient
        try {
            $connect = $tcp.BeginConnect("127.0.0.1", [int]$Candidate.Port, $null, $null)
            if (-not $connect.AsyncWaitHandle.WaitOne(600, $false)) {
                return $null
            }
            try {
                $tcp.EndConnect($connect)
            }
            finally {
                $connect.AsyncWaitHandle.Close()
            }
        }
        catch {
            return $null
        }
        finally {
            $tcp.Close()
        }

        try {
            $url = "${scheme}://127.0.0.1:$($Candidate.Port)/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary"
            $headers = @{
                "x-codeium-csrf-token" = $Candidate.Csrf
                "x-antigravity-csrf-token" = $Candidate.Csrf
            }
            $r = Invoke-RestMethod -Uri $url -Method Post -Headers $headers -Body "{}" -ContentType "application/json" -TimeoutSec 3 -ErrorAction Stop
            if ($r -and $r.response) {
                return $r
            }
        }
        catch {
        }
        return $null
    }

    $resp = $null
    $activeCandidate = $null

    # 1. Inspect Antigravity daemon discovery files (~/.gemini/antigravity/daemon/*.json) for live language_server processes
    try {
        $daemonDir = Join-Path $env:USERPROFILE ".gemini\antigravity\daemon"
        if (Test-Path -LiteralPath $daemonDir) {
            $liveLsPids = @{}
            foreach ($lsProc in (Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like "*language_server*" })) {
                $liveLsPids[[int]$lsProc.Id] = $true
            }
            if ($liveLsPids.Count -gt 0) {
                $daemonFiles = Get-ChildItem -LiteralPath $daemonDir -File -Filter "*.json" -ErrorAction SilentlyContinue |
                    Sort-Object LastWriteTime -Descending
                foreach ($df in $daemonFiles) {
                    try {
                        $info = Get-Content -LiteralPath $df.FullName -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                        if (-not $info) { continue }
                        $pidVal = 0
                        if ($info.PSObject.Properties['pid'] -and $null -ne $info.pid) {
                            [void][int]::TryParse([string]$info.pid, [ref]$pidVal)
                        }
                        if ($pidVal -le 0 -or -not $liveLsPids.ContainsKey($pidVal)) {
                            continue
                        }
                        $csrfVal = if ($info.PSObject.Properties['csrfToken']) { [string]$info.csrfToken } else { '' }
                        if ([string]::IsNullOrWhiteSpace($csrfVal)) {
                            continue
                        }
                        $httpsPortVal = 0
                        if ($info.PSObject.Properties['httpsPort'] -and $null -ne $info.httpsPort) {
                            [void][int]::TryParse([string]$info.httpsPort, [ref]$httpsPortVal)
                        }
                        $httpPortVal = 0
                        if ($info.PSObject.Properties['httpPort'] -and $null -ne $info.httpPort) {
                            [void][int]::TryParse([string]$info.httpPort, [ref]$httpPortVal)
                        }
                        $daemonCandidates = New-Object System.Collections.Generic.List[object]
                        if ($httpsPortVal -gt 0) {
                            [void]$daemonCandidates.Add([pscustomobject]@{
                                Source = "Daemon"
                                Scheme = "https"
                                Port = [string]$httpsPortVal
                                Csrf = $csrfVal
                            })
                        }
                        if ($httpPortVal -gt 0) {
                            [void]$daemonCandidates.Add([pscustomobject]@{
                                Source = "Daemon"
                                Scheme = "http"
                                Port = [string]$httpPortVal
                                Csrf = $csrfVal
                            })
                        }
                        foreach ($cand in $daemonCandidates) {
                            $resp = Test-AntigravityCandidate -Candidate $cand
                            if ($resp) {
                                $activeCandidate = $cand
                                break
                            }
                        }
                        if ($resp) {
                            break
                        }
                    }
                    catch {
                    }
                }
            }
        }
    }
    catch {
    }

    # 2. Fallback: Inspect running language_server processes directly (--csrf_token in command line) and legacy logs
    if (-not $resp) {
        $legacyCandidates = New-Object System.Collections.Generic.List[object]

        try {
            $procs = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -like "*language_server*" -and $_.CommandLine -like "*--csrf_token*" }
            foreach ($p in $procs) {
                $cmd = $p.CommandLine
                $csrfMatch = [regex]::Match($cmd, "--csrf_token\s+([0-9a-fA-F-]+)")
                if (-not $csrfMatch.Success) {
                    continue
                }
                $procCsrf = $csrfMatch.Groups[1].Value

                $tcpConns = Get-NetTCPConnection -OwningProcess $p.ProcessId -State Listen -ErrorAction SilentlyContinue
                foreach ($conn in $tcpConns) {
                    if ($conn.LocalAddress -in @('127.0.0.1', '0.0.0.0', '::', '::1')) {
                        foreach ($procScheme in @('https', 'http')) {
                            [void]$legacyCandidates.Add([pscustomobject]@{
                                Source = "Process"
                                Scheme = $procScheme
                                Port = [string]$conn.LocalPort
                                Csrf = $procCsrf
                            })
                        }
                    }
                }

                $hubLog = Join-Path $env:APPDATA "Antigravity\logs\main.log"
                if (Test-Path -LiteralPath $hubLog) {
                    $logTail = Get-Content -LiteralPath $hubLog -Tail 150 -Raw -ErrorAction SilentlyContinue
                    if (-not [string]::IsNullOrWhiteSpace($logTail)) {
                        $portMatches = [regex]::Matches($logTail, "Local:\s+(?<scheme>https?)://127\.0\.0\.1:(?<port>\d+)/")
                        for ($i = $portMatches.Count - 1; $i -ge 0 -and $i -ge $portMatches.Count - 3; $i--) {
                            [void]$legacyCandidates.Add([pscustomobject]@{
                                Source = "Process+Log"
                                Scheme = $portMatches[$i].Groups["scheme"].Value.ToLowerInvariant()
                                Port = $portMatches[$i].Groups["port"].Value
                                Csrf = $procCsrf
                            })
                        }
                    }
                }
            }
        }
        catch {
        }

        $hubLog = Join-Path $env:APPDATA "Antigravity\logs\main.log"
        if (Test-Path -LiteralPath $hubLog) {
            $log = Get-Content -LiteralPath $hubLog -Raw -ErrorAction SilentlyContinue
            if (-not [string]::IsNullOrWhiteSpace($log)) {
                $matches = [regex]::Matches($log, "--csrf_token\s+(?<csrf>[0-9a-fA-F-]+)[\s\S]*?Local:\s+(?<scheme>https?)://127\.0\.0\.1:(?<port>\d+)/")
                $added = 0
                for ($i = $matches.Count - 1; $i -ge 0 -and $added -lt 4; $i--) {
                    [void]$legacyCandidates.Add([pscustomobject]@{
                        Source = "Antigravity Log"
                        Scheme = $matches[$i].Groups["scheme"].Value.ToLowerInvariant()
                        Port = $matches[$i].Groups["port"].Value
                        Csrf = $matches[$i].Groups["csrf"].Value
                    })
                    $added++
                }
            }
        }

        $ideLogsRoot = Join-Path $env:APPDATA "Antigravity IDE\logs"
        if (Test-Path -LiteralPath $ideLogsRoot) {
            $ideLogs = Get-ChildItem -LiteralPath $ideLogsRoot -Recurse -File -Filter "ls-main.log" -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending |
                Select-Object -First 8
            foreach ($ideLog in $ideLogs) {
                if ($legacyCandidates.Count -ge 16) {
                    break
                }
                $log = Get-Content -LiteralPath $ideLog.FullName -Raw -ErrorAction SilentlyContinue
                if ([string]::IsNullOrWhiteSpace($log)) {
                    continue
                }
                $matches = [regex]::Matches($log, "--csrf_token\s+(?<csrf>[0-9a-fA-F-]+)[\s\S]*?Language server listening on random port at (?<port>\d+) for (?<scheme>HTTPS?)")
                for ($i = $matches.Count - 1; $i -ge 0 -and $legacyCandidates.Count -lt 16; $i--) {
                    [void]$legacyCandidates.Add([pscustomobject]@{
                        Source = "Antigravity IDE"
                        Scheme = $matches[$i].Groups["scheme"].Value.ToLowerInvariant()
                        Port = $matches[$i].Groups["port"].Value
                        Csrf = $matches[$i].Groups["csrf"].Value
                    })
                }
            }
        }

        foreach ($cand in $legacyCandidates) {
            $resp = Test-AntigravityCandidate -Candidate $cand
            if ($resp) {
                $activeCandidate = $cand
                break
            }
        }
    }

    if ($seen.Count -eq 0) {
        [PSCustomObject]@{ Error = "No Antigravity local service found; start Antigravity or Antigravity IDE first" } | ConvertTo-Json -Compress
        exit
    }

    if (-not $resp) {
        [PSCustomObject]@{ Error = "Antigravity local service is not reachable; start Antigravity or Antigravity IDE first" } | ConvertTo-Json -Compress
        exit
    }

    $groups = @($resp.response.groups)
    $geminiGroup = $groups | Where-Object { $_.displayName -eq "Gemini Models" } | Select-Object -First 1
    if (-not $geminiGroup -and $groups.Count -gt 0) {
        $geminiGroup = $groups[0]
    }
    if (-not $geminiGroup) {
        [PSCustomObject]@{ Error = "Quota group not found in Antigravity response" } | ConvertTo-Json -Compress
        exit
    }

    $weekly = @($geminiGroup.buckets) | Where-Object { $_.window -eq "weekly" -or $_.bucketId -eq "gemini-weekly" } | Select-Object -First 1
    $five = @($geminiGroup.buckets) | Where-Object { $_.window -eq "5h" -or $_.bucketId -eq "gemini-5h" } | Select-Object -First 1

    $weeklyRemaining = $null
    $fiveRemaining = $null
    if ($weekly -and $null -ne $weekly.remainingFraction) {
        $weeklyRemaining = [Math]::Max(0.0, [Math]::Min(100.0, [Math]::Round([double]$weekly.remainingFraction * 100.0, 1)))
    }
    if ($five -and $null -ne $five.remainingFraction) {
        $fiveRemaining = [Math]::Max(0.0, [Math]::Min(100.0, [Math]::Round([double]$five.remainingFraction * 100.0, 1)))
        if ($five.disabled) {
            $fiveRemaining = 0.0
        }
    }

    $plan = $null
    try {
        if ($activeCandidate) {
            $activeScheme = if ($activeCandidate.PSObject.Properties['Scheme'] -and -not [string]::IsNullOrWhiteSpace([string]$activeCandidate.Scheme)) {
                ([string]$activeCandidate.Scheme).ToLowerInvariant()
            } else {
                'https'
            }
            $statusUrl = "${activeScheme}://127.0.0.1:$($activeCandidate.Port)/exa.language_server_pb.LanguageServerService/GetUserStatus"
            $statusHeaders = @{
                "x-codeium-csrf-token" = $activeCandidate.Csrf
                "x-antigravity-csrf-token" = $activeCandidate.Csrf
            }
            $statusResp = Invoke-RestMethod -Uri $statusUrl -Method Post -Headers $statusHeaders -Body "{}" -ContentType "application/json" -TimeoutSec 2 -ErrorAction Stop
            if ($statusResp -and $statusResp.userStatus) {
                if ($statusResp.userStatus.userTier -and -not [string]::IsNullOrWhiteSpace([string]$statusResp.userStatus.userTier.name)) {
                    $plan = [string]$statusResp.userStatus.userTier.name
                }
                elseif ($statusResp.userStatus.planStatus -and $statusResp.userStatus.planStatus.planInfo -and -not [string]::IsNullOrWhiteSpace([string]$statusResp.userStatus.planStatus.planInfo.planName)) {
                    $plan = [string]$statusResp.userStatus.planStatus.planInfo.planName
                }
            }
        }
    } catch {}

    if (-not $plan) {
        try {
            $vscdb = Join-Path $env:APPDATA "Antigravity IDE\User\globalStorage\state.vscdb"
            if (Test-Path -LiteralPath $vscdb) {
                $sig = @"
[System.Runtime.InteropServices.DllImport("winsqlite3.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
public static extern int sqlite3_open16(string filename, out System.IntPtr db);
[System.Runtime.InteropServices.DllImport("winsqlite3.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
public static extern int sqlite3_prepare16_v2(System.IntPtr db, string zSql, int nByte, out System.IntPtr ppStmt, System.IntPtr pzTail);
[System.Runtime.InteropServices.DllImport("winsqlite3.dll")]
public static extern int sqlite3_step(System.IntPtr pStmt);
[System.Runtime.InteropServices.DllImport("winsqlite3.dll")]
public static extern System.IntPtr sqlite3_column_text16(System.IntPtr pStmt, int iCol);
[System.Runtime.InteropServices.DllImport("winsqlite3.dll")]
public static extern int sqlite3_finalize(System.IntPtr pStmt);
[System.Runtime.InteropServices.DllImport("winsqlite3.dll")]
public static extern int sqlite3_close(System.IntPtr db);
"@
                if (-not ('WinSqlite_AGCmd' -as [type])) {
                    Add-Type -MemberDefinition $sig -Name "WinSqlite_AGCmd" -Namespace "Win32" -ErrorAction SilentlyContinue
                }
                if ('WinSqlite_AGCmd' -as [type]) {
                    $db = [System.IntPtr]::Zero
                    if ([Win32.WinSqlite_AGCmd]::sqlite3_open16($vscdb, [ref]$db) -eq 0) {
                        $stmt = [System.IntPtr]::Zero
                        $sql = "SELECT value FROM ItemTable WHERE key = 'antigravityUnifiedStateSync.userStatus'"
                        if ([Win32.WinSqlite_AGCmd]::sqlite3_prepare16_v2($db, $sql, -1, [ref]$stmt, [System.IntPtr]::Zero) -eq 0) {
                            if ([Win32.WinSqlite_AGCmd]::sqlite3_step($stmt) -eq 100) {
                                $ptr = [Win32.WinSqlite_AGCmd]::sqlite3_column_text16($stmt, 0)
                                $val = [System.Runtime.InteropServices.Marshal]::PtrToStringUni($ptr)
                                if ($val) {
                                    $d1 = [Convert]::FromBase64String($val)
                                    $str1 = [System.Text.Encoding]::ASCII.GetString($d1)
                                    $m = [regex]::Match($str1, "ogKi[A-Za-z0-9+/=]{40,}")
                                    if ($m.Success) {
                                        $d2 = [Convert]::FromBase64String($m.Value)
                                        $str2 = [System.Text.Encoding]::UTF8.GetString($d2)
                                        $planM = [regex]::Match($str2, "g1-[a-zA-Z0-9_-]+-tier.*?((?:Google AI|Google)[^\x00-\x1f\x7f-\xff]+)")
                                        if ($planM.Success) {
                                            $plan = $planM.Groups[1].Value
                                        }
                                    }
                                }
                            }
                            [void][Win32.WinSqlite_AGCmd]::sqlite3_finalize($stmt)
                        }
                        [void][Win32.WinSqlite_AGCmd]::sqlite3_close($db)
                    }
                }
            }
        } catch {}
    }
    if (-not $plan) { $plan = "Google AI Pro" }
    $extraQuotas = New-Object System.Collections.Generic.List[object]
    $otherGroups = @($groups) | Where-Object { $_ -ne $geminiGroup }
    foreach ($grp in $otherGroups) {
        $wBucket = @($grp.buckets) | Where-Object { $_.window -eq "weekly" -or $_.bucketId -like "*weekly*" } | Select-Object -First 1
        $fBucket = @($grp.buckets) | Where-Object { $_.window -eq "5h" -or $_.bucketId -like "*5h*" } | Select-Object -First 1
        $wRem = $null
        $fRem = $null
        if ($wBucket -and $null -ne $wBucket.remainingFraction) {
            $wRem = [Math]::Max(0.0, [Math]::Min(100.0, [Math]::Round([double]$wBucket.remainingFraction * 100.0, 1)))
        }
        if ($fBucket -and $null -ne $fBucket.remainingFraction) {
            $fRem = [Math]::Max(0.0, [Math]::Min(100.0, [Math]::Round([double]$fBucket.remainingFraction * 100.0, 1)))
            if ($fBucket.disabled) { $fRem = 0.0 }
        }
        $displayName = $grp.displayName
        if ($displayName -eq "Claude and GPT models") {
            $displayName = "Claude & GPT"
        }
        $fResetTime = $null
        if ($fBucket) { $fResetTime = [string]$fBucket.resetTime }
        $wResetTime = $null
        if ($wBucket) { $wResetTime = [string]$wBucket.resetTime }
        [void]$extraQuotas.Add([PSCustomObject]@{
            name = $displayName
            fiveHourRemainingPercent = $fRem
            weeklyRemainingPercent = $wRem
            fiveHourResetAt = $fResetTime
            weeklyResetAt = $wResetTime
            plan = $plan
        })
    }

    $fiveResetTime = $null
    if ($five) { $fiveResetTime = [string]$five.resetTime }
    $weeklyResetTime = $null
    if ($weekly) { $weeklyResetTime = [string]$weekly.resetTime }
    $extraArray = @($extraQuotas.ToArray())

    [PSCustomObject]@{
        fiveHourRemainingPercent = $fiveRemaining
        weeklyRemainingPercent = $weeklyRemaining
        fiveHourResetAt = $fiveResetTime
        weeklyResetAt = $weeklyResetTime
        plan = $plan
        extraQuotas = $extraArray
    } | ConvertTo-Json -Compress -Depth 5
}
catch {
    [PSCustomObject]@{ Error = $_.Exception.Message } | ConvertTo-Json -Compress
}
'@
}

function Get-DefaultCodexCommand {
    return @'
# TokenMonitorCodexQuotaCommandVersion=3
$authPath = "$env:USERPROFILE\.codex\auth.json"
if (-not (Test-Path -LiteralPath $authPath)) {
    [PSCustomObject]@{ Error = "No auth.json" } | ConvertTo-Json -Compress
    exit
}
try {
    $auth = Get-Content -LiteralPath $authPath -Raw | ConvertFrom-Json
    $token = $auth.tokens.access_token
    if (-not $token) {
        [PSCustomObject]@{ Error = "Not logged in" } | ConvertTo-Json -Compress
        exit
    }
    $headers = @{ Authorization = "Bearer $token"; "User-Agent" = "Mozilla/5.0" }
    $resp = Invoke-RestMethod -Uri "https://chatgpt.com/backend-api/wham/usage" -Headers $headers -ErrorAction Stop
    if ($resp) {
        $p = $resp.rate_limit.primary_window
        $s = $resp.rate_limit.secondary_window
        
        $fiveHourUsedPercent = $null
        $fiveHourResetAt = $null
        $weeklyUsedPercent = $null
        $weeklyResetAt = $null
        
        if ($null -ne $p) {
            $used = $p.used_percent
            $reset = $p.resets_at; if (-not $reset) { $reset = $p.reset_at }; if (-not $reset) { $reset = $p.resetsAt }
            if ($null -ne $p.limit_window_seconds -and $p.limit_window_seconds -gt 86400) {
                $weeklyUsedPercent = $used
                $weeklyResetAt = $reset
            } else {
                $fiveHourUsedPercent = $used
                $fiveHourResetAt = $reset
            }
        }
        
        if ($null -ne $s) {
            $used = $s.used_percent
            $reset = $s.resets_at; if (-not $reset) { $reset = $s.reset_at }; if (-not $reset) { $reset = $s.resetsAt }
            if ($null -ne $s.limit_window_seconds -and $s.limit_window_seconds -le 86400) {
                $fiveHourUsedPercent = $used
                $fiveHourResetAt = $reset
            } else {
                $weeklyUsedPercent = $used
                $weeklyResetAt = $reset
            }
        }
        
        $plan = if ($resp.plan_type) {
            switch ($resp.plan_type.ToString().ToLowerInvariant()) {
                'team' { 'ChatGPT Team' }
                'plus' { 'ChatGPT Plus' }
                'pro' { 'ChatGPT Pro' }
                'free' { 'ChatGPT Free' }
                'enterprise' { 'ChatGPT Enterprise' }
                default { "ChatGPT $($resp.plan_type)" }
            }
        } else {
            'ChatGPT Team'
        }

        [PSCustomObject]@{
            fiveHourUsedPercent = $fiveHourUsedPercent
            weeklyUsedPercent = $weeklyUsedPercent
            fiveHourResetAt = $fiveHourResetAt
            weeklyResetAt = $weeklyResetAt
            plan = $plan
        } | ConvertTo-Json -Compress
    } else {
        [PSCustomObject]@{ Error = "Empty API response" } | ConvertTo-Json -Compress
    }
} catch {
    [PSCustomObject]@{ Error = $_.Exception.Message } | ConvertTo-Json -Compress
}
'@
}

function Get-DefaultClaudeCommand {
    return @'
# TokenMonitorClaudeQuotaCommandVersion=9
[System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12

$claudeDir = if ($env:CLAUDE_CONFIG_DIR) {
    $env:CLAUDE_CONFIG_DIR
} else {
    Join-Path $env:USERPROFILE ".claude"
}
$credsPath = Join-Path $claudeDir ".credentials.json"

if (-not (Test-Path -LiteralPath $credsPath)) {
    throw "No .credentials.json"
}

function Get-ClaudeOauthProperty {
    param($Oauth, [string[]]$Names)

    foreach ($name in $Names) {
        if (Get-Member -InputObject $Oauth -Name $name -MemberType NoteProperty -ErrorAction SilentlyContinue) {
            return $Oauth.$name
        }
    }
    return $null
}

function Get-ClaudePlanName {
    param($Oauth)

    if (-not $Oauth) { return 'Claude Max (20x)' }
    $subType = Get-ClaudeOauthProperty -Oauth $Oauth -Names @("subscriptionType", "subscription_type")
    $rateTier = Get-ClaudeOauthProperty -Oauth $Oauth -Names @("rateLimitTier", "rate_limit_tier")
    if ($rateTier -like '*20x*') { return 'Claude Max (20x)' }
    if ($rateTier -like '*5x*') { return 'Claude Max (5x)' }
    if ($subType -eq 'max') { return 'Claude Max' }
    if ($subType -eq 'pro') { return 'Claude Pro' }
    if ($subType -eq 'team') { return 'Claude Team' }
    if ($subType) { return "Claude $($subType)" }
    return 'Claude Max (20x)'
}

function Read-ClaudeCredentials {
    $raw = [System.IO.File]::ReadAllText($credsPath, [System.Text.Encoding]::UTF8)
    return ($raw | ConvertFrom-Json)
}

function Save-ClaudeCredentialsCas {
    param(
        [Parameter(Mandatory = $true)][string]$PostedRefreshToken,
        [Parameter(Mandatory = $true)]$TokenResponse,
        [Parameter(Mandatory = $true)][int64]$NowMs
    )

    $latestCreds = Read-ClaudeCredentials
    if (-not $latestCreds -or -not $latestCreds.claudeAiOauth) {
        return $null
    }
    $latestOauth = $latestCreds.claudeAiOauth
    $diskRefresh = [string](Get-ClaudeOauthProperty -Oauth $latestOauth -Names @("refreshToken", "refresh_token"))
    if (-not [string]::IsNullOrWhiteSpace($diskRefresh) -and $diskRefresh -ne $PostedRefreshToken) {
        # Another process (e.g. Claude CLI) rotated credentials concurrently; adopt disk state without overwriting.
        return $latestOauth
    }

    $expiresInSec = 0.0
    if ($TokenResponse.PSObject.Properties['expires_in'] -and $null -ne $TokenResponse.expires_in) {
        [void][double]::TryParse([string]$TokenResponse.expires_in, [Globalization.NumberStyles]::Any, [Globalization.CultureInfo]::InvariantCulture, [ref]$expiresInSec)
    }
    $newExpiresAt = if ($expiresInSec -gt 0) { [int64]($NowMs + ($expiresInSec * 1000.0)) } else { 0L }
    $newRefresh = if ($TokenResponse.PSObject.Properties['refresh_token'] -and -not [string]::IsNullOrWhiteSpace([string]$TokenResponse.refresh_token)) {
        [string]$TokenResponse.refresh_token
    } else {
        $PostedRefreshToken
    }

    if ($latestOauth.PSObject.Properties['accessToken']) { $latestOauth.accessToken = [string]$TokenResponse.access_token }
    elseif ($latestOauth.PSObject.Properties['access_token']) { $latestOauth.access_token = [string]$TokenResponse.access_token }
    else { $latestOauth | Add-Member -NotePropertyName accessToken -NotePropertyValue ([string]$TokenResponse.access_token) }

    if ($latestOauth.PSObject.Properties['refreshToken']) { $latestOauth.refreshToken = $newRefresh }
    elseif ($latestOauth.PSObject.Properties['refresh_token']) { $latestOauth.refresh_token = $newRefresh }
    else { $latestOauth | Add-Member -NotePropertyName refreshToken -NotePropertyValue $newRefresh }

    if ($newExpiresAt -gt 0) {
        if ($latestOauth.PSObject.Properties['expiresAt']) { $latestOauth.expiresAt = $newExpiresAt }
        elseif ($latestOauth.PSObject.Properties['expires_at']) { $latestOauth.expires_at = $newExpiresAt }
        else { $latestOauth | Add-Member -NotePropertyName expiresAt -NotePropertyValue $newExpiresAt }
    }

    if ($TokenResponse.PSObject.Properties['refresh_token_expires_in'] -and $null -ne $TokenResponse.refresh_token_expires_in) {
        $rtExpSec = 0.0
        if ([double]::TryParse([string]$TokenResponse.refresh_token_expires_in, [Globalization.NumberStyles]::Any, [Globalization.CultureInfo]::InvariantCulture, [ref]$rtExpSec) -and $rtExpSec -gt 0) {
            $newRtExp = [int64]($NowMs + ($rtExpSec * 1000.0))
            if ($latestOauth.PSObject.Properties['refreshTokenExpiresAt']) { $latestOauth.refreshTokenExpiresAt = $newRtExp }
            elseif ($latestOauth.PSObject.Properties['refresh_token_expires_at']) { $latestOauth.refresh_token_expires_at = $newRtExp }
            else { $latestOauth | Add-Member -NotePropertyName refreshTokenExpiresAt -NotePropertyValue $newRtExp }
        }
    }

    if ($TokenResponse.PSObject.Properties['scope'] -and -not [string]::IsNullOrWhiteSpace([string]$TokenResponse.scope)) {
        $newScopes = @(([string]$TokenResponse.scope).Split(' ', [StringSplitOptions]::RemoveEmptyEntries))
        if ($latestOauth.PSObject.Properties['scopes']) { $latestOauth.scopes = $newScopes }
        else { $latestOauth | Add-Member -NotePropertyName scopes -NotePropertyValue $newScopes }
    }

    $outJson = $latestCreds | ConvertTo-Json -Compress -Depth 10
    $tmpPath = Join-Path $claudeDir (".credentials.tm_" + [Guid]::NewGuid().ToString("N") + ".tmp")
    try {
        [System.IO.File]::WriteAllText($tmpPath, $outJson, (New-Object System.Text.UTF8Encoding($false)))
        try {
            [System.IO.File]::Replace($tmpPath, $credsPath, $null, $true)
        }
        catch {
            [System.IO.File]::Copy($tmpPath, $credsPath, $true)
        }
    }
    finally {
        if (Test-Path -LiteralPath $tmpPath) {
            Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
        }
    }
    return $latestOauth
}

function Invoke-ClaudeOauthRefresh {
    param(
        [string]$PreviousAccessToken,
        [switch]$ForceRefresh
    )

    $mutex = New-Object System.Threading.Mutex($false, "Local\TokenMonitor_ClaudeOAuthRefresh")
    $acquired = $false
    try {
        try {
            $acquired = $mutex.WaitOne(5000)
        }
        catch [System.Threading.AbandonedMutexException] {
            $acquired = $true
        }
        if (-not $acquired) {
            throw "Timed out waiting for OAuth refresh mutex"
        }

        # Wait briefly if Claude CLI is actively holding its own refresh lock.
        $cliLockDir = Join-Path $claudeDir ".oauth_refresh.lock"
        for ($i = 0; $i -lt 4 -and (Test-Path -LiteralPath $cliLockDir); $i++) {
            Start-Sleep -Milliseconds 500
        }

        $credsNow = Read-ClaudeCredentials
        $oauthNow = if ($credsNow) { $credsNow.claudeAiOauth } else { $null }
        if (-not $oauthNow) {
            throw "No claudeAiOauth credentials"
        }

        $nowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
        $diskAccess = [string](Get-ClaudeOauthProperty -Oauth $oauthNow -Names @("accessToken", "access_token"))
        $diskExp = [int64]0
        $diskExpVal = Get-ClaudeOauthProperty -Oauth $oauthNow -Names @("expiresAt", "expires_at")
        if ($diskExpVal) { [void][int64]::TryParse([string]$diskExpVal, [ref]$diskExp) }

        if (-not [string]::IsNullOrWhiteSpace($diskAccess)) {
            if ($diskAccess -ne $PreviousAccessToken -and ($diskExp -le 0 -or $diskExp -gt $nowMs)) {
                return $oauthNow
            }
            if (-not $ForceRefresh -and $diskExp -gt $nowMs) {
                return $oauthNow
            }
        }

        $refreshToken = [string](Get-ClaudeOauthProperty -Oauth $oauthNow -Names @("refreshToken", "refresh_token"))
        if ([string]::IsNullOrWhiteSpace($refreshToken)) {
            throw "OAuth token is expired (no refreshToken)"
        }
        $rtExp = [int64]0
        $rtExpVal = Get-ClaudeOauthProperty -Oauth $oauthNow -Names @("refreshTokenExpiresAt", "refresh_token_expires_at")
        if ($rtExpVal) { [void][int64]::TryParse([string]$rtExpVal, [ref]$rtExp) }
        if ($rtExp -gt 0 -and $rtExp -le $nowMs) {
            throw "OAuth refresh token is expired"
        }

        $clientId = [string](Get-ClaudeOauthProperty -Oauth $oauthNow -Names @("clientId", "client_id"))
        if ([string]::IsNullOrWhiteSpace($clientId)) {
            $clientId = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"
        }
        $scopesRaw = Get-ClaudeOauthProperty -Oauth $oauthNow -Names @("scopes", "scope")
        $scopeStr = if ($scopesRaw -is [string]) {
            $scopesRaw
        } elseif ($null -ne $scopesRaw) {
            (@($scopesRaw) | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) }) -join ' '
        } else {
            ""
        }

        $bodyObj = [ordered]@{
            grant_type = "refresh_token"
            refresh_token = $refreshToken
            client_id = $clientId
        }
        if (-not [string]::IsNullOrWhiteSpace($scopeStr)) {
            $bodyObj["scope"] = $scopeStr
        }

        $refreshHeaders = @{
            "User-Agent" = "axios/1.15.2"
            "Accept" = "application/json"
        }

        try {
            $tokenResp = Invoke-RestMethod -Uri "https://platform.claude.com/v1/oauth/token" -Method Post -Headers $refreshHeaders -ContentType "application/json" -Body ($bodyObj | ConvertTo-Json -Compress) -TimeoutSec 8 -ErrorAction Stop
        }
        catch {
            # Recover gracefully if Claude CLI rotated the token concurrently right before our request.
            $afterCreds = $null
            try { $afterCreds = Read-ClaudeCredentials } catch {}
            $afterOauth = if ($afterCreds) { $afterCreds.claudeAiOauth } else { $null }
            if ($afterOauth) {
                $afterAccess = [string](Get-ClaudeOauthProperty -Oauth $afterOauth -Names @("accessToken", "access_token"))
                $afterExp = [int64]0
                $afterExpVal = Get-ClaudeOauthProperty -Oauth $afterOauth -Names @("expiresAt", "expires_at")
                if ($afterExpVal) { [void][int64]::TryParse([string]$afterExpVal, [ref]$afterExp) }
                $afterNowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
                if (-not [string]::IsNullOrWhiteSpace($afterAccess) -and $afterAccess -ne $PreviousAccessToken -and ($afterExp -le 0 -or $afterExp -gt $afterNowMs)) {
                    return $afterOauth
                }
            }
            throw
        }

        if (-not $tokenResp -or [string]::IsNullOrWhiteSpace([string]$tokenResp.access_token)) {
            throw "OAuth refresh response missing access_token"
        }

        $savedOauth = Save-ClaudeCredentialsCas -PostedRefreshToken $refreshToken -TokenResponse $tokenResp -NowMs ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
        if ($savedOauth) {
            return $savedOauth
        }
        return $oauthNow
    }
    finally {
        if ($acquired) {
            try { $mutex.ReleaseMutex() } catch {}
        }
        $mutex.Dispose()
    }
}

function Invoke-ClaudeUsage {
    param([string]$Token)

    $headers = @{
        Authorization = "Bearer $Token"
        "User-Agent" = "claude-code/2.1.331"
        "anthropic-beta" = "oauth-2025-04-20"
    }

    return Invoke-RestMethod -Uri "https://api.anthropic.com/api/oauth/usage" -Headers $headers -TimeoutSec 8 -ErrorAction Stop
}

$oauth = $null
try {
    $creds = Read-ClaudeCredentials
    $oauth = $creds.claudeAiOauth
    if (-not $oauth) {
        throw "No claudeAiOauth credentials"
    }

    $token = Get-ClaudeOauthProperty -Oauth $oauth -Names @("accessToken", "access_token")
    $nowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $expiresAt = [int64]0
    $expiresAtValue = Get-ClaudeOauthProperty -Oauth $oauth -Names @("expiresAt", "expires_at")
    if ($expiresAtValue) {
        [void][int64]::TryParse([string]$expiresAtValue, [ref]$expiresAt)
    }

    if (-not $token) {
        throw "OAuth token is missing"
    }
    if ($expiresAt -gt 0 -and $expiresAt -le $nowMs) {
        $oauth = Invoke-ClaudeOauthRefresh -PreviousAccessToken $token
        $token = Get-ClaudeOauthProperty -Oauth $oauth -Names @("accessToken", "access_token")
        if (-not $token) {
            throw "OAuth token is missing after refresh"
        }
    }

    try {
        $resp = Invoke-ClaudeUsage -Token $token
    }
    catch {
        $statusCode = $null
        if ($_.Exception -is [System.Net.WebException] -and $null -ne $_.Exception.Response) {
            try { $statusCode = [int]$_.Exception.Response.StatusCode } catch {}
        }
        if ($statusCode -eq 401) {
            $oauth = Invoke-ClaudeOauthRefresh -PreviousAccessToken $token -ForceRefresh
            $token = Get-ClaudeOauthProperty -Oauth $oauth -Names @("accessToken", "access_token")
            $resp = Invoke-ClaudeUsage -Token $token
        } else {
            throw
        }
    }

    if ($resp) {
        $plan = Get-ClaudePlanName -Oauth $oauth

        $f = $resp.five_hour
        $w = $resp.seven_day
        $fReset = $f.resets_at
        if (-not $fReset) { $fReset = $f.reset_at }
        if (-not $fReset) { $fReset = $f.resetsAt }
        $wReset = $w.resets_at
        if (-not $wReset) { $wReset = $w.reset_at }
        if (-not $wReset) { $wReset = $w.resetsAt }
        $extraQuotas = New-Object System.Collections.Generic.List[object]
        if ($resp.limits) {
            $scopedLimits = @($resp.limits) | Where-Object {
                $_.scope -and $_.scope.model -and -not [string]::IsNullOrWhiteSpace($_.scope.model.display_name)
            }
            $grouped = $scopedLimits | Group-Object { $_.scope.model.display_name }
            foreach ($g in $grouped) {
                $mName = $g.Name
                $fLimit = @($g.Group) | Where-Object { $_.group -eq 'session' -or $_.kind -like '*session*' -or $_.kind -like '*5h*' } | Select-Object -First 1
                $wLimit = @($g.Group) | Where-Object { $_.group -eq 'weekly' -or $_.kind -like '*week*' } | Select-Object -First 1
                if (-not $wLimit -and @($g.Group).Count -gt 0) { $wLimit = $g.Group[0] }

                $fRem = $null
                $fR = $null
                if ($fLimit -and $null -ne $fLimit.percent) {
                    $fRem = [Math]::Max(0.0, [Math]::Round(100.0 - [double]$fLimit.percent, 1))
                    $fR = if ($fLimit.resets_at) { $fLimit.resets_at } else { $fLimit.reset_at }
                }

                $wRem = $null
                $wR = $null
                if ($wLimit -and $null -ne $wLimit.percent) {
                    $wRem = [Math]::Max(0.0, [Math]::Round(100.0 - [double]$wLimit.percent, 1))
                    $wR = if ($wLimit.resets_at) { $wLimit.resets_at } else { $wLimit.reset_at }
                }

                [void]$extraQuotas.Add([PSCustomObject]@{
                    name = $mName
                    fiveHourRemainingPercent = $fRem
                    weeklyRemainingPercent = $wRem
                    fiveHourResetAt = $fR
                    weeklyResetAt = $wR
                    plan = $plan
                })
            }
        }
        $extraArray = @($extraQuotas.ToArray())
        [PSCustomObject]@{
            fiveHourUsedPercent = $f.utilization
            weeklyUsedPercent = $w.utilization
            fiveHourResetAt = $fReset
            weeklyResetAt = $wReset
            plan = $plan
            extraQuotas = $extraArray
        } | ConvertTo-Json -Compress -Depth 5
    } else {
        [PSCustomObject]@{ Error = "Empty API response" } | ConvertTo-Json -Compress
    }
}
catch {
    $cliError = $_.Exception.Message
    try {
        $appDir = Join-Path $env:APPDATA 'TokenMonitor'
        $helperPath = Join-Path $appDir 'claude-cookie-helper.cs'
        $cachePath = Join-Path $appDir 'claude-sessionkey.cache'
        $sessionKey = $null
        if (Test-Path $helperPath) {
            if (-not ('ClaudeCookieReader' -as [type])) { Add-Type -Path $helperPath -ErrorAction SilentlyContinue }
            try { $sessionKey = [ClaudeCookieReader]::ExtractSessionKeyFromAnySource() } catch { $sessionKey = $null }
            if ($sessionKey) { $sessionKey | Out-File $cachePath -Encoding UTF8 -NoNewline }
        }
        if (-not $sessionKey -and (Test-Path $cachePath)) { $sessionKey = (Get-Content $cachePath -Raw).Trim() }
        if (-not $sessionKey) { throw "No sessionKey (close Claude app/Edge once to allow extraction)" }
        $h = @{ Cookie = "sessionKey=$sessionKey"; 'User-Agent' = 'Mozilla/5.0'; Accept = 'application/json' }
        $orgs = Invoke-RestMethod -Uri 'https://claude.ai/api/organizations' -Headers $h -ErrorAction Stop
        $uuid = $orgs[0].uuid
        if (-not $uuid) { throw "No org UUID" }
        $u = Invoke-RestMethod -Uri "https://claude.ai/api/organizations/$uuid/usage" -Headers $h -ErrorAction Stop
        $f = $u.five_hour; if (-not $f) { $f = $u.fiveHour }
        $w = $u.seven_day; if (-not $w) { $w = $u.sevenDay }
        if (-not $f -and $u.usage) { $f = $u.usage.five_hour; $w = $u.usage.seven_day }
        $fR = $f.resets_at; if (-not $fR) { $fR = $f.reset_at }
        $wR = $w.resets_at; if (-not $wR) { $wR = $w.reset_at }

        $fallbackPlan = Get-ClaudePlanName -Oauth $oauth
        $extraQuotas = New-Object System.Collections.Generic.List[object]
        if ($u.limits) {
            $scopedLimits = @($u.limits) | Where-Object {
                $_.scope -and $_.scope.model -and -not [string]::IsNullOrWhiteSpace($_.scope.model.display_name)
            }
            $grouped = $scopedLimits | Group-Object { $_.scope.model.display_name }
            foreach ($g in $grouped) {
                $mName = $g.Name
                $wLimit = @($g.Group) | Where-Object { $_.group -eq 'weekly' -or $_.kind -like '*week*' } | Select-Object -First 1
                if (-not $wLimit -and @($g.Group).Count -gt 0) { $wLimit = $g.Group[0] }
                $wRem = $null
                $wR = $null
                if ($wLimit -and $null -ne $wLimit.percent) {
                    $wRem = [Math]::Max(0.0, [Math]::Round(100.0 - [double]$wLimit.percent, 1))
                    $wR = if ($wLimit.resets_at) { $wLimit.resets_at } else { $wLimit.reset_at }
                }
                [void]$extraQuotas.Add([PSCustomObject]@{
                    name = $mName
                    fiveHourRemainingPercent = $null
                    weeklyRemainingPercent = $wRem
                    fiveHourResetAt = $null
                    weeklyResetAt = $wR
                    plan = $fallbackPlan
                })
            }
        }
        $extraArray = @($extraQuotas.ToArray())
        [PSCustomObject]@{ fiveHourUsedPercent = $f.utilization; weeklyUsedPercent = $w.utilization; fiveHourResetAt = $fR; weeklyResetAt = $wR; plan = $fallbackPlan; extraQuotas = $extraArray } | ConvertTo-Json -Compress -Depth 5
    }
    catch {
        [PSCustomObject]@{ Error = "CLI: $cliError | App: $($_.Exception.Message)" } | ConvertTo-Json -Compress
    }
}
'@
}

function Get-ClaudeCookieHelperCs {
    return @'
// TokenMonitor Claude Cookie Helper v4
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Security.Cryptography;
using Microsoft.Win32.SafeHandles;

public class ClaudeCookieReader
{
    // ===== DPAPI =====
    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Auto)]
    private static extern bool CryptUnprotectData(
        ref DATA_BLOB pDataIn, string szDataDescr,
        ref DATA_BLOB pOptionalEntropy, IntPtr pvReserved,
        ref CRYPTPROTECT_PROMPTSTRUCT pPromptStruct,
        int dwFlags, ref DATA_BLOB pDataOut);

    [StructLayout(LayoutKind.Sequential)]
    private struct DATA_BLOB { public int cbData; public IntPtr pbData; }

    [StructLayout(LayoutKind.Sequential)]
    private struct CRYPTPROTECT_PROMPTSTRUCT { public int cbSize; public int dwPromptFlags; public IntPtr hwndApp; public string szPrompt; }

    private static byte[] DPAPI_Unprotect(byte[] data)
    {
        GCHandle h = GCHandle.Alloc(data, GCHandleType.Pinned);
        try
        {
            DATA_BLOB inBlob = new DATA_BLOB();
            inBlob.cbData = data.Length;
            inBlob.pbData = h.AddrOfPinnedObject();
            DATA_BLOB outBlob = new DATA_BLOB();
            CRYPTPROTECT_PROMPTSTRUCT ps = new CRYPTPROTECT_PROMPTSTRUCT();
            if (!CryptUnprotectData(ref inBlob, null, ref inBlob, IntPtr.Zero, ref ps, 1, ref outBlob))
                return null;
            byte[] result = new byte[outBlob.cbData];
            Marshal.Copy(outBlob.pbData, result, 0, outBlob.cbData);
            Marshal.FreeHGlobal(outBlob.pbData);
            return result;
        }
        finally { h.Free(); }
    }

    // ===== BCrypt (AES-GCM) =====
    [DllImport("bcrypt.dll")]
    private static extern uint BCryptOpenAlgorithmProvider(out IntPtr phAlgorithm, [MarshalAs(UnmanagedType.LPWStr)] string pszAlgId, [MarshalAs(UnmanagedType.LPWStr)] string pszImplementation, uint dwFlags);

    [DllImport("bcrypt.dll")]
    private static extern uint BCryptSetProperty(IntPtr hObject, [MarshalAs(UnmanagedType.LPWStr)] string pszProperty, byte[] pbInput, int cbInput, int dwFlags);

    [DllImport("bcrypt.dll")]
    private static extern uint BCryptGenerateSymmetricKey(IntPtr hAlgorithm, out IntPtr phKey, IntPtr pbKeyObject, int cbKeyObject, byte[] pbSecret, int cbSecret, uint dwFlags);

    [DllImport("bcrypt.dll")]
    private static extern uint BCryptDecrypt(IntPtr hKey, byte[] pbInput, int cbInput, IntPtr pPaddingInfo, byte[] pbIV, int cbIV, byte[] pbOutput, int cbOutput, out int pcbResult, int dwFlags);

    [DllImport("bcrypt.dll")]
    private static extern uint BCryptDestroyKey(IntPtr hKey);

    [DllImport("bcrypt.dll")]
    private static extern uint BCryptCloseAlgorithmProvider(IntPtr hAlgorithm, uint dwFlags);

    private const uint BCRYPT_CHAIN_MODE_GCM = 0x00000007;
    private const int BCRYPT_AUTH_TAG_LENGTH = 0x00000010;

    private static byte[] AES_GCM_Decrypt(byte[] key, byte[] nonce, byte[] ciphertext, byte[] tag)
    {
        IntPtr hAlg;
        if (BCryptOpenAlgorithmProvider(out hAlg, "AES", null, 0) != 0) return null;
        try
        {
            byte[] mode = BitConverter.GetBytes(BCRYPT_CHAIN_MODE_GCM);
            if (BCryptSetProperty(hAlg, "ChainingMode", mode, mode.Length, 0) != 0) return null;

            IntPtr hKey;
            if (BCryptGenerateSymmetricKey(hAlg, out hKey, IntPtr.Zero, 0, key, key.Length, 0) != 0) return null;
            try
            {
                // Authenticated cipher structure: nonce(12) + tag(16) at end
                // BCrypt expects: pbIV points to nonce, tag is in padding info
                // We use the simpler approach: combine into BCRYPT_AUTHENTICATED_CIPHER_MODE
                // But that's complex. Instead, use the Chromium v10+ format:
                // encrypted = version(3) + nonce(12) + ciphertext + tag(16)
                // We already have nonce, ciphertext, and tag separated.

                // Build the auth info structure manually
                // BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO:
                //   cbSize (4), dwInfoVersion (4), pbNonce (8), cbNonce (4), pbTag (8), cbTag (4), ...
                int structSize = 56; // sizeof(BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO) on x64
                byte[] authInfo = new byte[structSize];
                BitConverter.GetBytes(structSize).CopyTo(authInfo, 0);
                BitConverter.GetBytes(1).CopyTo(authInfo, 4); // version
                GCHandle hNonce = GCHandle.Alloc(nonce, GCHandleType.Pinned);
                GCHandle hTag = GCHandle.Alloc(tag, GCHandleType.Pinned);
                try
                {
                    BitConverter.GetBytes(hNonce.AddrOfPinnedObject().ToInt64()).CopyTo(authInfo, 8);
                    BitConverter.GetBytes(nonce.Length).CopyTo(authInfo, 16);
                    BitConverter.GetBytes(hTag.AddrOfPinnedObject().ToInt64()).CopyTo(authInfo, 24);
                    BitConverter.GetBytes(tag.Length).CopyTo(authInfo, 32);

                    IntPtr pAuthInfo = Marshal.AllocHGlobal(structSize);
                    try
                    {
                        Marshal.Copy(authInfo, 0, pAuthInfo, structSize);
                        byte[] output = new byte[ciphertext.Length];
                        int resultLen;
                        uint status = BCryptDecrypt(hKey, ciphertext, ciphertext.Length, pAuthInfo, null, 0, output, output.Length, out resultLen, 0);
                        if (status != 0) return null;
                        return output;
                    }
                    finally { Marshal.FreeHGlobal(pAuthInfo); }
                }
                finally { hNonce.Free(); hTag.Free(); }
            }
            finally { BCryptDestroyKey(hKey); }
        }
        finally { BCryptCloseAlgorithmProvider(hAlg, 0); }
    }

    // ===== Byte Search =====
    private static int FindBytes(byte[] haystack, byte[] needle, int start)
    {
        for (int i = start; i <= haystack.Length - needle.Length; i++)
        {
            bool found = true;
            for (int j = 0; j < needle.Length; j++)
            {
                if (haystack[i + j] != needle[j]) { found = false; break; }
            }
            if (found) return i;
        }
        return -1;
    }

    // ===== Cookie Extraction from a single user-data directory =====
    private static string TryExtractFromUserData(string userDataPath, string profileName)
    {
        try
        {
            // 1. Read encrypted_key from Local State
            string localStatePath = Path.Combine(userDataPath, "Local State");
            if (!File.Exists(localStatePath)) return null;

            string json = File.ReadAllText(localStatePath);
            string keyField = "\"encrypted_key\":\"";
            int idx = json.IndexOf(keyField);
            if (idx < 0) return null;
            idx += keyField.Length;
            int end = json.IndexOf('"', idx);
            if (end < 0) return null;
            string encryptedKeyB64 = json.Substring(idx, end - idx);

            byte[] encryptedKey = Convert.FromBase64String(encryptedKeyB64);
            if (encryptedKey.Length < 5) return null;
            byte[] keyPlain = DPAPI_Unprotect(encryptedKey);
            if (keyPlain == null || keyPlain.Length != 32) return null;

            // 2. Read cookie DB
            string cookieDbPath = Path.Combine(userDataPath, profileName, "Network", "Cookies");
            if (!File.Exists(cookieDbPath)) return null;

            byte[] dbData;
            try { dbData = File.ReadAllBytes(cookieDbPath); }
            catch
            {
                string tmpPath = Path.GetTempFileName();
                try
                {
                    using (var src = new FileStream(cookieDbPath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                    using (var dst = File.Create(tmpPath)) { src.CopyTo(dst); }
                    dbData = File.ReadAllBytes(tmpPath);
                }
                catch { return null; }
                finally { try { File.Delete(tmpPath); } catch { } }
            }

            // 3. Find sessionKey cookie for claude.ai
            return SearchSessionKeyInDb(dbData, keyPlain);
        }
        catch { return null; }
    }

    private static string SearchSessionKeyInDb(byte[] dbData, byte[] keyPlain)
    {
        byte[] hostBytes = Encoding.UTF8.GetBytes("claude.ai");
        byte[] nameBytes = Encoding.UTF8.GetBytes("sessionKey");

        int searchPos = 0;
        while (true)
        {
            int hostPos = FindBytes(dbData, hostBytes, searchPos);
            if (hostPos < 0) break;
            searchPos = hostPos + 1;

            int regionStart = Math.Max(0, hostPos - 200);
            int nameRelPos = FindBytes(dbData, nameBytes, regionStart);
            if (nameRelPos < 0 || nameRelPos > hostPos + 600) continue;

            int afterName = nameRelPos + nameBytes.Length;
            byte[] v10prefix = { (byte)'v', (byte)'1', (byte)'0' };
            int encStart = FindBytes(dbData, v10prefix, afterName);
            if (encStart < 0 || encStart > afterName + 2000) continue;

            for (int totalBlobLen = 100; totalBlobLen <= 2048; totalBlobLen += 32)
            {
                if (encStart + 3 + totalBlobLen > dbData.Length) break;
                byte[] blob = new byte[totalBlobLen];
                Array.Copy(dbData, encStart + 3, blob, 0, totalBlobLen);
                if (blob.Length < 28) continue;

                byte[] nonce = new byte[12];
                byte[] tag = new byte[16];
                byte[] ct = new byte[blob.Length - 28];
                Array.Copy(blob, 0, nonce, 0, 12);
                Array.Copy(blob, blob.Length - 16, tag, 0, 16);
                Array.Copy(blob, 12, ct, 0, ct.Length);

                byte[] decrypted = AES_GCM_Decrypt(keyPlain, nonce, ct, tag);
                if (decrypted != null)
                {
                    string result = Encoding.UTF8.GetString(decrypted).TrimEnd('\0');
                    if (result.Length > 10 && result.StartsWith("sk-ant-sid01-"))
                        return result;
                }
            }
        }
        return null;
    }

    // ===== Main Entry Point: search Claude app first, then Edge, then Chrome =====
    public static string ExtractSessionKey(string edgeUserDataPath, string profileName)
    {
        // Kept for backward compatibility - delegates to TryExtractFromUserData
        return TryExtractFromUserData(edgeUserDataPath, profileName);
    }

    // ===== Search all known browser/app locations for the sessionKey =====
    public static string ExtractSessionKeyFromAnySource()
    {
        string localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);

        // 1. Claude desktop app (%LOCALAPPDATA%\Claude-Data\claude_* and legacy MSIX Packages\Claude_*\LocalCache\Roaming\Claude)
        try
        {
            string claudeDataDir = Path.Combine(localAppData, "Claude-Data");
            if (Directory.Exists(claudeDataDir))
            {
                foreach (string dir in Directory.GetDirectories(claudeDataDir, "claude_*"))
                {
                    string result = TryExtractFromUserData(dir, "");
                    if (!string.IsNullOrEmpty(result)) return result;
                }
            }
        }
        catch { }
        try
        {
            string packagesDir = Path.Combine(localAppData, "Packages");
            if (Directory.Exists(packagesDir))
            {
                foreach (string dir in Directory.GetDirectories(packagesDir, "Claude_*"))
                {
                    string claudeAppData = Path.Combine(dir, "LocalCache", "Roaming", "Claude");
                    if (Directory.Exists(claudeAppData))
                    {
                        // Claude app stores cookies directly in <appData>/Network/Cookies (no profile subfolder)
                        string result = TryExtractFromUserData(claudeAppData, "");
                        if (!string.IsNullOrEmpty(result)) return result;
                    }
                }
            }
        }
        catch { }

        // 2. Edge browser
        try
        {
            string edgeDir = Path.Combine(localAppData, "Microsoft", "Edge", "User Data");
            if (Directory.Exists(edgeDir))
            {
                foreach (string p in new[] { "Default", "Profile 1", "Profile 2", "Profile 3" })
                {
                    string result = TryExtractFromUserData(edgeDir, p);
                    if (!string.IsNullOrEmpty(result)) return result;
                }
            }
        }
        catch { }

        // 3. Chrome browser
        try
        {
            string chromeDir = Path.Combine(localAppData, "Google", "Chrome", "User Data");
            if (Directory.Exists(chromeDir))
            {
                foreach (string p in new[] { "Default", "Profile 1", "Profile 2", "Profile 3" })
                {
                    string result = TryExtractFromUserData(chromeDir, p);
                    if (!string.IsNullOrEmpty(result)) return result;
                }
            }
        }
        catch { }

        return null;
    }
}
'@
}

function Save-ClaudeCookieHelper {
    $appDir = Get-TokenMonitorAppDir
    $helperPath = Join-Path $appDir 'claude-cookie-helper.cs'
    $csCode = Get-ClaudeCookieHelperCs
    $versionLine = ($csCode -split "`n")[0].Trim()
    $needsSave = $true
    if (Test-Path $helperPath) {
        $existing = (Get-Content $helperPath -TotalCount 1).Trim()
        if ($existing -eq $versionLine) { $needsSave = $false }
    }
    if ($needsSave) {
        $csCode | Set-Content -LiteralPath $helperPath -Encoding UTF8 | Out-Null
    }
}

function New-DefaultTokenSettings {
    $defaultGeminiCommand = Get-DefaultAntigravityCommand
    $defaultCodexCommand = Get-DefaultCodexCommand
    $defaultClaudeCommand = Get-DefaultClaudeCommand
    Save-ClaudeCookieHelper

    return [ordered]@{
        RefreshSeconds = 60
        MaxFileSizeMB = 20
        ShowStatusStrip = $true
        Providers = @(
            (New-ProviderConfig `
                -Id 'antigravity' `
                -Name 'Antigravity' `
                -Enabled $true `
                -ScanRoots @(
                    '%APPDATA%\Google\Antigravity',
                    '%LOCALAPPDATA%\Google\Antigravity',
                    '%APPDATA%\Antigravity'
                ) `
                -Command $defaultGeminiCommand),
            (New-ProviderConfig `
                -Id 'codex' `
                -Name 'Codex / ChatGPT' `
                -Enabled $true `
                -ScanRoots @(
                    '%USERPROFILE%\.codex\sessions',
                    '%USERPROFILE%\.codex\session_index.jsonl'
                ) `
                -Command $defaultCodexCommand),
            (New-ProviderConfig `
                -Id 'claude' `
                -Name 'Claude Code' `
                -Enabled $true `
                -ScanRoots @(
                    '%USERPROFILE%\.claude\projects',
                    '%USERPROFILE%\.claude\sessions'
                ) `
                -Command $defaultClaudeCommand)
        )
    }
}

function Save-TokenMonitorSettings {
    param(
        [Parameter(Mandatory = $true)]$Settings,
        [string]$Path = (Get-TokenMonitorSettingsPath)
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        $Path = Get-TokenMonitorSettingsPath
    }

    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }

    $json = $Settings | ConvertTo-Json -Depth 12
    Set-Content -LiteralPath $Path -Value $json -Encoding UTF8 | Out-Null
}

function Read-TokenMonitorSettings {
    param([string]$Path = (Get-TokenMonitorSettingsPath))

    if ([string]::IsNullOrWhiteSpace($Path)) {
        $Path = Get-TokenMonitorSettingsPath
    }

    Save-ClaudeCookieHelper

    $defaultGeminiCommand = Get-DefaultAntigravityCommand
    $defaultCodexCommand = Get-DefaultCodexCommand
    $defaultClaudeCommand = Get-DefaultClaudeCommand

    if (-not (Test-Path -LiteralPath $Path)) {
        $settings = New-DefaultTokenSettings
        Save-TokenMonitorSettings -Settings $settings -Path $Path
        return $settings
    }

    try {
        $settings = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    catch {
        $backup = "$Path.broken-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
        Copy-Item -LiteralPath $Path -Destination $backup -Force
        $settings = New-DefaultTokenSettings
        Save-TokenMonitorSettings -Settings $settings -Path $Path
        return $settings
    }

    $migrated = $false

    if (-not (Get-Member -InputObject $settings -Name RefreshSeconds -MemberType NoteProperty -ErrorAction SilentlyContinue)) {
        $settings | Add-Member -NotePropertyName RefreshSeconds -NotePropertyValue 60
        $migrated = $true
    }
    elseif ([int]$settings.RefreshSeconds -eq 600) {
        $settings.RefreshSeconds = 60
        $migrated = $true
    }
    if (-not (Get-Member -InputObject $settings -Name MaxFileSizeMB -MemberType NoteProperty -ErrorAction SilentlyContinue)) {
        $settings | Add-Member -NotePropertyName MaxFileSizeMB -NotePropertyValue 20
    }
    if (-not (Get-Member -InputObject $settings -Name ShowStatusStrip -MemberType NoteProperty -ErrorAction SilentlyContinue)) {
        $settings | Add-Member -NotePropertyName ShowStatusStrip -NotePropertyValue $true
    }

    # Remove the old antigravity-client provider if present (merging it back to antigravity)
    $filteredProviders = New-Object System.Collections.Generic.List[object]
    foreach ($p in $settings.Providers) {
        if ($p.Id -ne 'antigravity-client') {
            [void]$filteredProviders.Add($p)
        } else {
            $migrated = $true
        }
    }
    $settings.Providers = [object[]]($filteredProviders.ToArray())

    foreach ($provider in $settings.Providers) {
        if ($provider.Id -eq 'antigravity' -and $provider.Name -ne 'Antigravity') {
            $provider.Name = 'Antigravity'
            $migrated = $true
        }
        if (-not (Get-Member -InputObject $provider -Name FilePatterns -MemberType NoteProperty -ErrorAction SilentlyContinue)) {
            $provider | Add-Member -NotePropertyName FilePatterns -NotePropertyValue @('*.jsonl', '*.json')
            $migrated = $true
        }
        if (-not (Get-Member -InputObject $provider -Name Enabled -MemberType NoteProperty -ErrorAction SilentlyContinue)) {
            $provider | Add-Member -NotePropertyName Enabled -NotePropertyValue $true
            $migrated = $true
        }
        if (-not (Get-Member -InputObject $provider -Name Command -MemberType NoteProperty -ErrorAction SilentlyContinue)) {
            $defaultCmd = if ($provider.Id -eq 'antigravity') { $defaultGeminiCommand } elseif ($provider.Id -eq 'codex') { $defaultCodexCommand } elseif ($provider.Id -eq 'claude') { $defaultClaudeCommand } else { '' }
            $provider | Add-Member -NotePropertyName Command -NotePropertyValue $defaultCmd
            $migrated = $true
        }
        else {
            if ($provider.Id -eq 'antigravity') {
                $agCmd = [string]$provider.Command
                $agVerMatch = [regex]::Match($agCmd, 'TokenMonitorAntigravityQuotaCommandVersion=(\d+)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
                $agVer = if ($agVerMatch.Success) { [int]$agVerMatch.Groups[1].Value } else { 0 }
                if ([string]::IsNullOrWhiteSpace($agCmd) -or $agCmd.IndexOf('gemini.google.com/usage', [StringComparison]::OrdinalIgnoreCase) -ge 0 -or $agCmd.IndexOf('v1internal:retrieveUserQuota', [StringComparison]::OrdinalIgnoreCase) -ge 0 -or $agCmd.IndexOf('RetrieveUserQuotaSummary', [StringComparison]::OrdinalIgnoreCase) -lt 0 -or $agVer -lt 11) {
                    $provider.Command = $defaultGeminiCommand
                    $migrated = $true
                }
            }
            elseif ($provider.Id -eq 'codex' -and
                ([string]::IsNullOrWhiteSpace($provider.Command) -or
                 ([string]$provider.Command).IndexOf('TokenMonitorCodexQuotaCommandVersion=3', [StringComparison]::OrdinalIgnoreCase) -lt 0)) {
                $provider.Command = $defaultCodexCommand
                $migrated = $true
            }
            elseif ($provider.Id -eq 'claude' -and [string]::IsNullOrWhiteSpace($provider.Command)) {
                $provider.Command = $defaultClaudeCommand
                $migrated = $true
            }
            elseif ($provider.Id -eq 'claude' -and
                ([string]$provider.Command).IndexOf('https://api.anthropic.com/api/oauth/usage', [StringComparison]::OrdinalIgnoreCase) -ge 0 -and
                (([string]$provider.Command).IndexOf('fiveHourResetAt', [StringComparison]::OrdinalIgnoreCase) -lt 0 -or
                ([string]$provider.Command).IndexOf('TokenMonitorClaudeQuotaCommandVersion=9', [StringComparison]::OrdinalIgnoreCase) -lt 0)) {
                $provider.Command = $defaultClaudeCommand
                $migrated = $true
            }
        }
        if (-not (Get-Member -InputObject $provider -Name CommandTimeoutSeconds -MemberType NoteProperty -ErrorAction SilentlyContinue)) {
            $provider | Add-Member -NotePropertyName CommandTimeoutSeconds -NotePropertyValue 15
            $migrated = $true
        }
    }

    if ($migrated) {
        Save-TokenMonitorSettings -Settings $settings -Path $Path
    }

    return $settings
}

function Expand-TokenMonitorPath {
    param([Parameter(Mandatory = $true)][string]$Path)

    $expanded = [Environment]::ExpandEnvironmentVariables($Path.Trim())
    if ($expanded -eq '~') {
        return $HOME
    }
    if ($expanded.StartsWith('~\') -or $expanded.StartsWith('~/')) {
        return (Join-Path $HOME $expanded.Substring(2))
    }
    return $expanded
}

function ConvertTo-TokenDateTime {
    param($Value)

    if ($null -eq $Value) {
        return $null
    }

    if ($Value -is [DateTime]) {
        return $Value.ToUniversalTime()
    }

    $text = [string]$Value
    if ([string]::IsNullOrWhiteSpace($text)) {
        return $null
    }

    $jsonDateMatch = [regex]::Match($text, '^/Date\((?<ms>-?\d+)(?:[+-]\d+)?\)/$')
    if ($jsonDateMatch.Success) {
        try {
            return [DateTimeOffset]::FromUnixTimeMilliseconds([int64]$jsonDateMatch.Groups['ms'].Value).UtcDateTime
        }
        catch {
            return $null
        }
    }

    $number = 0.0
    if ([double]::TryParse($text, [Globalization.NumberStyles]::Any, [Globalization.CultureInfo]::InvariantCulture, [ref]$number)) {
        try {
            if ($number -gt 999999999999) {
                return [DateTimeOffset]::FromUnixTimeMilliseconds([int64]$number).UtcDateTime
            }
            if ($number -gt 999999999) {
                return [DateTimeOffset]::FromUnixTimeSeconds([int64]$number).UtcDateTime
            }
        }
        catch {
            return $null
        }
    }

    $parsed = [DateTimeOffset]::MinValue
    if ([DateTimeOffset]::TryParse($text, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeLocal, [ref]$parsed)) {
        return $parsed.UtcDateTime
    }

    return $null
}

function ConvertTo-TokenIsoDateTimeString {
    param($Value)

    $dt = ConvertTo-TokenDateTime -Value $Value
    if ($null -eq $dt) {
        return $null
    }
    return ([DateTime]$dt).ToUniversalTime().ToString('o')
}

function Get-ObjectProperties {
    param($Value)

    if ($null -eq $Value) {
        return @()
    }

    if ($Value -is [System.Collections.IDictionary]) {
        $pairs = @()
        foreach ($key in $Value.Keys) {
            $pairs += [pscustomobject]@{ Name = [string]$key; Value = $Value[$key] }
        }
        return $pairs
    }

    if ($Value -is [pscustomobject]) {
        return @($Value.PSObject.Properties | Where-Object { $_.MemberType -eq 'NoteProperty' })
    }

    return @()
}

function Get-PropertyByNames {
    param(
        [Parameter(Mandatory = $true)]$Object,
        [Parameter(Mandatory = $true)][string[]]$Names
    )

    $props = Get-ObjectProperties -Value $Object
    foreach ($name in $Names) {
        $prop = $props | Where-Object { $_.Name -ceq $name } | Select-Object -First 1
        if ($null -ne $prop) {
            return $prop.Value
        }
    }

    foreach ($name in $Names) {
        $prop = $props | Where-Object { $_.Name -ieq $name } | Select-Object -First 1
        if ($null -ne $prop) {
            return $prop.Value
        }
    }

    return $null
}

function ConvertTo-TokenNumber {
    param($Value)

    if ($null -eq $Value) {
        return 0L
    }

    $text = [string]$Value
    if ([string]::IsNullOrWhiteSpace($text)) {
        return 0L
    }

    $number = 0.0
    if ([double]::TryParse($text, [Globalization.NumberStyles]::Any, [Globalization.CultureInfo]::InvariantCulture, [ref]$number)) {
        if ($number -lt 0) {
            return 0L
        }
        return [int64][Math]::Round($number)
    }

    return 0L
}

function ConvertTo-TokenDoubleOrNull {
    param($Value)

    if ($null -eq $Value) {
        return $null
    }

    $text = [string]$Value
    if ([string]::IsNullOrWhiteSpace($text)) {
        return $null
    }

    $number = 0.0
    if ([double]::TryParse($text, [Globalization.NumberStyles]::Any, [Globalization.CultureInfo]::InvariantCulture, [ref]$number)) {
        return $number
    }

    return $null
}

function ConvertTo-ResetHoursOrNull {
    param(
        $Value,
        [Parameter(Mandatory = $true)][DateTime]$NowUtc
    )

    if ($null -eq $Value) {
        return $null
    }

    $number = ConvertTo-TokenDoubleOrNull -Value $Value
    if ($null -ne $number) {
        return [Math]::Max(0.0, [double]$number)
    }

    $resetAtUtc = ConvertTo-TokenDateTime -Value $Value
    if ($null -eq $resetAtUtc) {
        return $null
    }

    return [Math]::Max(0.0, (([DateTime]$resetAtUtc) - $NowUtc).TotalHours)
}

function Get-ResetHoursFromAt {
    param(
        $Value,
        [Parameter(Mandatory = $true)][DateTime]$NowUtc
    )

    $resetAtUtc = ConvertTo-TokenDateTime -Value $Value
    if ($null -eq $resetAtUtc) {
        return $null
    }

    return [Math]::Max(0.0, (([DateTime]$resetAtUtc) - $NowUtc).TotalHours)
}

function Get-JsonLineFieldValues {
    param(
        [Parameter(Mandatory = $true)][string]$Line,
        [Parameter(Mandatory = $true)][string[]]$Names
    )

    $values = New-Object System.Collections.Generic.List[object]
    foreach ($name in $Names) {
        $escaped = [regex]::Escape($name)
        $pattern = '(?<!\\)"' + $escaped + '"\s*:\s*(?:"([^"]*)"|(-?\d+(?:\.\d+)?))'
        foreach ($match in [regex]::Matches($Line, $pattern)) {
            if ($match.Groups[1].Success) {
                $values.Add($match.Groups[1].Value)
            }
            elseif ($match.Groups[2].Success) {
                $values.Add($match.Groups[2].Value)
            }
        }
    }
    return @($values.ToArray())
}

function Read-TokenEventFromJsonLineFast {
    param(
        [Parameter(Mandatory = $true)][string]$Line,
        [Parameter(Mandatory = $true)][string]$ProviderId,
        [Parameter(Mandatory = $true)][string]$SourcePath
    )

    $timestamp = $null
    foreach ($rawTimestamp in (Get-JsonLineFieldValues -Line $Line -Names $script:TimestampFields)) {
        $timestamp = ConvertTo-TokenDateTime -Value $rawTimestamp
        if ($null -ne $timestamp) {
            break
        }
    }

    if ($null -eq $timestamp) {
        return $null
    }

    $tokens = 0L
    $cumulativeTokens = 0L
    $totalUsageMatch = [regex]::Match($Line, '(?<!\\)"total_token_usage"\s*:\s*\{(?<body>[^{}]*)\}')
    if ($totalUsageMatch.Success) {
        $totalUsageBody = $totalUsageMatch.Groups['body'].Value
        foreach ($value in (Get-JsonLineFieldValues -Line $totalUsageBody -Names $script:TotalTokenFields)) {
            $cumulativeTokens += ConvertTo-TokenNumber -Value $value
        }
        if ($cumulativeTokens -le 0) {
            foreach ($value in (Get-JsonLineFieldValues -Line $totalUsageBody -Names $script:PartTokenFields)) {
                $cumulativeTokens += ConvertTo-TokenNumber -Value $value
            }
        }
    }

    $lastUsageMatch = [regex]::Match($Line, '(?<!\\)"last_token_usage"\s*:\s*\{(?<body>[^{}]*)\}')
    if ($lastUsageMatch.Success) {
        $lastUsageBody = $lastUsageMatch.Groups['body'].Value
        foreach ($value in (Get-JsonLineFieldValues -Line $lastUsageBody -Names $script:TotalTokenFields)) {
            $tokens += ConvertTo-TokenNumber -Value $value
        }
        if ($tokens -le 0) {
            foreach ($value in (Get-JsonLineFieldValues -Line $lastUsageBody -Names $script:PartTokenFields)) {
                $tokens += ConvertTo-TokenNumber -Value $value
            }
        }
    }

    if ($tokens -le 0 -and -not $lastUsageMatch.Success -and -not $totalUsageMatch.Success) {
        foreach ($value in (Get-JsonLineFieldValues -Line $Line -Names $script:TotalTokenFields)) {
            $tokens += ConvertTo-TokenNumber -Value $value
        }
        if ($tokens -le 0) {
            foreach ($value in (Get-JsonLineFieldValues -Line $Line -Names $script:PartTokenFields)) {
                $tokens += ConvertTo-TokenNumber -Value $value
            }
        }
    }

    $fiveHourUsedPercent = $null
    $weeklyUsedPercent = $null
    $fiveHourResetAtUtc = $null
    $weeklyResetAtUtc = $null
    foreach ($limitMatch in [regex]::Matches($Line, '(?<!\\)"(primary|secondary)"\s*:\s*\{(?<body>[^{}]*)\}')) {
        $body = $limitMatch.Groups['body'].Value
        $usedValue = Get-JsonLineFieldValues -Line $body -Names @('used_percent', 'usedPercent') | Select-Object -First 1
        $windowValue = Get-JsonLineFieldValues -Line $body -Names @('window_minutes', 'windowMinutes') | Select-Object -First 1
        if ($null -eq $usedValue -or $null -eq $windowValue) {
            continue
        }

        $usedPercentNumber = ConvertTo-TokenDoubleOrNull -Value $usedValue
        if ($null -eq $usedPercentNumber) {
            continue
        }
        $windowMinutes = [int](ConvertTo-TokenNumber -Value $windowValue)
        $resetAtValue = Get-JsonLineFieldValues -Line $body -Names @('resets_at', 'resetsAt') | Select-Object -First 1
        $resetAtUtc = ConvertTo-TokenDateTime -Value $resetAtValue
        if ($windowMinutes -eq 300) {
            $fiveHourUsedPercent = $usedPercentNumber
            $fiveHourResetAtUtc = $resetAtUtc
        }
        elseif ($windowMinutes -eq 10080) {
            $weeklyUsedPercent = $usedPercentNumber
            $weeklyResetAtUtc = $resetAtUtc
        }
    }

    if ($tokens -le 0 -and $null -eq $fiveHourUsedPercent -and $null -eq $weeklyUsedPercent) {
        return $null
    }

    return [pscustomobject]@{
        ProviderId = $ProviderId
        TimestampUtc = $timestamp
        Tokens = $tokens
        CumulativeTokens = $cumulativeTokens
        SourcePath = $SourcePath
        FiveHourUsedPercent = $fiveHourUsedPercent
        WeeklyUsedPercent = $weeklyUsedPercent
        FiveHourResetAtUtc = $fiveHourResetAtUtc
        WeeklyResetAtUtc = $weeklyResetAtUtc
    }
}

function Test-JsonLineMightContainUsage {
    param([Parameter(Mandatory = $true)][string]$Line)

    return (
        $Line.IndexOf('last_token_usage', [StringComparison]::Ordinal) -ge 0 -or
        $Line.IndexOf('total_token_usage', [StringComparison]::Ordinal) -ge 0 -or
        $Line.IndexOf('rate_limits', [StringComparison]::Ordinal) -ge 0 -or
        $Line.IndexOf('"usage"', [StringComparison]::Ordinal) -ge 0 -or
        $Line.IndexOf('total_tokens', [StringComparison]::Ordinal) -ge 0 -or
        $Line.IndexOf('totalTokens', [StringComparison]::Ordinal) -ge 0 -or
        $Line.IndexOf('input_tokens', [StringComparison]::Ordinal) -ge 0 -or
        $Line.IndexOf('inputTokens', [StringComparison]::Ordinal) -ge 0 -or
        $Line.IndexOf('output_tokens', [StringComparison]::Ordinal) -ge 0 -or
        $Line.IndexOf('outputTokens', [StringComparison]::Ordinal) -ge 0
    )
}

function Get-UsageTokenCount {
    param($Object)

    if ($null -eq $Object) {
        return 0L
    }

    $total = ConvertTo-TokenNumber (Get-PropertyByNames -Object $Object -Names $script:TotalTokenFields)
    if ($total -gt 0) {
        return $total
    }

    $sum = 0L
    foreach ($name in $script:PartTokenFields) {
        $sum += ConvertTo-TokenNumber (Get-PropertyByNames -Object $Object -Names @($name))
    }

    return $sum
}

function Get-LocalTimestamp {
    param($Object)

    $raw = Get-PropertyByNames -Object $Object -Names $script:TimestampFields
    return (ConvertTo-TokenDateTime -Value $raw)
}

function Read-TokenEventsFromNode {
    param(
        [Parameter(Mandatory = $true)]$Node,
        [AllowNull()]$InheritedTimestamp,
        [Parameter(Mandatory = $true)][string]$ProviderId,
        [Parameter(Mandatory = $true)][string]$SourcePath
    )

    $events = New-Object System.Collections.Generic.List[object]
    if ($null -eq $Node) {
        return @($events.ToArray())
    }

    if ($Node -is [System.Collections.IEnumerable] -and -not ($Node -is [string]) -and -not ($Node -is [pscustomobject]) -and -not ($Node -is [System.Collections.IDictionary])) {
        foreach ($item in $Node) {
            foreach ($event in (Read-TokenEventsFromNode -Node $item -InheritedTimestamp $InheritedTimestamp -ProviderId $ProviderId -SourcePath $SourcePath)) {
                $events.Add($event)
            }
        }
        return @($events.ToArray())
    }

    $props = Get-ObjectProperties -Value $Node
    if ($props.Count -eq 0) {
        return @($events.ToArray())
    }

    $timestamp = Get-LocalTimestamp -Object $Node
    if ($null -eq $timestamp) {
        $timestamp = $InheritedTimestamp
    }

    $tokenCount = Get-UsageTokenCount -Object $Node
    if ($tokenCount -gt 0 -and $null -ne $timestamp) {
        $events.Add([pscustomobject]@{
            ProviderId = $ProviderId
            TimestampUtc = $timestamp
            Tokens = $tokenCount
            CumulativeTokens = 0L
            SourcePath = $SourcePath
            FiveHourUsedPercent = $null
            WeeklyUsedPercent = $null
            FiveHourResetAtUtc = $null
            WeeklyResetAtUtc = $null
        })
        return @($events.ToArray())
    }

    foreach ($prop in $props) {
        $value = $prop.Value
        if ($null -eq $value) {
            continue
        }

        if ($value -is [pscustomobject] -or $value -is [System.Collections.IDictionary] -or ($value -is [System.Collections.IEnumerable] -and -not ($value -is [string]))) {
            foreach ($event in (Read-TokenEventsFromNode -Node $value -InheritedTimestamp $timestamp -ProviderId $ProviderId -SourcePath $SourcePath)) {
                $events.Add($event)
            }
        }
    }

    return @($events.ToArray())
}

function Get-CandidateUsageFiles {
    param(
        [Parameter(Mandatory = $true)]$Provider,
        [Parameter(Mandatory = $true)][DateTime]$SinceUtc,
        [Parameter(Mandatory = $true)][long]$MaxFileBytes
    )

    $files = New-Object System.Collections.Generic.List[System.IO.FileInfo]
    $patterns = @($Provider.FilePatterns)
    if ($patterns.Count -eq 0) {
        $patterns = @('*.jsonl', '*.json')
    }

    foreach ($root in @($Provider.ScanRoots)) {
        if ([string]::IsNullOrWhiteSpace([string]$root)) {
            continue
        }

        $expanded = Expand-TokenMonitorPath -Path ([string]$root)
        if (-not (Test-Path -LiteralPath $expanded)) {
            continue
        }

        $item = Get-Item -LiteralPath $expanded -Force -ErrorAction SilentlyContinue
        if ($null -eq $item) {
            continue
        }

        if (-not $item.PSIsContainer) {
            if ($item.LastWriteTimeUtc -ge $SinceUtc -and $item.Length -le $MaxFileBytes) {
                $files.Add([System.IO.FileInfo]$item)
            }
            continue
        }

        foreach ($pattern in $patterns) {
            Get-ChildItem -LiteralPath $item.FullName -Recurse -File -Filter $pattern -ErrorAction SilentlyContinue |
                Where-Object { $_.LastWriteTimeUtc -ge $SinceUtc -and $_.Length -le $MaxFileBytes } |
                ForEach-Object { $files.Add([System.IO.FileInfo]$_) }
        }
    }

    return @($files | Sort-Object FullName -Unique)
}

function Read-TokenEventsFromFile {
    param(
        [Parameter(Mandatory = $true)][System.IO.FileInfo]$File,
        [Parameter(Mandatory = $true)][string]$ProviderId,
        [Parameter(Mandatory = $true)][DateTime]$SinceUtc
    )

    $events = New-Object System.Collections.Generic.List[object]
    $extension = $File.Extension.ToLowerInvariant()

    try {
        if ($extension -eq '.json') {
            $json = [System.IO.File]::ReadAllText($File.FullName)
            if (-not [string]::IsNullOrWhiteSpace($json)) {
                $root = $json | ConvertFrom-Json
                foreach ($event in (Read-TokenEventsFromNode -Node $root -InheritedTimestamp $null -ProviderId $ProviderId -SourcePath $File.FullName)) {
                    if ($event.TimestampUtc -ge $SinceUtc) {
                        $events.Add($event)
                    }
                }
            }
            return @($events.ToArray())
        }

        foreach ($line in [System.IO.File]::ReadLines($File.FullName)) {
            if ([string]::IsNullOrWhiteSpace($line)) {
                continue
            }
            if (-not (Test-JsonLineMightContainUsage -Line $line)) {
                continue
            }

            $event = Read-TokenEventFromJsonLineFast -Line $line -ProviderId $ProviderId -SourcePath $File.FullName
            if ($null -ne $event) {
                if ($event.TimestampUtc -ge $SinceUtc) {
                    $events.Add($event)
                }
            }
        }
    }
    catch {
        return @($events.ToArray())
    }

    return @($events.ToArray())
}

function Get-RemainingPercent {
    param(
        [long]$Used,
        [long]$Limit
    )

    if ($Limit -le 0) {
        return $null
    }

    $remaining = [Math]::Max(0, $Limit - $Used)
    return [Math]::Round(($remaining / [double]$Limit) * 100, 1)
}

function Get-RemainingPercentFromRateLimit {
    param(
        $UsedPercent,
        $ResetAtUtc,
        [Parameter(Mandatory = $true)][DateTime]$NowUtc
    )

    if ($null -eq $UsedPercent) {
        return $null
    }

    if ($null -ne $ResetAtUtc -and ([DateTime]$ResetAtUtc) -le $NowUtc) {
        return 100.0
    }

    return [Math]::Max(0.0, [Math]::Min(100.0, [Math]::Round(100.0 - [double]$UsedPercent, 1)))
}

function Read-TokenMonitorQuotaCache {
    $path = Get-TokenMonitorQuotaCachePath
    if (-not (Test-Path -LiteralPath $path)) {
        return [pscustomobject]@{}
    }

    try {
        return (Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json)
    }
    catch {
        return [pscustomobject]@{}
    }
}

function Save-TokenMonitorQuotaCache {
    param([Parameter(Mandatory = $true)]$Cache)

    $path = Get-TokenMonitorQuotaCachePath
    $dir = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }

    $json = $Cache | ConvertTo-Json -Depth 8
    Set-Content -LiteralPath $path -Value $json -Encoding UTF8 | Out-Null
}

function Get-TokenMonitorCacheProvider {
    param(
        [Parameter(Mandatory = $true)]$Cache,
        [Parameter(Mandatory = $true)][string]$ProviderId
    )

    $prop = Get-ObjectProperties -Value $Cache | Where-Object { $_.Name -ieq $ProviderId } | Select-Object -First 1
    if ($null -eq $prop) {
        return $null
    }
    return $prop.Value
}

function Set-TokenMonitorCacheProvider {
    param(
        [Parameter(Mandatory = $true)]$Cache,
        [Parameter(Mandatory = $true)][string]$ProviderId,
        [Parameter(Mandatory = $true)]$Value
    )

    if (Get-Member -InputObject $Cache -Name $ProviderId -MemberType NoteProperty -ErrorAction SilentlyContinue) {
        $Cache.$ProviderId = $Value
    }
    else {
        $Cache | Add-Member -NotePropertyName $ProviderId -NotePropertyValue $Value
    }
}

function Get-CachedRemainingPercentFromLastVisible {
    param(
        $RemainingPercent,
        $ObservedAtUtc
    )

    $remaining = ConvertTo-TokenDoubleOrNull -Value $RemainingPercent
    if ($null -eq $remaining) {
        return $null
    }

    $observedUtc = ConvertTo-TokenDateTime -Value $ObservedAtUtc
    $remaining = [Math]::Max(0.0, [Math]::Min(100.0, [double]$remaining))

    if ($null -eq $observedUtc) {
        return $null
    }

    return [Math]::Round($remaining, 1)
}

function Get-EstimatedProviderQuotaFromCache {
    param(
        [Parameter(Mandatory = $true)]$Cache,
        [Parameter(Mandatory = $true)][DateTime]$NowUtc,
        [Parameter(Mandatory = $true)][string]$ProviderId
    )

    $cached = Get-TokenMonitorCacheProvider -Cache $Cache -ProviderId ${ProviderId}
    if ($null -eq $cached) {
        return $null
    }

    $observedAtUtc = ConvertTo-TokenDateTime -Value $cached.ObservedAtUtc
    if ($null -eq $observedAtUtc) {
        return $null
    }

    $fiveResetAtUtc = ConvertTo-TokenDateTime -Value $cached.FiveHourResetAtUtc
    $weeklyResetAtUtc = ConvertTo-TokenDateTime -Value $cached.WeeklyResetAtUtc
    $fiveRemaining = Get-CachedRemainingPercentFromLastVisible -RemainingPercent $cached.FiveHourRemainingPercent -ObservedAtUtc $observedAtUtc
    $weeklyRemaining = Get-CachedRemainingPercentFromLastVisible -RemainingPercent $cached.WeeklyRemainingPercent -ObservedAtUtc $observedAtUtc

    $fiveHourResetPassed = ($null -ne $fiveResetAtUtc -and ([DateTime]$fiveResetAtUtc) -le $NowUtc)
    $weeklyResetPassed = ($null -ne $weeklyResetAtUtc -and ([DateTime]$weeklyResetAtUtc) -le $NowUtc)

    if ($fiveHourResetPassed) {
        $fiveRemaining = 100.0
        $fiveResetAtUtc = $NowUtc.AddHours(5)
    }
    if ($weeklyResetPassed) {
        $weeklyRemaining = 100.0
        $weeklyResetAtUtc = $NowUtc.AddHours(168)
    }

    if ($null -eq $fiveRemaining -and $null -eq $weeklyRemaining) {
        return $null
    }

    $plan = ''
    if (Get-Member -InputObject $cached -Name Plan -MemberType NoteProperty -ErrorAction SilentlyContinue) {
        $plan = [string]$cached.Plan
    }
    $extraQuotas = @()
    if (Get-Member -InputObject $cached -Name ExtraQuotas -MemberType NoteProperty -ErrorAction SilentlyContinue) {
        $extraQuotas = @($cached.ExtraQuotas)
    }

    return [pscustomobject]@{
        ObservedAtUtc = [DateTime]$observedAtUtc
        FiveHourRemainingPercent = $fiveRemaining
        WeeklyRemainingPercent = $weeklyRemaining
        FiveHourResetAtUtc = $fiveResetAtUtc
        WeeklyResetAtUtc = $weeklyResetAtUtc
        FiveHourResetHours = Get-ResetHoursFromAt -Value $fiveResetAtUtc -NowUtc $NowUtc
        WeeklyResetHours = Get-ResetHoursFromAt -Value $weeklyResetAtUtc -NowUtc $NowUtc
        Plan = $plan
        ExtraQuotas = $extraQuotas
    }
}

function Update-ProviderQuotaCache {
    param(
        [Parameter(Mandatory = $true)]$Cache,
        [Parameter(Mandatory = $true)][DateTime]$NowUtc,
        [Parameter(Mandatory = $true)][string]$ProviderId,
        $FiveHourRemainingPercent,
        $WeeklyRemainingPercent,
        $FiveHourResetAt,
        $WeeklyResetAt,
        [string]$Plan = '',
        $ExtraQuotas = $null
    )

    if ($null -eq $FiveHourRemainingPercent -and $null -eq $WeeklyRemainingPercent) {
        return
    }

    $entry = [ordered]@{
        ObservedAtUtc = $NowUtc.ToString('o')
        FiveHourRemainingPercent = $FiveHourRemainingPercent
        WeeklyRemainingPercent = $WeeklyRemainingPercent
        FiveHourResetAtUtc = ConvertTo-TokenIsoDateTimeString -Value $FiveHourResetAt
        WeeklyResetAtUtc = ConvertTo-TokenIsoDateTimeString -Value $WeeklyResetAt
        Plan = $Plan
    }
    if ($null -ne $ExtraQuotas) {
        $entry['ExtraQuotas'] = $ExtraQuotas
    }

    Set-TokenMonitorCacheProvider -Cache $Cache -ProviderId ${ProviderId} -Value ([pscustomobject]$entry)
    Save-TokenMonitorQuotaCache -Cache $Cache
}

function Test-TokenProviderStatusOk {
    param($Status)

    $text = [string]$Status
    return ([string]::IsNullOrWhiteSpace($text) -or $text -eq 'OK' -or $text -eq 'Command OK')
}

function New-TokenHealthText {
    param([string]$State)

    switch ($State) {
        'disabled' { return (-join ([char[]](24050, 20572, 29992))) }
        'empty' { return (-join ([char[]](27809, 26377, 20102))) }
        'low' { return (-join ([char[]](39532, 19978, 23601, 27809, 20102))) }
        'medium' { return (-join ([char[]](29992, 20102, 19981, 23569, 20102))) }
        'good' { return (-join ([char[]](36824, 21097, 24456, 22810))) }
        default { return (-join ([char[]](26080, 27861, 26816, 27979))) }
    }
}

function Get-ProviderTokenHealth {
    param(
        [bool]$Enabled = $true,
        $Status,
        $FiveHourRemainingPercent,
        $WeeklyRemainingPercent,
        $FiveHourResetHours,
        $WeeklyResetHours
    )

    $state = 'unknown'
    $text = New-TokenHealthText -State $state
    $percent = $null
    $window = $null
    $confidence = 'none'
    $reason = [string]$Status

    if (-not $Enabled) {
        return [pscustomobject]@{
            State = 'disabled'
            Text = (New-TokenHealthText -State 'disabled')
            Percent = $null
            Window = $null
            Confidence = 'none'
            Reason = 'Disabled'
        }
    }

    $hasFive = $null -ne $FiveHourRemainingPercent
    $hasWeek = $null -ne $WeeklyRemainingPercent
    if ($hasFive -and $hasWeek) {
        $confidence = 'high'
    }
    elseif ($hasFive -or $hasWeek) {
        $confidence = 'partial'
    }

    if (-not $hasFive -and -not $hasWeek) {
        return [pscustomobject]@{
            State = 'unknown'
            Text = (New-TokenHealthText -State 'unknown')
            Percent = $null
            Window = $null
            Confidence = $confidence
            Reason = $reason
        }
    }

    $five = $null
    $week = $null
    if ($hasFive) {
        $five = [Math]::Max(0.0, [Math]::Min(100.0, [double]$FiveHourRemainingPercent))
    }
    if ($hasWeek) {
        $week = [Math]::Max(0.0, [Math]::Min(100.0, [double]$WeeklyRemainingPercent))
    }

    if (($null -ne $five -and $five -le 0) -or ($null -ne $week -and $week -le 0)) {
        $state = 'empty'
        $text = New-TokenHealthText -State $state
        if ($null -ne $five -and ($null -eq $week -or $five -le $week)) {
            $percent = $five
            $window = '5h'
        }
        else {
            $percent = $week
            $window = '7d'
        }
    }
    elseif ($null -ne $week -and $week -le 10) {
        $state = 'low'
        $text = New-TokenHealthText -State $state
        $percent = $week
        $window = '7d'
    }
    elseif ($null -ne $five -and $five -le 15) {
        $state = 'low'
        $text = New-TokenHealthText -State $state
        $percent = $five
        $window = '5h'
    }
    elseif ($null -ne $five -and $five -le 50) {
        $state = 'medium'
        $text = New-TokenHealthText -State $state
        $percent = $five
        $window = '5h'
    }
    elseif ($null -ne $five) {
        $state = 'good'
        $text = New-TokenHealthText -State $state
        $percent = $five
        $window = '5h'
    }
    elseif ($null -ne $week -and $week -le 50) {
        $state = 'medium'
        $text = New-TokenHealthText -State $state
        $percent = $week
        $window = '7d'
    }
    elseif ($null -ne $week) {
        $state = 'good'
        $text = New-TokenHealthText -State $state
        $percent = $week
        $window = '7d'
    }
    else {
        $state = 'unknown'
        $text = New-TokenHealthText -State $state
        $percent = $null
        $window = $null
    }

    if ($state -eq 'unknown' -and -not (Test-TokenProviderStatusOk -Status $Status)) {
        $reason = [string]$Status
    }

    return [pscustomobject]@{
        State = $state
        Text = $text
        Percent = $percent
        Window = $window
        Confidence = $confidence
        Reason = $reason
        FiveHourResetHours = $FiveHourResetHours
        WeeklyResetHours = $WeeklyResetHours
    }
}

function Get-WindowHealthState {
    param(
        $Provider,
        [Parameter(Mandatory = $true)]
        [ValidateSet('5h', '7d')]
        [string]$Window
    )

    if ($null -eq $Provider) {
        return 'unknown'
    }

    $enabled = $true
    if ($Provider -is [System.Collections.IDictionary]) {
        if ($Provider.Contains('Enabled')) { $enabled = [bool]$Provider['Enabled'] }
    } elseif (Get-Member -InputObject $Provider -Name Enabled -MemberType NoteProperty -ErrorAction SilentlyContinue) {
        $enabled = [bool]$Provider.Enabled
    }

    if (-not $enabled) {
        return 'disabled'
    }

    $weeklyPercent = if ($Provider -is [System.Collections.IDictionary]) {
        $Provider['WeeklyRemainingPercent']
    } elseif (Get-Member -InputObject $Provider -Name WeeklyRemainingPercent -MemberType NoteProperty -ErrorAction SilentlyContinue) {
        $Provider.WeeklyRemainingPercent
    } else {
        $null
    }

    # If weekly quota is exhausted, 5h is also exhausted
    if ($Window -eq '5h' -and $null -ne $weeklyPercent -and [double]$weeklyPercent -le 0) {
        return 'empty'
    }

    $percent = if ($Window -eq '5h') {
        if ($Provider -is [System.Collections.IDictionary]) {
            $Provider['FiveHourRemainingPercent']
        } elseif (Get-Member -InputObject $Provider -Name FiveHourRemainingPercent -MemberType NoteProperty -ErrorAction SilentlyContinue) {
            $Provider.FiveHourRemainingPercent
        } else {
            $null
        }
    } else {
        $weeklyPercent
    }

    if ($null -eq $percent) {
        return 'unknown'
    }

    $val = [Math]::Max(0.0, [Math]::Min(100.0, [double]$percent))
    if ($val -le 0) {
        return 'empty'
    }

    if ($Window -eq '5h') {
        if ($val -le 15) { return 'low' }
        if ($val -le 50) { return 'medium' }
        return 'good'
    } else {
        if ($val -le 10) { return 'low' }
        if ($val -le 50) { return 'medium' }
        return 'good'
    }
}

function Get-TokenWindowUsage {
    param(
        [Parameter(Mandatory = $true)]$Events,
        [Parameter(Mandatory = $true)][DateTime]$CutoffUtc,
        [bool]$PreferCumulative = $false
    )

    if (-not $PreferCumulative) {
        $sum = 0L
        foreach ($event in $Events) {
            if ($event.TimestampUtc -ge $CutoffUtc) {
                $sum += [int64]$event.Tokens
            }
        }
        return $sum
    }

    $total = 0L
    foreach ($group in ($Events | Group-Object SourcePath)) {
        $previousCumulative = $null
        foreach ($event in ($group.Group | Sort-Object TimestampUtc)) {
            $currentCumulative = 0L
            if (Get-Member -InputObject $event -Name CumulativeTokens -MemberType NoteProperty -ErrorAction SilentlyContinue) {
                $currentCumulative = [int64]$event.CumulativeTokens
            }

            if ($event.TimestampUtc -lt $CutoffUtc) {
                if ($currentCumulative -gt 0) {
                    $previousCumulative = $currentCumulative
                }
                continue
            }

            if ($currentCumulative -gt 0) {
                $delta = 0L
                if ($null -ne $previousCumulative -and $currentCumulative -ge [int64]$previousCumulative) {
                    $delta = $currentCumulative - [int64]$previousCumulative
                }
                elseif ([int64]$event.Tokens -gt 0) {
                    $delta = [int64]$event.Tokens
                }
                $total += [Math]::Max(0, $delta)
                $previousCumulative = $currentCumulative
            }
            elseif ([int64]$event.Tokens -gt 0) {
                $total += [int64]$event.Tokens
            }
        }
    }

    return $total
}

function Invoke-TokenProviderCommand {
    param($Provider)

    if (-not (Get-Member -InputObject $Provider -Name Command -MemberType NoteProperty -ErrorAction SilentlyContinue)) {
        return $null
    }

    $command = [string]$Provider.Command
    if ([string]::IsNullOrWhiteSpace($command)) {
        return $null
    }

    $timeoutSeconds = 15
    if (Get-Member -InputObject $Provider -Name CommandTimeoutSeconds -MemberType NoteProperty -ErrorAction SilentlyContinue) {
        $timeoutSeconds = [Math]::Max(1, [int]$Provider.CommandTimeoutSeconds)
    }

    $tempScript = Join-Path ([System.IO.Path]::GetTempPath()) ("tm_cmd_" + [Guid]::NewGuid().ToString("N") + ".ps1")
    [System.IO.File]::WriteAllText($tempScript, $command, [System.Text.Encoding]::UTF8)

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$tempScript`""
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $psi
    try {
        [void]$process.Start()
        if (-not $process.WaitForExit($timeoutSeconds * 1000)) {
            try { $process.Kill() } catch {}
            return [pscustomobject]@{ Error = "Command timed out after $timeoutSeconds seconds" }
        }

        $stdout = $process.StandardOutput.ReadToEnd()
        $stderr = $process.StandardError.ReadToEnd()
        if ($process.ExitCode -ne 0) {
            return [pscustomobject]@{ Error = "Command failed with exit code $($process.ExitCode): $stderr" }
        }
        if ([string]::IsNullOrWhiteSpace($stdout)) {
            return [pscustomobject]@{ Error = 'Command produced no JSON output' }
        }

        return ($stdout | ConvertFrom-Json)
    }
    catch {
        return [pscustomobject]@{ Error = $_.Exception.Message }
    }
    finally {
        if ($null -ne $process) {
            $process.Dispose()
        }
        if (Test-Path -LiteralPath $tempScript) {
            try { Remove-Item -LiteralPath $tempScript -Force -ErrorAction SilentlyContinue } catch {}
        }
    }
}

function Get-TokenUsageSnapshot {
    param($Settings)

    $nowUtc = [DateTime]::UtcNow
    $fiveHourCutoff = $nowUtc.AddHours(-5)
    $weeklyCutoff = $nowUtc.AddDays(-7)
    $maxFileSizeMB = 20
    if (Get-Member -InputObject $Settings -Name MaxFileSizeMB -MemberType NoteProperty -ErrorAction SilentlyContinue) {
        $maxFileSizeMB = [Math]::Max(1, [int]$Settings.MaxFileSizeMB)
    }
    $maxFileBytes = [int64]$maxFileSizeMB * 1024L * 1024L
    $providers = New-Object System.Collections.Generic.List[object]
    $quotaCache = Read-TokenMonitorQuotaCache

    foreach ($provider in @($Settings.Providers)) {
        $enabled = $true
        if (Get-Member -InputObject $provider -Name Enabled -MemberType NoteProperty -ErrorAction SilentlyContinue) {
            $enabled = [bool]$provider.Enabled
        }

        if (-not $enabled) {
            $health = Get-ProviderTokenHealth `
                -Enabled $false `
                -Status 'Disabled' `
                -FiveHourRemainingPercent $null `
                -WeeklyRemainingPercent $null `
                -FiveHourResetHours $null `
                -WeeklyResetHours $null
            $providers.Add([pscustomobject]@{
                Id = $provider.Id
                Name = $provider.Name
                Plan = '-'
                Children = @()
                Enabled = $false
                FiveHourLimit = [int64]$provider.FiveHourLimit
                WeeklyLimit = [int64]$provider.WeeklyLimit
                FiveHourUsed = 0L
                WeeklyUsed = 0L
                FiveHourRemainingPercent = $null
                WeeklyRemainingPercent = $null
                FiveHourResetHours = $null
                WeeklyResetHours = $null
                Events = 0
                Files = 0
                LastEventLocal = $null
                Status = 'Disabled'
                HealthState = $health.State
                HealthText = $health.Text
                HealthPercent = $health.Percent
                HealthWindow = $health.Window
                HealthConfidence = $health.Confidence
            })
            continue
        }

        $hasCommand = $false
        if (Get-Member -InputObject $provider -Name Command -MemberType NoteProperty -ErrorAction SilentlyContinue) {
            $hasCommand = -not [string]::IsNullOrWhiteSpace($provider.Command)
        }

        if ($hasCommand) {
            $fiveLimit = [int64]$provider.FiveHourLimit
            $weekLimit = [int64]$provider.WeeklyLimit
            $fiveHourUsed = 0L
            $weeklyUsed = 0L
            $fiveHourRemainingPercent = Get-RemainingPercent -Used $fiveHourUsed -Limit $fiveLimit
            $weeklyRemainingPercent = Get-RemainingPercent -Used $weeklyUsed -Limit $weekLimit
            $fiveHourUsedDisplay = Format-TokenCount -Value $fiveHourUsed
            $weeklyUsedDisplay = Format-TokenCount -Value $weeklyUsed
            $fiveHourResetHours = $null
            $weeklyResetHours = $null
            $fiveHourResetAtUtc = $null
            $weeklyResetAtUtc = $null
            $lastVisibleLocal = $null
            $isEstimatedFromCache = $false
            
            $plan = $null
            $children = New-Object System.Collections.Generic.List[object]
            $commandStatus = 'Command OK'
            $commandData = Invoke-TokenProviderCommand -Provider $provider
            if ($null -ne $commandData) {
                if (Get-Member -InputObject $commandData -Name Error -MemberType NoteProperty -ErrorAction SilentlyContinue) {
                    $commandStatus = $commandData.Error
                }
                else {
                    $lastVisibleLocal = $nowUtc.ToLocalTime()
                    $commandPlan = Get-PropertyByNames -Object $commandData -Names @('plan', 'Plan', 'tier', 'Tier')
                    if (-not [string]::IsNullOrWhiteSpace([string]$commandPlan)) {
                        $plan = [string]$commandPlan
                    }
                    $commandFiveUsed = ConvertTo-TokenNumber (Get-PropertyByNames -Object $commandData -Names @('fiveHourUsed', 'five_hour_used', 'tokens5h', 'used5h'))
                    $commandWeekUsed = ConvertTo-TokenNumber (Get-PropertyByNames -Object $commandData -Names @('weeklyUsed', 'weekUsed', 'sevenDayUsed', 'seven_day_used', 'tokens7d', 'used7d'))
                    if ($commandFiveUsed -gt 0) {
                        $fiveHourUsed = $commandFiveUsed
                        $fiveHourRemainingPercent = Get-RemainingPercent -Used $fiveHourUsed -Limit $fiveLimit
                        $fiveHourUsedDisplay = Format-TokenCount -Value $fiveHourUsed
                    }
                    if ($commandWeekUsed -gt 0) {
                        $weeklyUsed = $commandWeekUsed
                        $weeklyRemainingPercent = Get-RemainingPercent -Used $weeklyUsed -Limit $weekLimit
                        $weeklyUsedDisplay = Format-TokenCount -Value $weeklyUsed
                    }

                    $commandFiveRemaining = ConvertTo-TokenDoubleOrNull (Get-PropertyByNames -Object $commandData -Names @('fiveHourRemainingPercent', 'five_hour_remaining_percent', 'remaining5hPercent'))
                    $commandWeekRemaining = ConvertTo-TokenDoubleOrNull (Get-PropertyByNames -Object $commandData -Names @('weeklyRemainingPercent', 'weekRemainingPercent', 'sevenDayRemainingPercent', 'remaining7dPercent'))
                    $commandFiveUsedPercent = ConvertTo-TokenDoubleOrNull (Get-PropertyByNames -Object $commandData -Names @('fiveHourUsedPercent', 'five_hour_used_percent', 'used5hPercent'))
                    $commandWeekUsedPercent = ConvertTo-TokenDoubleOrNull (Get-PropertyByNames -Object $commandData -Names @('weeklyUsedPercent', 'weekUsedPercent', 'sevenDayUsedPercent', 'used7dPercent'))
                    $commandFiveResetAt = Get-PropertyByNames -Object $commandData -Names @('fiveHourResetAt', 'fiveHourResetAtUtc', 'five_hour_reset_at', 'five_hour_reset_at_utc', 'reset5hAt', 'resets5hAt')
                    $commandWeekResetAt = Get-PropertyByNames -Object $commandData -Names @('weeklyResetAt', 'weeklyResetAtUtc', 'weekResetAt', 'sevenDayResetAt', 'sevenDayResetAtUtc', 'weekly_reset_at', 'seven_day_reset_at', 'reset7dAt', 'resets7dAt')
                    $commandFiveResetHours = Get-PropertyByNames -Object $commandData -Names @('fiveHourResetHours', 'fiveHourResetsInHours', 'five_hour_reset_hours', 'reset5hHours', 'resets5hInHours')
                    $commandWeekResetHours = Get-PropertyByNames -Object $commandData -Names @('weeklyResetHours', 'weeklyResetsInHours', 'weekResetHours', 'sevenDayResetHours', 'sevenDayResetsInHours', 'weekly_reset_hours', 'seven_day_reset_hours', 'reset7dHours', 'resets7dInHours')

                    $fiveHourResetAtUtc = ConvertTo-TokenDateTime -Value $commandFiveResetAt
                    $weeklyResetAtUtc = ConvertTo-TokenDateTime -Value $commandWeekResetAt
                    $fiveHourResetHours = Get-ResetHoursFromAt -Value $fiveHourResetAtUtc -NowUtc $nowUtc
                    if ($null -eq $fiveHourResetHours) {
                        $fiveHourResetHours = ConvertTo-ResetHoursOrNull -Value $commandFiveResetHours -NowUtc $nowUtc
                    }
                    $weeklyResetHours = Get-ResetHoursFromAt -Value $weeklyResetAtUtc -NowUtc $nowUtc
                    if ($null -eq $weeklyResetHours) {
                        $weeklyResetHours = ConvertTo-ResetHoursOrNull -Value $commandWeekResetHours -NowUtc $nowUtc
                    }

                    if ($null -ne $commandFiveRemaining) {
                        $fiveHourRemainingPercent = [Math]::Max(0.0, [Math]::Min(100.0, [Math]::Round([double]$commandFiveRemaining, 1)))
                        $fiveHourUsedDisplay = ('{0:N0}% used' -f (100.0 - $fiveHourRemainingPercent))
                    }
                    elseif ($null -ne $commandFiveUsedPercent) {
                        $fiveHourRemainingPercent = [Math]::Max(0.0, [Math]::Round(100.0 - [double]$commandFiveUsedPercent, 1))
                        $fiveHourUsedDisplay = ('{0:N0}% used' -f [double]$commandFiveUsedPercent)
                    }

                    if ($null -ne $commandWeekRemaining) {
                        $weeklyRemainingPercent = [Math]::Max(0.0, [Math]::Min(100.0, [Math]::Round([double]$commandWeekRemaining, 1)))
                        $weeklyUsedDisplay = ('{0:N0}% used' -f (100.0 - $weeklyRemainingPercent))
                    }
                    elseif ($null -ne $commandWeekUsedPercent) {
                        $weeklyRemainingPercent = [Math]::Max(0.0, [Math]::Round(100.0 - [double]$commandWeekUsedPercent, 1))
                        $weeklyUsedDisplay = ('{0:N0}% used' -f [double]$commandWeekUsedPercent)
                    }

                    if ([string]::IsNullOrWhiteSpace($plan)) {
                        if ($provider.Id -eq 'antigravity') { $plan = Get-AntigravityDynamicPlan }
                        elseif ($provider.Id -eq 'codex') { $plan = 'ChatGPT Team' }
                        elseif ($provider.Id -eq 'claude') { $plan = 'Claude Max (20x)' }
                        else { $plan = '-' }
                    }

                    $rawExtras = Get-PropertyByNames -Object $commandData -Names @('extraQuotas', 'extra_quotas', 'children', 'subQuotas')
                    if ($null -ne $rawExtras) {
                        foreach ($extra in @($rawExtras)) {
                            $extraName = [string](Get-PropertyByNames -Object $extra -Names @('name', 'displayName', 'model'))
                            if ([string]::IsNullOrWhiteSpace($extraName)) { continue }

                            $extraPlan = [string](Get-PropertyByNames -Object $extra -Names @('plan', 'planType'))
                            if ([string]::IsNullOrWhiteSpace($extraPlan)) { $extraPlan = $plan }

                            $e5Rem = ConvertTo-TokenDoubleOrNull (Get-PropertyByNames -Object $extra -Names @('fiveHourRemainingPercent', 'five_hour_remaining_percent', 'remaining5hPercent'))
                            $e7Rem = ConvertTo-TokenDoubleOrNull (Get-PropertyByNames -Object $extra -Names @('weeklyRemainingPercent', 'weekly_remaining_percent', 'remaining7dPercent'))
                            $e5Used = ConvertTo-TokenDoubleOrNull (Get-PropertyByNames -Object $extra -Names @('fiveHourUsedPercent', 'five_hour_used_percent'))
                            $e7Used = ConvertTo-TokenDoubleOrNull (Get-PropertyByNames -Object $extra -Names @('weeklyUsedPercent', 'weekly_used_percent'))

                            if ($null -eq $e5Rem -and $null -ne $e5Used) {
                                $e5Rem = [Math]::Max(0.0, [Math]::Round(100.0 - [double]$e5Used, 1))
                            }
                            if ($null -eq $e7Rem -and $null -ne $e7Used) {
                                $e7Rem = [Math]::Max(0.0, [Math]::Round(100.0 - [double]$e7Used, 1))
                            }

                            $e5ResetAt = ConvertTo-TokenDateTime (Get-PropertyByNames -Object $extra -Names @('fiveHourResetAt', 'fiveHourResetAtUtc', 'five_hour_reset_at', 'reset5hAt'))
                            $e7ResetAt = ConvertTo-TokenDateTime (Get-PropertyByNames -Object $extra -Names @('weeklyResetAt', 'weeklyResetAtUtc', 'weekly_reset_at', 'reset7dAt'))
                            $e5ResetHours = Get-ResetHoursFromAt -Value $e5ResetAt -NowUtc $nowUtc
                            $e7ResetHours = Get-ResetHoursFromAt -Value $e7ResetAt -NowUtc $nowUtc

                            $extraHealth = Get-ProviderTokenHealth `
                                -Enabled $true `
                                -Status 'Online' `
                                -FiveHourRemainingPercent $e5Rem `
                                -WeeklyRemainingPercent $e7Rem `
                                -FiveHourResetHours $e5ResetHours `
                                -WeeklyResetHours $e7ResetHours

                            [void]$children.Add([pscustomobject]@{
                                Name = $extraName
                                Plan = $extraPlan
                                FiveHourRemainingPercent = $e5Rem
                                WeeklyRemainingPercent = $e7Rem
                                FiveHourResetHours = $e5ResetHours
                                WeeklyResetHours = $e7ResetHours
                                FiveHourResetAtUtc = $e5ResetAt
                                WeeklyResetAtUtc = $e7ResetAt
                                Status = 'Online'
                                HealthState = $extraHealth.State
                                HealthText = $extraHealth.Text
                                HealthPercent = $extraHealth.Percent
                                HealthWindow = $extraHealth.Window
                                HealthConfidence = $extraHealth.Confidence
                                LastEventLocal = $lastVisibleLocal
                            })
                        }
                    }

                    Update-ProviderQuotaCache `
                            -Cache $quotaCache `
                            -NowUtc $nowUtc `
                            -ProviderId $provider.Id `
                            -FiveHourRemainingPercent $fiveHourRemainingPercent `
                            -WeeklyRemainingPercent $weeklyRemainingPercent `
                            -FiveHourResetAt $fiveHourResetAtUtc `
                            -WeeklyResetAt $weeklyResetAtUtc `
                            -Plan $plan `
                            -ExtraQuotas @($children.ToArray())
                }
            }
            else {
                $commandStatus = 'Command produced no output'
            }

            $eventsCount = 0
            $filesCount = 0
            if (-not (Test-TokenProviderStatusOk -Status $commandStatus)) {
                $cachedQuota = Get-EstimatedProviderQuotaFromCache -Cache $quotaCache -NowUtc $nowUtc -ProviderId $provider.Id
                if ($null -ne $cachedQuota -and -not [string]::IsNullOrWhiteSpace($cachedQuota.Plan)) {
                    $plan = $cachedQuota.Plan
                }
                if ([string]::IsNullOrWhiteSpace($plan)) {
                    if ($provider.Id -eq 'antigravity') { $plan = Get-AntigravityDynamicPlan }
                    elseif ($provider.Id -eq 'codex') { $plan = 'ChatGPT Team' }
                    elseif ($provider.Id -eq 'claude') { $plan = 'Claude Max (20x)' }
                    else { $plan = '-' }
                }

                if ($null -ne $cachedQuota -and $cachedQuota.ExtraQuotas) {
                    foreach ($extra in @($cachedQuota.ExtraQuotas)) {
                        $extraName = [string](Get-PropertyByNames -Object $extra -Names @('Name', 'name'))
                        if ([string]::IsNullOrWhiteSpace($extraName)) { continue }
                        $extraPlan = [string](Get-PropertyByNames -Object $extra -Names @('Plan', 'plan'))
                        if ([string]::IsNullOrWhiteSpace($extraPlan)) { $extraPlan = $plan }

                        $e5ResetAt = ConvertTo-TokenDateTime (Get-PropertyByNames -Object $extra -Names @('FiveHourResetAtUtc', 'fiveHourResetAtUtc'))
                        $e7ResetAt = ConvertTo-TokenDateTime (Get-PropertyByNames -Object $extra -Names @('WeeklyResetAtUtc', 'weeklyResetAtUtc'))
                        $e5Rem = ConvertTo-TokenDoubleOrNull (Get-PropertyByNames -Object $extra -Names @('FiveHourRemainingPercent', 'fiveHourRemainingPercent'))
                        $e7Rem = ConvertTo-TokenDoubleOrNull (Get-PropertyByNames -Object $extra -Names @('WeeklyRemainingPercent', 'weeklyRemainingPercent'))

                        if ($null -ne $e5ResetAt -and ([DateTime]$e5ResetAt) -le $nowUtc) {
                            $e5Rem = 100.0
                            $e5ResetAt = $nowUtc.AddHours(5)
                        }
                        if ($null -ne $e7ResetAt -and ([DateTime]$e7ResetAt) -le $nowUtc) {
                            $e7Rem = 100.0
                            $e7ResetAt = $nowUtc.AddHours(168)
                        }

                        $e5ResetHours = Get-ResetHoursFromAt -Value $e5ResetAt -NowUtc $nowUtc
                        $e7ResetHours = Get-ResetHoursFromAt -Value $e7ResetAt -NowUtc $nowUtc

                        $extraHealth = Get-ProviderTokenHealth `
                            -Enabled $true `
                            -Status 'Cached' `
                            -FiveHourRemainingPercent $e5Rem `
                            -WeeklyRemainingPercent $e7Rem `
                            -FiveHourResetHours $e5ResetHours `
                            -WeeklyResetHours $e7ResetHours

                        [void]$children.Add([pscustomobject]@{
                            Name = $extraName
                            Plan = $extraPlan
                            FiveHourRemainingPercent = $e5Rem
                            WeeklyRemainingPercent = $e7Rem
                            FiveHourResetHours = $e5ResetHours
                            WeeklyResetHours = $e7ResetHours
                            FiveHourResetAtUtc = $e5ResetAt
                            WeeklyResetAtUtc = $e7ResetAt
                            Status = 'Cached'
                            HealthState = $extraHealth.State
                            HealthText = $extraHealth.Text
                            HealthPercent = $extraHealth.Percent
                            HealthWindow = $extraHealth.Window
                            HealthConfidence = $extraHealth.Confidence
                            LastEventLocal = $lastVisibleLocal
                        })
                    }
                }
                
                # Scan local logs if ScanRoots are configured for the provider to find potential local rate limit events
                $files = @()
                $events = @()
                $hasScanRoots = $false
                if (Get-Member -InputObject $provider -Name ScanRoots -MemberType NoteProperty -ErrorAction SilentlyContinue) {
                    $hasScanRoots = $provider.ScanRoots -and @($provider.ScanRoots).Count -gt 0
                }
                
                if ($hasScanRoots) {
                    $files = @(Get-CandidateUsageFiles -Provider $provider -SinceUtc $weeklyCutoff -MaxFileBytes $maxFileBytes)
                    $eventsList = New-Object System.Collections.Generic.List[object]
                    foreach ($file in $files) {
                        foreach ($event in (Read-TokenEventsFromFile -File $file -ProviderId $provider.Id -SinceUtc $weeklyCutoff)) {
                            $eventsList.Add($event)
                        }
                    }
                    $events = @($eventsList.ToArray())
                    $eventsCount = $events.Count
                    $filesCount = $files.Count
                }

                $latestFiveHourLimitEvent = $null
                $latestWeeklyLimitEvent = $null
                if ($events.Count -gt 0) {
                    $latestFiveHourLimitEvent = $events |
                        Where-Object { $null -ne $_.FiveHourUsedPercent } |
                        Sort-Object TimestampUtc -Descending |
                        Select-Object -First 1
                    $latestWeeklyLimitEvent = $events |
                        Where-Object { $null -ne $_.WeeklyUsedPercent } |
                        Sort-Object TimestampUtc -Descending |
                        Select-Object -First 1
                }

                # 5-Hour Window Selection
                $useFiveCache = $true
                if ($null -eq $cachedQuota) {
                    $useFiveCache = $false
                } elseif ($null -ne $latestFiveHourLimitEvent) {
                    if ($latestFiveHourLimitEvent.TimestampUtc -gt $cachedQuota.ObservedAtUtc) {
                        $useFiveCache = $false
                    }
                }

                if ($useFiveCache) {
                    $fiveHourRemainingPercent = $cachedQuota.FiveHourRemainingPercent
                    $fiveHourResetHours = $cachedQuota.FiveHourResetHours
                    $fiveHourResetAtUtc = $cachedQuota.FiveHourResetAtUtc
                    if ($null -ne $fiveHourRemainingPercent) {
                        $fiveHourUsedDisplay = ('{0:N0}% used' -f (100.0 - [double]$fiveHourRemainingPercent))
                    }
                } elseif ($null -ne $latestFiveHourLimitEvent) {
                    $fiveHourRemainingPercent = Get-RemainingPercentFromRateLimit `
                        -UsedPercent $latestFiveHourLimitEvent.FiveHourUsedPercent `
                        -ResetAtUtc $latestFiveHourLimitEvent.FiveHourResetAtUtc `
                        -NowUtc $nowUtc
                    if ($null -ne $fiveHourRemainingPercent) {
                        $fiveHourUsedDisplay = ('{0:N0}% used' -f [double]$latestFiveHourLimitEvent.FiveHourUsedPercent)
                    }
                    $fiveHourResetHours = Get-ResetHoursFromAt -Value $latestFiveHourLimitEvent.FiveHourResetAtUtc -NowUtc $nowUtc
                    $fiveHourResetAtUtc = ConvertTo-TokenDateTime -Value $latestFiveHourLimitEvent.FiveHourResetAtUtc
                }

                # Weekly Window Selection
                $useWeeklyCache = $true
                if ($null -eq $cachedQuota) {
                    $useWeeklyCache = $false
                } elseif ($null -ne $latestWeeklyLimitEvent) {
                    if ($latestWeeklyLimitEvent.TimestampUtc -gt $cachedQuota.ObservedAtUtc) {
                        $useWeeklyCache = $false
                    }
                }

                if ($useWeeklyCache) {
                    $weeklyRemainingPercent = $cachedQuota.WeeklyRemainingPercent
                    $weeklyResetHours = $cachedQuota.WeeklyResetHours
                    $weeklyResetAtUtc = $cachedQuota.WeeklyResetAtUtc
                    if ($null -ne $weeklyRemainingPercent) {
                        $weeklyUsedDisplay = ('{0:N0}% used' -f (100.0 - [double]$weeklyRemainingPercent))
                    }
                } elseif ($null -ne $latestWeeklyLimitEvent) {
                    $weeklyRemainingPercent = Get-RemainingPercentFromRateLimit `
                        -UsedPercent $latestWeeklyLimitEvent.WeeklyUsedPercent `
                        -ResetAtUtc $latestWeeklyLimitEvent.WeeklyResetAtUtc `
                        -NowUtc $nowUtc
                    if ($null -ne $weeklyRemainingPercent) {
                        $weeklyUsedDisplay = ('{0:N0}% used' -f [double]$latestWeeklyLimitEvent.WeeklyUsedPercent)
                    }
                    $weeklyResetHours = Get-ResetHoursFromAt -Value $latestWeeklyLimitEvent.WeeklyResetAtUtc -NowUtc $nowUtc
                    $weeklyResetAtUtc = ConvertTo-TokenDateTime -Value $latestWeeklyLimitEvent.WeeklyResetAtUtc
                }

                # Determine status message and last visible timestamp based on which source is newer
                if ($null -ne $cachedQuota -or $null -ne $latestFiveHourLimitEvent -or $null -ne $latestWeeklyLimitEvent) {
                    $isEstimatedFromCache = $true
                    $newestUtc = [DateTime]::MinValue
                    $statusDetail = ''

                    if ($useFiveCache -or $useWeeklyCache) {
                        if ($null -ne $cachedQuota -and $cachedQuota.ObservedAtUtc -gt $newestUtc) {
                            $newestUtc = $cachedQuota.ObservedAtUtc
                            $statusDetail = 'cached while local service is offline'
                        }
                    }
                    if (-not $useFiveCache -and $null -ne $latestFiveHourLimitEvent -and $latestFiveHourLimitEvent.TimestampUtc -gt $newestUtc) {
                        $newestUtc = $latestFiveHourLimitEvent.TimestampUtc
                        $statusDetail = 'calculated offline from local logs'
                    }
                    if (-not $useWeeklyCache -and $null -ne $latestWeeklyLimitEvent -and $latestWeeklyLimitEvent.TimestampUtc -gt $newestUtc) {
                        $newestUtc = $latestWeeklyLimitEvent.TimestampUtc
                        $statusDetail = 'calculated offline from local logs'
                    }

                    if ($newestUtc -ne [DateTime]::MinValue) {
                        $lastVisibleLocal = $newestUtc.ToLocalTime()
                        $commandStatus = ('Last visible {0}; {1}' -f $lastVisibleLocal.ToString('yyyy-MM-dd HH:mm'), $statusDetail)
                    }
                }
            }

            # If weekly quota is exhausted, force 5h to show as unavailable
            if ($null -ne $weeklyRemainingPercent -and $weeklyRemainingPercent -le 0) {
                $fiveHourRemainingPercent = $null
                $fiveHourResetHours = 0
                $fiveHourUsedDisplay = ''-''
            }

            $health = Get-ProviderTokenHealth `
                -Enabled $true `
                -Status $commandStatus `
                -FiveHourRemainingPercent $fiveHourRemainingPercent `
                -WeeklyRemainingPercent $weeklyRemainingPercent `
                -FiveHourResetHours $fiveHourResetHours `
                -WeeklyResetHours $weeklyResetHours

            $providers.Add([pscustomobject]@{
                Id = $provider.Id
                Name = $provider.Name
                Plan = $plan
                Children = @($children.ToArray())
                Enabled = $true
                FiveHourLimit = $fiveLimit
                WeeklyLimit = $weekLimit
                FiveHourUsed = $fiveHourUsed
                WeeklyUsed = $weeklyUsed
                FiveHourUsedDisplay = $fiveHourUsedDisplay
                WeeklyUsedDisplay = $weeklyUsedDisplay
                FiveHourRemainingPercent = $fiveHourRemainingPercent
                WeeklyRemainingPercent = $weeklyRemainingPercent
                FiveHourResetHours = $fiveHourResetHours
                WeeklyResetHours = $weeklyResetHours
                Events = $eventsCount
                Files = $filesCount
                LastEventLocal = $lastVisibleLocal
                LastVisibleLocal = $lastVisibleLocal
                IsEstimatedFromCache = $isEstimatedFromCache
                Status = $commandStatus
                HealthState = $health.State
                HealthText = $health.Text
                HealthPercent = $health.Percent
                HealthWindow = $health.Window
                HealthConfidence = $health.Confidence
            })
            continue
        }

        $files = @(Get-CandidateUsageFiles -Provider $provider -SinceUtc $weeklyCutoff -MaxFileBytes $maxFileBytes)
        $events = New-Object System.Collections.Generic.List[object]
        foreach ($file in $files) {
            foreach ($event in (Read-TokenEventsFromFile -File $file -ProviderId $provider.Id -SinceUtc $weeklyCutoff)) {
                $events.Add($event)
            }
        }

        $preferCumulative = ([string]$provider.Id -ieq 'codex')
        $weeklyUsed = Get-TokenWindowUsage -Events @($events.ToArray()) -CutoffUtc $weeklyCutoff -PreferCumulative $preferCumulative
        $fiveHourUsed = Get-TokenWindowUsage -Events @($events.ToArray()) -CutoffUtc $fiveHourCutoff -PreferCumulative $preferCumulative
        $lastEvent = $events | Sort-Object TimestampUtc -Descending | Select-Object -First 1
        $lastLocal = $null
        if ($null -ne $lastEvent) {
            $lastLocal = ([DateTime]$lastEvent.TimestampUtc).ToLocalTime()
        }

        $fiveLimit = [int64]$provider.FiveHourLimit
        $weekLimit = [int64]$provider.WeeklyLimit
        $fiveHourRemainingPercent = Get-RemainingPercent -Used $fiveHourUsed -Limit $fiveLimit
        $weeklyRemainingPercent = Get-RemainingPercent -Used $weeklyUsed -Limit $weekLimit
        $fiveHourUsedDisplay = Format-TokenCount -Value $fiveHourUsed
        $weeklyUsedDisplay = Format-TokenCount -Value $weeklyUsed
        $fiveHourResetHours = $null
        $weeklyResetHours = $null
        $latestFiveHourLimitEvent = $events |
            Where-Object { $null -ne $_.FiveHourUsedPercent } |
            Sort-Object TimestampUtc -Descending |
            Select-Object -First 1
        $latestWeeklyLimitEvent = $events |
            Where-Object { $null -ne $_.WeeklyUsedPercent } |
            Sort-Object TimestampUtc -Descending |
            Select-Object -First 1
        if ($fiveLimit -le 0 -and $null -ne $latestFiveHourLimitEvent -and $null -ne $latestFiveHourLimitEvent.FiveHourUsedPercent) {
            $fiveHourRemainingPercent = Get-RemainingPercentFromRateLimit `
                -UsedPercent $latestFiveHourLimitEvent.FiveHourUsedPercent `
                -ResetAtUtc $latestFiveHourLimitEvent.FiveHourResetAtUtc `
                -NowUtc $nowUtc
            if ($null -ne $fiveHourRemainingPercent) {
                $fiveHourUsedDisplay = ('{0:N0}% used' -f (100.0 - [double]$fiveHourRemainingPercent))
            }
            $fiveHourResetHours = Get-ResetHoursFromAt -Value $latestFiveHourLimitEvent.FiveHourResetAtUtc -NowUtc $nowUtc
        }
        if ($weekLimit -le 0 -and $null -ne $latestWeeklyLimitEvent -and $null -ne $latestWeeklyLimitEvent.WeeklyUsedPercent) {
            $weeklyRemainingPercent = Get-RemainingPercentFromRateLimit `
                -UsedPercent $latestWeeklyLimitEvent.WeeklyUsedPercent `
                -ResetAtUtc $latestWeeklyLimitEvent.WeeklyResetAtUtc `
                -NowUtc $nowUtc
            if ($null -ne $weeklyRemainingPercent) {
                $weeklyUsedDisplay = ('{0:N0}% used' -f (100.0 - [double]$weeklyRemainingPercent))
            }
            $weeklyResetHours = Get-ResetHoursFromAt -Value $latestWeeklyLimitEvent.WeeklyResetAtUtc -NowUtc $nowUtc
        }

        $status = 'OK'
        if ($files.Count -eq 0) {
            $status = 'No files'
        }
        elseif ($events.Count -eq 0) {
            $status = 'No usage events'
        }
        elseif (($fiveLimit -le 0 -and $null -eq $fiveHourRemainingPercent) -or ($weekLimit -le 0 -and $null -eq $weeklyRemainingPercent)) {
            $status = 'Set quota'
        }

            # If weekly quota is exhausted, force 5h to show as unavailable
            if ($null -ne $weeklyRemainingPercent -and $weeklyRemainingPercent -le 0) {
                $fiveHourRemainingPercent = $null
                $fiveHourResetHours = 0
                $fiveHourUsedDisplay = ''-''
            }

        $health = Get-ProviderTokenHealth `
            -Enabled $true `
            -Status $status `
            -FiveHourRemainingPercent $fiveHourRemainingPercent `
            -WeeklyRemainingPercent $weeklyRemainingPercent `
            -FiveHourResetHours $fiveHourResetHours `
            -WeeklyResetHours $weeklyResetHours

        $fallbackPlan = '-'
        if ($provider.Id -eq 'antigravity') { $fallbackPlan = Get-AntigravityDynamicPlan }
        elseif ($provider.Id -eq 'codex') { $fallbackPlan = 'ChatGPT Team' }
        elseif ($provider.Id -eq 'claude') { $fallbackPlan = 'Claude Max (20x)' }

        $providers.Add([pscustomobject]@{
            Id = $provider.Id
            Name = $provider.Name
            Plan = $fallbackPlan
            Children = @()
            Enabled = $true
            FiveHourLimit = $fiveLimit
            WeeklyLimit = $weekLimit
            FiveHourUsed = $fiveHourUsed
            WeeklyUsed = $weeklyUsed
            FiveHourUsedDisplay = $fiveHourUsedDisplay
            WeeklyUsedDisplay = $weeklyUsedDisplay
            FiveHourRemainingPercent = $fiveHourRemainingPercent
            WeeklyRemainingPercent = $weeklyRemainingPercent
            FiveHourResetHours = $fiveHourResetHours
            WeeklyResetHours = $weeklyResetHours
            Events = $events.Count
            Files = $files.Count
            LastEventLocal = $lastLocal
            Status = $status
            HealthState = $health.State
            HealthText = $health.Text
            HealthPercent = $health.Percent
            HealthWindow = $health.Window
            HealthConfidence = $health.Confidence
        })
    }

    return [pscustomobject]@{
        GeneratedAtLocal = (Get-Date)
        Providers = @($providers.ToArray())
    }
}

function Format-TokenCount {
    param([long]$Value)

    if ($Value -ge 1000000000) {
        return ('{0:N1}B' -f ($Value / 1000000000.0))
    }
    if ($Value -ge 1000000) {
        return ('{0:N1}M' -f ($Value / 1000000.0))
    }
    if ($Value -ge 1000) {
        return ('{0:N1}K' -f ($Value / 1000.0))
    }
    return [string]$Value
}

function Format-Percent {
    param($Value)

    if ($null -eq $Value) {
        return 'n/a'
    }
    return ('{0:N0}%' -f [double]$Value)
}

function Format-ResetHours {
    param($Value)

    if ($null -eq $Value) {
        return 'n/a'
    }

    $hours = [Math]::Max(0.0, [double]$Value)
    if ($hours -lt 0.05) {
        return 'now'
    }
    if ($hours -lt 1.0) {
        return ('{0:N0}m' -f [Math]::Max(1, [Math]::Round($hours * 60.0)))
    }
    return ('{0:N1}h' -f $hours)
}

function Format-ProviderWindowPercent {
    param(
        $Provider,
        [string]$Window
    )

    if ($Window -eq '5h') {
        return (Format-Percent -Value $Provider.FiveHourRemainingPercent)
    }
    if ($Window -eq '7d') {
        return (Format-Percent -Value $Provider.WeeklyRemainingPercent)
    }
    return 'n/a'
}

function Format-TooltipPercentNumber {
    param($Value)

    if ($null -eq $Value) {
        return '00'
    }
    $number = [Math]::Max(0, [Math]::Min(100, [int][Math]::Round([double]$Value)))
    if ($number -eq 100) {
        $number = 99
    }
    return ('{0:00}' -f $number)
}

function Format-TooltipTimeNumber {
    param(
        $Value,
        [double]$Divisor = 1.0
    )

    if ($null -eq $Value) {
        return '0'
    }

    $number = [double]$Value
    if ($Divisor -gt 0) {
        $number = $number / $Divisor
    }
    return [string]([Math]::Max(0, [int][Math]::Round($number)))
}

function Format-TooltipHealthCode {
    param($Provider)

    $state = $null
    if (Get-Member -InputObject $Provider -Name HealthState -MemberType NoteProperty -ErrorAction SilentlyContinue) {
        $state = [string]$Provider.HealthState
    }

    switch ($state) {
        'empty' { return 'OUT' }
        'low' { return 'LOW' }
        'medium' { return 'MID' }
        'good' { return 'OK' }
        'disabled' { return 'OFF' }
        default { return 'n/a' }
    }
}

function Format-TooltipProviderName {
    param($Provider)

    $shortName = switch ($Provider.Id) {
        'antigravity' { 'Ag' }
        'codex' { 'Cdx' }
        'claude' { 'Claude' }
        default { $Provider.Name }
    }

    $isEstimated = (Get-Member -InputObject $Provider -Name IsEstimatedFromCache -MemberType NoteProperty -ErrorAction SilentlyContinue) -and $Provider.IsEstimatedFromCache
    $hasStatus = Get-Member -InputObject $Provider -Name Status -MemberType NoteProperty -ErrorAction SilentlyContinue
    $isStatusOk = if ($hasStatus) { Test-TokenProviderStatusOk -Status $Provider.Status } else { $true }

    if ($isEstimated -or (-not $isStatusOk)) {
        return ('{0}(E)' -f $shortName)
    }

    return $shortName
}

function Format-TokenUsageTooltip {
    param($Snapshot)

    $nameParts = New-Object System.Collections.Generic.List[string]
    $fiveHourPercentParts = New-Object System.Collections.Generic.List[string]
    $fiveHourResetParts = New-Object System.Collections.Generic.List[string]
    $weeklyPercentParts = New-Object System.Collections.Generic.List[string]
    $weeklyResetParts = New-Object System.Collections.Generic.List[string]
    foreach ($provider in @($Snapshot.Providers)) {
        if (-not $provider.Enabled) {
            continue
        }

        $nameParts.Add((Format-TooltipProviderName -Provider $provider))
        $fiveHourPercentParts.Add((Format-TooltipPercentNumber -Value $provider.FiveHourRemainingPercent))

        $fiveHourResetVal = $provider.FiveHourResetHours
        if ($null -ne $provider.FiveHourRemainingPercent -and $provider.FiveHourRemainingPercent -ge 100) {
            $fiveHourResetVal = 5.0
        }
        $fiveHourResetParts.Add((Format-TooltipTimeNumber -Value $fiveHourResetVal))

        $weeklyPercentParts.Add((Format-TooltipPercentNumber -Value $provider.WeeklyRemainingPercent))

        $weeklyResetVal = $provider.WeeklyResetHours
        if ($null -ne $provider.WeeklyRemainingPercent -and $provider.WeeklyRemainingPercent -ge 100) {
            $weeklyResetVal = 168.0
        }
        $weeklyResetParts.Add((Format-TooltipTimeNumber -Value $weeklyResetVal -Divisor 24.0))
    }

    $text = 'TokenMonitor'
    if ($nameParts.Count -gt 0) {
        $text = ($nameParts -join '/')
        $text += ("`n{0} - {1}" -f ($fiveHourPercentParts -join '/'), ($fiveHourResetParts -join '/'))
        $text += ("`n{0} - {1}" -f ($weeklyPercentParts -join '/'), ($weeklyResetParts -join '/'))
    }

    if ($text.Length -gt 63) {
        return $text.Substring(0, 63)
    }
    return $text
}

Export-ModuleMember -Function `
    Get-TokenMonitorAppDir, `
    Get-TokenMonitorSettingsPath, `
    New-DefaultTokenSettings, `
    Read-TokenMonitorSettings, `
    Save-TokenMonitorSettings, `
    Get-TokenUsageSnapshot, `
    Format-TokenCount, `
    Format-Percent, `
    Format-ResetHours, `
    Format-TokenUsageTooltip, `
    Get-WindowHealthState

