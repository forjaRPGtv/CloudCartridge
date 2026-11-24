# ==============================================================================
# CloudROM Watcher - Guardiao de Telemetria Universal para RetroArch & Standalone
# Monitora content_history.lpl e processos de emuladores para disparar a Telemetria
# Arthur Reis Projetos
# ==============================================================================

[CmdletBinding()]
param (
    [switch]$StayActive = $true,
    [switch]$Hidden = $false,
    [switch]$Once = $false,
    [string]$ConfigPath = '',
    [string]$LogPath = ''
)

$ErrorActionPreference = 'Stop'
try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
} catch {}

$scriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $ConfigPath = Join-Path $scriptDir 'config.json'
}
if ([string]::IsNullOrWhiteSpace($LogPath)) {
    $LogPath = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'CloudCartridge\watcher.log'
}
$modulePath = Join-Path $scriptDir 'CloudCartridge.Core.psm1'
Import-Module $modulePath -Force
$config = Get-CloudCartridgeConfig -ConfigPath $ConfigPath
$baseDir = $config.local_roms_path
$telemetryScript = Join-Path $scriptDir 'CloudROM_Telemetry.ps1'

function Write-WatcherLog {
    param(
        [string]$Message,
        [string]$Level = 'INFO',
        [ConsoleColor]$Color = [ConsoleColor]::Gray
    )
    $line = '[{0}] [{1}] {2}' -f ([DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')), $Level, $Message
    if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
        try {
            $logDir = [System.IO.Path]::GetDirectoryName($LogPath)
            if ($logDir -and -not (Test-Path -LiteralPath $logDir)) {
                New-Item -ItemType Directory -Path $logDir -Force | Out-Null
            }
            if ((Test-Path -LiteralPath $LogPath) -and (Get-Item -LiteralPath $LogPath).Length -gt 512KB) {
                $tail = @(Get-Content -LiteralPath $LogPath -Tail 200 -Encoding UTF8 -ErrorAction SilentlyContinue)
                [System.IO.File]::WriteAllLines($LogPath, $tail, [System.Text.Encoding]::UTF8)
            }
            [System.IO.File]::AppendAllText($LogPath, ($line + [Environment]::NewLine), [System.Text.Encoding]::UTF8)
        } catch {}
    }
    if (-not $Hidden) {
        try {
            if ([Console]::IsOutputRedirected) {
                Write-Output $line
            } else {
                Write-Host $Message -ForegroundColor $Color
            }
        } catch {}
    }
}

function Resolve-RetroArchHistoryPath ([string]$retroArchExePath) {
    if ([string]::IsNullOrWhiteSpace($retroArchExePath)) { return '' }
    $raDir = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetFullPath($retroArchExePath))
    $raCfg = Join-Path $raDir 'retroarch.cfg'
    if (Test-Path -LiteralPath $raCfg -PathType Leaf) {
        try {
            $match = Select-String -LiteralPath $raCfg -Pattern '^\s*content_history_path\s*=\s*"([^"]+)"' -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($match -and $match.Matches.Count -gt 0) {
                $rawPath = $match.Matches[0].Groups[1].Value.Trim()
                if ($rawPath -like ':\*' -or $rawPath -like ':/*') {
                    return Join-Path $raDir ($rawPath.Substring(2).Replace('/', '\'))
                }
                if ([System.IO.Path]::IsPathRooted($rawPath)) {
                    return $rawPath.Replace('/', '\')
                }
                return Join-Path $raDir ($rawPath.Replace('/', '\'))
            }
        } catch {}
    }
    $builtinHistory = Join-Path $raDir 'playlists\builtin\content_history.lpl'
    if (Test-Path -LiteralPath $builtinHistory -PathType Leaf) { return $builtinHistory }
    $rootHistory = Join-Path $raDir 'content_history.lpl'
    if (Test-Path -LiteralPath $rootHistory -PathType Leaf) { return $rootHistory }
    return $builtinHistory
}

function Get-WatcherMutexName ([string]$pathSeed) {
    $norm = ([System.IO.Path]::GetFullPath($pathSeed)).ToLowerInvariant()
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($norm))
        $hex = ([System.BitConverter]::ToString($bytes) -replace '-', '').Substring(0, 16)
        return "Local\CloudCartridge_Watcher_$hex"
    } finally {
        $sha.Dispose()
    }
}

# Trava de instancia unica por configuracao (evita janelas duplicadas)
$mutexName = Get-WatcherMutexName $ConfigPath
$mutexCreatedNew = $false
$watcherMutex = New-Object System.Threading.Mutex($true, $mutexName, [ref]$mutexCreatedNew)
if (-not $mutexCreatedNew) {
    Write-WatcherLog -Message 'Outra instancia do CloudROM Watcher ja esta ativa para esta configuracao. Encerrando instancia duplicada.' -Level 'INFO' -Color Yellow
    $watcherMutex.Dispose()
    exit 0
}

$historyFile = Resolve-RetroArchHistoryPath $config.retroarch_path

# Extensoes suportadas de jogos (RetroArch + Standalone)
$validExtensions = @(
    '.7z', '.zip', '.chd', '.iso', '.cso', '.bin', '.cue', '.m3u',
    '.pbp', '.wbfs', '.rvz', '.nes', '.fds', '.sfc', '.smc', '.gba',
    '.gb', '.gbc', '.n64', '.z64', '.v64', '.nds', '.3ds', '.cia',
    '.sms', '.gg', '.md', '.gen', '.32x', '.pce', '.ngp', '.ngc',
    '.ws', '.wsc', '.a26', '.a52', '.a78', '.lnx', '.vec', '.j64',
    '.gdi', '.cdi', '.ccd', '.wux', '.wud', '.rpx', '.nsp', '.xci'
)

# Emuladores Standalone suportados
$standaloneProcs = @(
    'pcsx2-qt', 'Dolphin', 'Cemu', 'rpcs3', 'citra-qt', 'duckstation-qt-x64-ReleaseLTCG'
)

# Cache em memoria para evitar abrir multiplas janelas para o mesmo jogo
$activeGames = [System.Collections.Concurrent.ConcurrentDictionary[string, DateTime]]::new()

function Normalize-RomCandidatePath ([string]$rawPath) {
    if ([string]::IsNullOrWhiteSpace($rawPath)) { return '' }
    # RetroArch usa "arquivo.zip#rom_interna.nes" para ROMs compactadas
    $withoutArchiveMember = ($rawPath -split '#', 2)[0]
    return $withoutArchiveMember.Trim().Replace('/', '\')
}

function Trigger-TelemetryWindow ([string]$targetFile) {
    if (-not $config.enable_telemetry_hud) { return }
    $cleanPath = Normalize-RomCandidatePath $targetFile
    if ([string]::IsNullOrWhiteSpace($cleanPath)) { return }

    $ext = [System.IO.Path]::GetExtension($cleanPath).ToLowerInvariant()

    # Ignorar pastas internas de assets, saves e BIOS
    if ($cleanPath -like '*_RA_*' -or $cleanPath -like '*_INSTALLERS*' -or $cleanPath -like '*cheats*') {
        return
    }

    if ($validExtensions -notcontains $ext) {
        return
    }

    if (-not (Test-Path -LiteralPath $cleanPath -PathType Leaf) -or
        -not (Test-CloudCartridgePathWithinRoot -Path $cleanPath -Root $baseDir) -or
        -not (Test-Path -LiteralPath $telemetryScript -PathType Leaf)) {
        return
    }

    # Evitar disparos repetidos para o mesmo arquivo dentro de 15 segundos
    $now = [DateTime]::Now
    $lastTime = [DateTime]::MinValue
    if ($activeGames.TryGetValue($cleanPath, [ref]$lastTime)) {
        if (($now - $lastTime).TotalSeconds -lt 15) {
            return
        }
    }
    $activeGames[$cleanPath] = $now

    $fileName = Split-Path $cleanPath -Leaf
    Write-WatcherLog -Message "[Watcher] JOGO DETECTADO: $fileName -> Abrindo telemetria em sobreposicao." -Level 'EVENT' -Color Cyan

    # Abrir a janela de telemetria via conhost.exe para garantir tamanho fixo (66x9),
    # ancoragem no canto inferior esquerdo e AlwaysOnTop real mesmo com Windows Terminal padrao.
    # Omitir switch LaunchAfter (padrao false) para compatibilidade com powershell.exe -File no PS 5.1
    $conhostExe = Join-Path $env:SystemRoot 'System32\conhost.exe'
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $psArgs = @(
        "`"$psExe`"",
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-File', "`"$telemetryScript`"",
        '-FilePath', "`"$cleanPath`"",
        '-AlwaysOnTop',
        '-Popout'
    )

    if (Test-Path -LiteralPath $conhostExe -PathType Leaf) {
        Start-Process -FilePath $conhostExe -ArgumentList $psArgs -WindowStyle Normal
    } else {
        Start-Process -FilePath $psExe -ArgumentList ($psArgs | Select-Object -Skip 1) -WindowStyle Normal
    }
}

function Read-RetroArchHistoryLatestPath ([string]$path) {
    if ([string]::IsNullOrWhiteSpace($path) -or -not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return ''
    }
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        try {
            $raw = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
            if (-not [string]::IsNullOrWhiteSpace($raw)) {
                $data = $raw | ConvertFrom-Json
                if ($data.items -and $data.items.Count -gt 0 -and $data.items[0].path) {
                    return [string]$data.items[0].path
                }
            }
            return ''
        } catch {
            if ($attempt -lt 3) { Start-Sleep -Milliseconds 150 }
        }
    }
    return ''
}

function Get-FileSignature ([string]$path) {
    if ([string]::IsNullOrWhiteSpace($path) -or -not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return ''
    }
    try {
        $info = [System.IO.FileInfo]::new($path)
        return ('{0}|{1}' -f $info.LastWriteTimeUtc.Ticks, $info.Length)
    } catch {
        return ''
    }
}

function Check-StandaloneEmulators {
    foreach ($procName in $standaloneProcs) {
        $procs = Get-Process -Name $procName -ErrorAction SilentlyContinue
        foreach ($p in $procs) {
            try {
                $cmd = (Get-CimInstance Win32_Process -Filter "ProcessId = $($p.Id)").CommandLine
                if ($cmd -match '([A-Za-z]:\\[^"]+\.(chd|iso|cso|bin|cue|rvz|wbfs|7z|zip))') {
                    $romPath = $matches[1]
                    if (Test-Path -LiteralPath $romPath -PathType Leaf) {
                        Trigger-TelemetryWindow $romPath
                    }
                }
            } catch {}
        }
    }
}

try {
    if (-not $Hidden -and -not [Console]::IsOutputRedirected) {
        try { Clear-Host } catch {}
        Write-Host '=================================================================' -ForegroundColor Cyan
        Write-Host '      CloudROM Watcher - Guardiao de Telemetria Universal        ' -ForegroundColor Yellow
        Write-Host '=================================================================' -ForegroundColor Cyan
        Write-Host 'Status: Ativo e monitorando RetroArch e Emuladores Standalone...' -ForegroundColor White
        Write-Host 'Sempre que qualquer jogo for aberto (pelo menu ou atalho),' -ForegroundColor Gray
        Write-Host 'a janela de telemetria abrira automaticamente em sobreposicao!' -ForegroundColor Gray
        Write-Host "=================================================================`n" -ForegroundColor DarkCyan
    }

    # Capturar assinatura inicial para nao disparar download de jogos antigos ao ligar o PC
    $lastHistorySignature = Get-FileSignature $historyFile
    Write-WatcherLog -Message "Watcher iniciado (Hidden=$Hidden, History='$historyFile')." -Level 'INFO' -Color Green

    if ($Once) {
        Check-StandaloneEmulators
        exit 0
    }

    $tickCount = 0
    while ($StayActive) {
        $currentSig = Get-FileSignature $historyFile
        if (-not [string]::IsNullOrWhiteSpace($currentSig) -and $currentSig -ne $lastHistorySignature) {
            $lastHistorySignature = $currentSig
            Start-Sleep -Milliseconds 150
            $latestPath = Read-RetroArchHistoryLatestPath $historyFile
            if (-not [string]::IsNullOrWhiteSpace($latestPath)) {
                $normalized = Normalize-RomCandidatePath $latestPath
                if (Test-CloudCartridgePathWithinRoot -Path $normalized -Root $baseDir) {
                    Trigger-TelemetryWindow $latestPath
                }
            }
        }

        # Verificar emuladores standalone a cada ~2s (4 ciclos de 500ms)
        $tickCount++
        if ($tickCount -ge 4) {
            $tickCount = 0
            Check-StandaloneEmulators
        }

        Start-Sleep -Milliseconds 500
    }
} finally {
    Write-WatcherLog -Message '[Watcher] Monitor de telemetria encerrado.' -Level 'INFO' -Color Yellow
    if ($watcherMutex) {
        try { $watcherMutex.ReleaseMutex() } catch {}
        $watcherMutex.Dispose()
    }
}
