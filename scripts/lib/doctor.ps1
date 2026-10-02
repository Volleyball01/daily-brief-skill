<#
.SYNOPSIS
  Environment Doctor foundation: structured, read-only checks of this machine
  and this process context (Issue #37 Phase A).

.DESCRIPTION
  Dot-source after runtime-paths.ps1, machine-context.ps1 and
  runtime-migration.ps1, then call Invoke-DailyBriefDoctor. scripts/doctor.ps1
  is the CLI; the settings server exposes the same report at /api/doctor.

  Result schema daily-brief/doctor@1 (docs/portable-runtime-and-deployment.md):
    overall    worst status among required checks
    checks[]   { id, category, title, required, status, state, summary,
                 facts, next_step }
  Status words follow the settings window (PR #39):
    ok        正常
    attention 需要注意   works, but something should be looked at
    unknown   无法确认   cannot be observed from this process / by a script
    error     异常       definitively broken for anything that reads it
  "This process cannot see X" is never reported as "Daily Brief is broken":
  optional checks never change overall, and process-dependent observations
  are unknown / attention.

  Nothing is written: no files, no settings, no network calls.
#>

$script:DailyBriefDoctorRank = @{ ok = 0; attention = 1; unknown = 2; error = 3 }
$script:DailyBriefDoctorLabels = [ordered]@{ ok = '正常'; attention = '需要注意'; unknown = '无法确认'; error = '异常' }

# Agent tools are reported as facts only (detected / not_detected /
# unknown). No integration, no control, no assumption about which one runs
# Daily Brief.
$script:DailyBriefAgentToolProbes = @(
    @{ id = 'claude-code'; label = 'Claude Code'; commands = @('claude'); home_dirs = @('.claude') },
    @{ id = 'codex'; label = 'Codex CLI'; commands = @('codex'); home_dirs = @('.codex') },
    @{ id = 'hanaagent'; label = 'HanaAgent'; commands = @(); home_dirs = @('.hanako') },
    @{ id = 'workbuddy'; label = 'WorkBuddy'; commands = @('workbuddy'); home_dirs = @('.workbuddy') },
    @{ id = 'gemini-cli'; label = 'Gemini CLI'; commands = @('gemini'); home_dirs = @('.gemini') }
)

function New-DailyBriefDoctorCheck {
    param(
        [string]$Id, [string]$Category, [string]$Title, [bool]$Required,
        [string]$Status, [string]$State, [string]$Summary,
        [System.Collections.IDictionary]$Facts = @{}, [string]$NextStep = $null
    )
    return [ordered]@{
        id        = $Id
        category  = $Category
        title     = $Title
        required  = $Required
        status    = $Status
        label     = $script:DailyBriefDoctorLabels[$Status]
        state     = $State
        summary   = $Summary
        facts     = $Facts
        next_step = $NextStep
    }
}

function Invoke-DailyBriefDoctor {
    param(
        [string]$ConfigRoot = '',
        [object]$Roots = (Get-DailyBriefMachineRoots)
    )
    $skillRoot = Get-DailyBriefSkillRoot
    $scripts = Join-Path $skillRoot 'scripts'
    if ([string]::IsNullOrWhiteSpace($ConfigRoot)) { $ConfigRoot = Join-Path $skillRoot 'config' }
    $context = Get-DailyBriefExecutionContext -Roots $Roots
    $checks = New-Object System.Collections.Generic.List[object]
    $add = { param($c) $checks.Add($c) }

    # ---- platform -----------------------------------------------------------
    $osDesc = [System.Runtime.InteropServices.RuntimeInformation]::OSDescription
    $arch = [string][System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture
    $facts = [ordered]@{ platform = $context.Platform; os = $osDesc; architecture = $arch; reference_implementation = 'windows' }
    if ($context.Platform -eq 'windows') {
        & $add (New-DailyBriefDoctorCheck 'platform' 'machine' '操作系统' $true 'ok' 'reference' "Windows（$arch），是当前完整验证过的参考实现。" $facts)
    }
    else {
        & $add (New-DailyBriefDoctorCheck 'platform' 'machine' '操作系统' $true 'attention' 'unverified_platform' "$($context.Platform)（$arch）尚未在真机上验证。Core（配置、Profile、流程契约）与平台无关，启动器、定时、通知等外围需要适配。" $facts '让 Agent 按 docs/portable-runtime-and-deployment.md 适配外围部分，并运行全部测试。')
    }

    # ---- execution context ---------------------------------------------------
    # Evidence beats identity: a process can report "unpackaged" and still see
    # a packaged app's private AppData copy at the plain %APPDATA% path.
    $views = @(Find-DailyBriefLegacyRuntimeConfigs -Roots $Roots | Where-Object { @($_.SeenAs).Count -gt 0 })
    $facts = [ordered]@{ packaged = $context.Packaged; package_full_name = $context.PackageFullName; simulated_roots = [bool]$Roots.Simulated; redirected_appdata_view = @($views | ForEach-Object { [ordered]@{ seen_as = @($_.SeenAs); real_path = $_.Path; package = $_.Package } }) }
    if ($views.Count) {
        $v0 = $views[0]
        & $add (New-DailyBriefDoctorCheck 'execution_context' 'machine' '运行环境' $true 'attention' 'redirected_appdata_view' "当前进程看到的 AppData 里有打包应用 $($v0.Package) 的私有副本（$(@($v0.SeenAs)[0]) 实际位于 $($v0.Path)）。这个进程看到的 AppData 文件不一定对其他程序可见；本机运行配置位于用户目录，不受影响。" $facts '需要确认其他进程看到的状态时，从普通终端或资源管理器再运行一次 Doctor。')
    }
    elseif ($Roots.Simulated) {
        & $add (New-DailyBriefDoctorCheck 'execution_context' 'machine' '运行环境' $true 'attention' 'simulated' "使用了测试用的模拟目录（$($script:DailyBriefTestRootsEnvVar)），结果不代表这台电脑。" $facts "正式运行前取消环境变量 $($script:DailyBriefTestRootsEnvVar)。")
    }
    else {
        switch ($context.Packaged) {
            'packaged' { & $add (New-DailyBriefDoctorCheck 'execution_context' 'machine' '运行环境' $true 'attention' 'packaged' "当前进程运行在打包应用（$($context.PackageFullName)）内。本机运行配置位于用户目录，不受影响；但这个进程写入 AppData 的文件只有该应用能看到。" $facts '需要确认其他进程看到的状态时，从普通终端或资源管理器再运行一次 Doctor。') }
            'unknown' { & $add (New-DailyBriefDoctorCheck 'execution_context' 'machine' '运行环境' $true 'unknown' 'unknown' '无法判断当前进程是否运行在打包应用内。' $facts) }
            default { & $add (New-DailyBriefDoctorCheck 'execution_context' 'machine' '运行环境' $true 'ok' $context.Packaged '普通进程，看到的文件与其他程序一致。' $facts) }
        }
    }

    # ---- shell -----------------------------------------------------------------
    $ver = $PSVersionTable.PSVersion
    $facts = [ordered]@{ edition = $PSVersionTable.PSEdition; version = $ver.ToString(); executable = (Get-Process -Id $PID).Path }
    if ($ver.Major -ge 7) { & $add (New-DailyBriefDoctorCheck 'shell' 'machine' 'PowerShell' $true 'ok' 'supported' "PowerShell $ver。" $facts) }
    else { & $add (New-DailyBriefDoctorCheck 'shell' 'machine' 'PowerShell' $true 'error' 'unsupported' "PowerShell $ver 太旧，Daily Brief 的脚本需要 PowerShell 7。" $facts '安装 PowerShell 7（pwsh）。') }

    # ---- git (optional) ---------------------------------------------------------
    $git = Get-Command git -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($git) {
        $gv = (& $git.Source --version 2>$null) -join ''
        & $add (New-DailyBriefDoctorCheck 'git' 'capability' 'Git' $false 'ok' 'detected' $gv ([ordered]@{ path = $git.Source; version = $gv }))
    }
    else {
        & $add (New-DailyBriefDoctorCheck 'git' 'capability' 'Git' $false 'attention' 'not_detected' '没有找到 git。每日运行不需要它，但更新 skill、查看配置改动需要。' ([ordered]@{}) '需要同步仓库时安装 Git。')
    }

    # ---- browser (optional) ----------------------------------------------------
    $browser = Find-DailyBriefAppBrowser
    if ($browser) {
        & $add (New-DailyBriefDoctorCheck 'browser' 'capability' '浏览器' $false 'ok' 'detected' "设置窗口会用 $($browser.Name) 的应用窗口打开。" ([ordered]@{ name = $browser.Name; path = $browser.Path }))
    }
    elseif ($IsWindows) {
        & $add (New-DailyBriefDoctorCheck 'browser' 'capability' '浏览器' $false 'attention' 'not_detected' '没有找到 Chrome / Edge，设置窗口会用系统默认浏览器打开。' ([ordered]@{}))
    }
    else {
        & $add (New-DailyBriefDoctorCheck 'browser' 'capability' '浏览器' $false 'unknown' 'not_adapted' '浏览器启动属于平台外围，非 Windows 尚未适配。' ([ordered]@{}))
    }

    # ---- machine runtime authority ---------------------------------------------
    $location = Get-DailyBriefRuntimeConfigLocation -Roots $Roots
    $runtime = $null
    $rtFacts = [ordered]@{ path = $location.Path; source = $location.Source; authority = $location.Authority; exists = (Test-Path -LiteralPath $location.Path -PathType Leaf) }
    try {
        $runtime = Resolve-DailyBriefRuntime -Stage 'core'
        $rtFacts.machine_id = $runtime.machine_id
        $rtFacts.data_root = $runtime.data_root
        $note = if ($location.Overridden) { "（由 $($script:DailyBriefRuntimeEnvVar) 指定；每个运行 Daily Brief 的 Agent / 定时任务都必须设置同一变量）" } else { '' }
        & $add (New-DailyBriefDoctorCheck 'runtime' 'machine' '本机运行配置' $true 'ok' 'ok' "已找到并通过校验：$($location.Path)$note" $rtFacts)
    }
    catch {
        $msg = $_.Exception.Message
        $rtFacts.error = $msg
        $init = "pwsh -File `"$(Join-Path $scripts 'init-runtime.ps1')`""
        if ($location.Overridden -and -not $rtFacts.exists) {
            & $add (New-DailyBriefDoctorCheck 'runtime' 'machine' '本机运行配置' $true 'error' 'override_missing' "$($script:DailyBriefRuntimeEnvVar) 指向的文件不存在：$($location.Path)" $rtFacts "修正或取消该环境变量，或在该位置运行 $init。")
        }
        elseif (-not $rtFacts.exists) {
            $legacy = @(Find-DailyBriefLegacyRuntimeConfigs -Roots $Roots)
            if ($legacy.Count -gt 0) {
                & $add (New-DailyBriefDoctorCheck 'runtime' 'machine' '本机运行配置' $true 'error' 'needs_migration' "新位置还没有运行配置，但旧位置有 $($legacy.Count) 份（Issue #37 之前的位置，新版本不再读取）。" $rtFacts "pwsh -File `"$(Join-Path $scripts 'migrate-runtime.ps1')`" 先检查，再加 -Apply。")
            }
            elseif ($context.Packaged -eq 'packaged') {
                & $add (New-DailyBriefDoctorCheck 'runtime' 'machine' '本机运行配置' $true 'unknown' 'not_visible' "当前（打包应用内的）进程看不到运行配置：$($location.Path)。" $rtFacts '从普通终端再运行一次 Doctor 确认。')
            }
            else {
                & $add (New-DailyBriefDoctorCheck 'runtime' 'machine' '本机运行配置' $true 'error' 'not_initialized' "这台电脑还没有初始化运行配置（$($location.Path)）。如果你的 Agent 平台用 $($script:DailyBriefRuntimeEnvVar) 指向了别处，请在那个环境里运行 Doctor。" $rtFacts $init)
            }
        }
        else {
            & $add (New-DailyBriefDoctorCheck 'runtime' 'machine' '本机运行配置' $true 'error' 'invalid' "运行配置存在但无法使用：$msg" $rtFacts "按提示修正，或运行 $init -Update。")
        }
    }

    # ---- legacy runtime copies (optional) --------------------------------------
    try {
        $plan = Get-DailyBriefRuntimeMigrationPlan -Roots $Roots -SkillRoot $skillRoot
        $lf = [ordered]@{ migration_state = $plan.State; copies = @($plan.Legacy | ForEach-Object { [ordered]@{ kind = $_.Kind; package = $_.Package; path = $_.Path; valid = $_.Valid; matches_target = $_.MatchesTarget } }) }
        $migrate = "pwsh -File `"$(Join-Path $scripts 'migrate-runtime.ps1')`""
        switch ($plan.State) {
            { $_ -in @('no_legacy', 'nothing_to_migrate') } { & $add (New-DailyBriefDoctorCheck 'legacy_runtime' 'machine' '旧位置的运行配置' $false 'ok' $plan.State '旧位置没有运行配置。' $lf) }
            'already_migrated' { & $add (New-DailyBriefDoctorCheck 'legacy_runtime' 'machine' '旧位置的运行配置' $false 'attention' $plan.State "旧位置还有 $(@($plan.Legacy).Count) 份与新位置内容相同的副本，已不再使用。" $lf '确认新位置正常运行一段时间后，可以手动删除这些旧文件。') }
            'conflict' { & $add (New-DailyBriefDoctorCheck 'legacy_runtime' 'machine' '旧位置的运行配置' $false 'attention' $plan.State ($plan.Reasons -join ' ') $lf "由你或 Agent 判断哪份正确；$migrate 会说明差异，不会覆盖。") }
            default { & $add (New-DailyBriefDoctorCheck 'legacy_runtime' 'machine' '旧位置的运行配置' $false 'attention' $plan.State ($plan.Reasons -join ' ') $lf $migrate) }
        }
    }
    catch {
        & $add (New-DailyBriefDoctorCheck 'legacy_runtime' 'machine' '旧位置的运行配置' $false 'unknown' 'check_failed' "检查没有完成：$($_.Exception.Message)" ([ordered]@{}))
    }

    # ---- data root ---------------------------------------------------------------
    if ($null -ne $runtime) {
        $sub = [ordered]@{}
        foreach ($p in @(@('status', $runtime.status.root), @('evidence', $runtime.evidence.root), @('knowledge', $runtime.knowledge.root), @('archive', $runtime.output.archive_root))) {
            $sub[$p[0]] = (Test-Path -LiteralPath $p[1] -PathType Container)
        }
        & $add (New-DailyBriefDoctorCheck 'data_root' 'machine' 'Daily Brief 数据目录' $true 'ok' 'ok' "数据目录存在：$($runtime.data_root)（尚不存在的子目录由第一次写入的阶段创建）。" ([ordered]@{ path = $runtime.data_root; subdirectories_present = $sub }))
    }
    else {
        & $add (New-DailyBriefDoctorCheck 'data_root' 'machine' 'Daily Brief 数据目录' $true 'unknown' 'runtime_unresolved' '本机运行配置无法解析，因此无法确认数据目录。' ([ordered]@{}))
    }

    # ---- config + profiles ---------------------------------------------------------
    $validator = Join-Path $scripts 'validate-config.ps1'
    $vout = @(& pwsh -NoProfile -File $validator -ConfigRoot $ConfigRoot 2>&1 | ForEach-Object { [string]$_ })
    $vcode = $LASTEXITCODE
    $issues = @($vout | Where-Object { $_ -match '^(ERROR|WARN) ' })
    $vsum = [string]@($vout | Where-Object { $_ -match '^CONFIG_VALIDATION|^USAGE_ERROR' } | Select-Object -Last 1)
    $cfgFacts = [ordered]@{ config_root = $ConfigRoot; exit_code = $vcode; summary = $vsum; issues = $issues }
    switch ($vcode) {
        0 { & $add (New-DailyBriefDoctorCheck 'config' 'core' '配置一致性' $true 'ok' 'valid' '两份配置、全部 Profile 快照和校验规则一致。' $cfgFacts) }
        1 { & $add (New-DailyBriefDoctorCheck 'config' 'core' '配置一致性' $true 'error' 'invalid' "配置校验发现 $(@($issues | Where-Object { $_ -match '^ERROR' }).Count) 个错误。" $cfgFacts "pwsh -File `"$validator`" 查看详情，让 Agent 修复。") }
        default { & $add (New-DailyBriefDoctorCheck 'config' 'core' '配置一致性' $true 'unknown' 'check_failed' "配置校验没有完成：$vsum" $cfgFacts) }
    }

    $brief = $null
    try { $brief = Get-Content -LiteralPath (Join-Path $ConfigRoot 'daily-brief.config.json') -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop } catch { }
    $profilesRoot = Join-Path $ConfigRoot 'profiles'
    $ids = @(if (Test-Path -LiteralPath $profilesRoot) { Get-ChildItem -LiteralPath $profilesRoot -Directory | Where-Object { -not $_.Name.StartsWith('.') } | Sort-Object Name | ForEach-Object Name })
    $activeId = if ($brief) { [string]$brief.profile.id } else { '' }
    $pf = [ordered]@{ active = $activeId; display_name = $(if ($brief) { [string]$brief.profile.display_name } else { '' }); timezone = $(if ($brief) { [string]$brief.timezone } else { '' }); profiles = $ids }
    if (-not $brief) {
        & $add (New-DailyBriefDoctorCheck 'profile' 'core' '当前环境（Location Profile）' $true 'error' 'unreadable' '无法读取 config/daily-brief.config.json。' $pf)
    }
    elseif ($ids -notcontains $activeId) {
        & $add (New-DailyBriefDoctorCheck 'profile' 'core' '当前环境（Location Profile）' $true 'error' 'active_snapshot_missing' "当前环境 '$activeId' 在 config/profiles/ 下没有快照。" $pf)
    }
    else {
        $pst = if ($vcode -eq 0) { 'ok' } elseif ($vcode -eq 1) { 'attention' } else { 'unknown' }
        & $add (New-DailyBriefDoctorCheck 'profile' 'core' '当前环境（Location Profile）' $true $pst 'active' "当前环境：$($pf.display_name)（$activeId，$($pf.timezone)），共 $($ids.Count) 个环境。" $pf)
    }

    # ---- email (required while automatic delivery is on) -----------------------------
    $autoSend = -not ($brief -and $brief.send_if_ready -and $brief.send_if_ready.enabled -eq $false)
    $ef = [ordered]@{ auto_send = $autoSend }
    if ($null -eq $runtime) {
        & $add (New-DailyBriefDoctorCheck 'email' 'capability' '邮件发送工具' $autoSend 'unknown' 'runtime_unresolved' '本机运行配置无法解析，因此无法确认邮件工具。' $ef)
    }
    else {
        $ef.command = $runtime.email.command
        if ($runtime.email.available) {
            & $add (New-DailyBriefDoctorCheck 'email' 'capability' '邮件发送工具' $autoSend 'ok' 'detected' '邮件工具已配置，文件存在。' $ef)
        }
        elseif (-not $autoSend) {
            & $add (New-DailyBriefDoctorCheck 'email' 'capability' '邮件发送工具' $false 'ok' 'not_needed' '自动发送已关闭，这台电脑不需要邮件工具。' $ef)
        }
        elseif ($null -eq $runtime.email.command) {
            & $add (New-DailyBriefDoctorCheck 'email' 'capability' '邮件发送工具' $true 'attention' 'not_configured' '没有配置邮件工具：简报会生成，但正式发送会被拦下（fail closed）。' $ef "pwsh -File `"$(Join-Path $scripts 'init-runtime.ps1')`" -EmailCommand <绝对路径> -Update")
        }
        else {
            & $add (New-DailyBriefDoctorCheck 'email' 'capability' '邮件发送工具' $true 'attention' 'missing' "配置的邮件工具在当前进程看不到：$($runtime.email.command)" $ef '确认文件位置；如果工具移动过，用 init-runtime.ps1 -Update 更新。')
        }
    }

    # ---- scheduler / notification / web (optional capabilities) ---------------------
    $sched = if ($IsWindows) { Get-Command schtasks.exe -ErrorAction SilentlyContinue } elseif ($IsMacOS) { Get-Command launchctl -ErrorAction SilentlyContinue } else { Get-Command crontab -ErrorAction SilentlyContinue }
    $sf = [ordered]@{ os_scheduler = $(if ($sched) { $sched.Source } else { $null }); daily_jobs_verifiable = $false }
    if ($sched) { & $add (New-DailyBriefDoctorCheck 'scheduler' 'capability' '定时任务能力' $false 'ok' 'os_scheduler_available' '系统定时器可用。Daily Brief 的每日任务由你的 Agent 平台按 config 的 schedule 运行，这里无法确认那些任务是否已设置。' $sf) }
    else { & $add (New-DailyBriefDoctorCheck 'scheduler' 'capability' '定时任务能力' $false 'unknown' 'not_detected' '没有找到系统定时器；每日任务通常由 Agent 平台调度，这里无法确认。' $sf) }

    $method = 'none'
    if ($IsWindows) {
        try { $null = [Type]::GetType('Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType=WindowsRuntime', $true); $method = 'toast' } catch { }
        if ($method -eq 'none') { try { Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop; $method = 'balloon' } catch { } }
    }
    $nf = [ordered]@{ method = $method; script = (Join-Path $scripts 'notify-desktop.ps1') }
    if ($method -ne 'none') { & $add (New-DailyBriefDoctorCheck 'notification' 'capability' '桌面通知' $false 'ok' $method "兜底检查需要你处理时会弹出桌面通知（$method）。" $nf) }
    elseif ($IsWindows) { & $add (New-DailyBriefDoctorCheck 'notification' 'capability' '桌面通知' $false 'attention' 'unavailable' '桌面通知不可用，兜底检查的提醒只会写进运行输出。' $nf) }
    else { & $add (New-DailyBriefDoctorCheck 'notification' 'capability' '桌面通知' $false 'unknown' 'not_adapted' 'notify-desktop.ps1 只实现了 Windows，其他平台需要适配。' $nf) }

    & $add (New-DailyBriefDoctorCheck 'web_search' 'capability' '网页搜索与打开' $false 'unknown' 'agent_provided' '采集新闻和天气需要执行 Agent 自带的搜索 / 打开网页能力，脚本无法检测。' ([ordered]@{}))

    # ---- agent tools (facts only) ---------------------------------------------------
    $tools = foreach ($p in $script:DailyBriefAgentToolProbes) {
        $evidence = New-Object System.Collections.Generic.List[string]
        $stateTool = 'not_detected'
        try {
            foreach ($c in $p.commands) { $cmd = Get-Command $c -ErrorAction SilentlyContinue | Select-Object -First 1; if ($cmd) { $evidence.Add("command: $($cmd.Source)") } }
            foreach ($d in $p.home_dirs) { $dp = Join-Path $Roots.UserHome $d; if (Test-Path -LiteralPath $dp -PathType Container) { $evidence.Add("home dir: ~/$d") } }
            if ($evidence.Count) { $stateTool = 'detected' }
        }
        catch { $stateTool = 'unknown'; $evidence.Add($_.Exception.Message) }
        [ordered]@{ id = $p.id; label = $p.label; state = $stateTool; evidence = @($evidence) }
    }
    $detected = @($tools | Where-Object { $_.state -eq 'detected' } | ForEach-Object { $_.label })
    & $add (New-DailyBriefDoctorCheck 'agent_tools' 'agent' '已安装的 Agent 工具' $false 'ok' 'facts' $(if ($detected.Count) { "检测到：$($detected -join '、')。只是事实记录，Daily Brief 不依赖其中任何一个。" } else { '没有检测到常见的 Agent 工具（只是事实记录）。' }) ([ordered]@{ tools = @($tools) }))

    # ---- skill repository (optional) ----------------------------------------------------
    if ($git) {
        $branch = (& $git.Source -C $skillRoot rev-parse --abbrev-ref HEAD 2>$null) -join ''
        $gitOk = ($LASTEXITCODE -eq 0)
        if ($gitOk) {
            $head = (& $git.Source -C $skillRoot rev-parse --short HEAD 2>$null) -join ''
            $dirty = @(& $git.Source -C $skillRoot status --porcelain 2>$null | Where-Object { $_ })
            $gf = [ordered]@{ branch = $branch; head = $head; changed_files = $dirty.Count }
            if ($dirty.Count) { & $add (New-DailyBriefDoctorCheck 'skill_repo' 'core' 'Skill 仓库' $false 'attention' 'uncommitted_changes' "$branch @ $head，有 $($dirty.Count) 个文件的改动未提交。" $gf) }
            else { & $add (New-DailyBriefDoctorCheck 'skill_repo' 'core' 'Skill 仓库' $false 'ok' 'clean' "$branch @ $head，无未提交改动。" $gf) }
        }
        else { & $add (New-DailyBriefDoctorCheck 'skill_repo' 'core' 'Skill 仓库' $false 'unknown' 'not_a_repository' 'skill 目录不是 Git 仓库（例如复制安装）。' ([ordered]@{})) }
    }
    else { & $add (New-DailyBriefDoctorCheck 'skill_repo' 'core' 'Skill 仓库' $false 'unknown' 'git_missing' '没有 git，无法确认仓库状态。' ([ordered]@{})) }

    # ---- overall -------------------------------------------------------------------------
    $overall = 'ok'
    foreach ($c in $checks) {
        if ($c.required -and $script:DailyBriefDoctorRank[$c.status] -gt $script:DailyBriefDoctorRank[$overall]) { $overall = $c.status }
    }
    $counts = [ordered]@{ ok = 0; attention = 0; unknown = 0; error = 0 }
    foreach ($c in $checks) { $counts[$c.status]++ }

    return [ordered]@{
        schema       = 'daily-brief/doctor@1'
        generated_at = (Get-Date).ToString('o')
        skill_root   = $skillRoot
        overall      = $overall
        overall_label = $script:DailyBriefDoctorLabels[$overall]
        counts       = $counts
        labels       = $script:DailyBriefDoctorLabels
        context      = [ordered]@{ platform = $context.Platform; packaged = $context.Packaged; package_full_name = $context.PackageFullName; simulated_roots = [bool]$Roots.Simulated; runtime_path = $location.Path; runtime_source = $location.Source }
        checks       = $checks.ToArray()
    }
}
