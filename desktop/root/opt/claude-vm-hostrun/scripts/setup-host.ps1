# claude-vm-hostrun Windows 宿主机端初始化脚本（由容器内 box-hostrun-setup 通过 SSH 自动执行）
# 做三件事，可重复运行：
#   1. 创建任务日志目录 ~/.cache/vmjobs、配置与清单目录 ~/.config/claude-vm-hostrun、共用 skill 库 ~/.agents/skills
#   2. 部署/更新 Windows 原生任务执行器 ~/.config/claude-vm-hostrun/hostjob.ps1（支持前后台守护、断线接回、进程树终止）
#   3. 采集物理宿主机硬件规格（CPU、核数、内存、独立显卡型号）与可用 Shell，回传给容器写入 CLAUDE.md
param([string]$HostJobB64 = '')

$ErrorActionPreference = 'Stop'
$utf8NoBom = New-Object Text.UTF8Encoding($false)
$utf8Bom   = New-Object Text.UTF8Encoding($true)
[Console]::OutputEncoding = $utf8NoBom
$OutputEncoding           = $utf8NoBom

function Log([string]$msg) { Write-Output "[setup-host] $msg" }

$homeRaw = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
$homeNorm = ($homeRaw -replace '\\', '/').TrimEnd('/')

$jobsDir   = Join-Path $homeRaw '.cache\vmjobs'
$confDir   = Join-Path $homeRaw '.config\claude-vm-hostrun'
$skillsDir = Join-Path $homeRaw '.agents\skills'
New-Item -ItemType Directory -Force -Path $jobsDir, $confDir, $skillsDir | Out-Null

$manifest = Join-Path $confDir 'manifest'
if (-not (Test-Path -LiteralPath $manifest)) {
    [IO.File]::WriteAllText($manifest, '', $utf8NoBom)
}

if ($HostJobB64) {
    $hjText = $utf8NoBom.GetString([Convert]::FromBase64String($HostJobB64))
    $hjPath = Join-Path $confDir 'hostjob.ps1'
    [IO.File]::WriteAllText($hjPath, $hjText, $utf8Bom)
    Log "已部署 Windows 任务执行引擎：$hjPath"
}

$pwsh = Get-Command pwsh.exe -ErrorAction SilentlyContinue
$gitBash = @(
    "$env:ProgramFiles\Git\bin\bash.exe",
    "${env:ProgramFiles(x86)}\Git\bin\bash.exe",
    "$env:LOCALAPPDATA\Programs\Git\bin\bash.exe"
) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1

$shellName = if ($pwsh) { 'PowerShell 7 (pwsh)' } else { 'Windows PowerShell 5.1' }
Log "宿主机 Shell：$shellName$(if ($gitBash) { ' + Git Bash' } else { '' })"
Log "任务日志目录：$jobsDir（独立后台进程守护，断线可接回，无需 tmux）"

$cpu = ''
try { $cpu = ((Get-CimInstance Win32_Processor | Select-Object -First 1 -ExpandProperty Name) -replace '\s+', ' ').Trim() } catch { }
if (-not $cpu) { $cpu = $env:PROCESSOR_IDENTIFIER }
$ncpu = [Environment]::ProcessorCount
$memGb = 0
try { $memGb = [int][math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB) } catch { }
$gpus = ''
try {
    $gpus = (@(Get-CimInstance Win32_VideoController | ForEach-Object { $_.Name } |
        Where-Object { $_ -and $_ -notmatch 'Microsoft Basic|Remote Desktop|Virtual|Parsec|Indirect' } |
        Select-Object -Unique) -join ' + ').Trim()
} catch { }

$spec = "${cpu}，${ncpu} 核"
if ($memGb -gt 0) { $spec = "${spec}，${memGb} GB 内存" }
if ($gpus) { $spec = "${spec}，${gpus}" }

Write-Output "HOST_OS=windows"
Write-Output "HOST_HOME=$homeNorm"
Write-Output "HOST_SPEC=$spec"
Write-Output "HOST_SHELL=$(if ($pwsh) { 'pwsh' } elseif ($gitBash) { 'powershell+gitbash' } else { 'powershell' })"
Write-Output "HOST_HAS_TMUX=1"
Write-Output "HOST_KEYCHAIN=1"
