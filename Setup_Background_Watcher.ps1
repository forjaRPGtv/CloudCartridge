# ==============================================================================
# Setup_Background_Watcher.ps1 - Inicializacao Silenciosa com o Windows
# Registra inicio automatico em HKCU\...\Run (visivel no Gerenciador de Tarefas,
# sem janela preta e sem admin) + tarefa agendada de respaldo por usuario.
# ==============================================================================

[CmdletBinding()]
param(
    [switch]$Apply,
    [switch]$Uninstall,
    [switch]$Status,
    [switch]$DryRun,
    [string]$TaskName = 'CloudCartridge-Watcher',
    [string]$TrayTaskName = 'CloudCartridge-Tray'
)

$ErrorActionPreference = 'Stop'
$scriptDir = $PSScriptRoot
$watcherScript = Join-Path $scriptDir 'CloudROM_Watcher.ps1'
$trayScript = Join-Path $scriptDir 'CloudCartridge.Tray.ps1'
$appDataDir = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'CloudCartridge'
$logPath = Join-Path $appDataDir 'watcher.log'
$runKeyPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$watcherVbs = Join-Path $appDataDir 'Start_CloudCartridge_Watcher.vbs'
$trayVbs = Join-Path $appDataDir 'Start_CloudCartridge_Tray.vbs'

if (-not (Test-Path -LiteralPath $watcherScript -PathType Leaf)) {
    throw "Script do Watcher nao encontrado: $watcherScript"
}

function Get-RunningWatcherProcesses {
    try {
        $selfPid = $PID
        $selfProc = Get-CimInstance Win32_Process -Filter "ProcessId = $selfPid" -ErrorAction SilentlyContinue
        $parentPid = if ($selfProc) { [int]$selfProc.ParentProcessId } else { -1 }
        return @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe' OR Name = 'pwsh.exe'" -ErrorAction SilentlyContinue |
            Where-Object {
                $_.ProcessId -ne $selfPid -and
                $_.ProcessId -ne $parentPid -and
                $_.CommandLine -and
                $_.CommandLine -notmatch '(?i)(^|\s)-(Command|EncodedCommand|c|e)\s' -and
                $_.CommandLine -match '(?i)-File\s+["'']?[^"'']*CloudROM_Watcher\.ps1["'']?'
            })
    } catch {
        return @()
    }
}

function Get-RunningTrayProcesses {
    try {
        $selfPid = $PID
        $selfProc = Get-CimInstance Win32_Process -Filter "ProcessId = $selfPid" -ErrorAction SilentlyContinue
        $parentPid = if ($selfProc) { [int]$selfProc.ParentProcessId } else { -1 }
        return @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe' OR Name = 'pwsh.exe'" -ErrorAction SilentlyContinue |
            Where-Object {
                $_.ProcessId -ne $selfPid -and
                $_.ProcessId -ne $parentPid -and
                $_.CommandLine -and
                $_.CommandLine -notmatch '(?i)(^|\s)-(Command|EncodedCommand|c|e)\s' -and
                $_.CommandLine -match '(?i)-File\s+["'']?[^"'']*CloudCartridge\.Tray\.ps1["'']?'
            })
    } catch {
        return @()
    }
}

function Test-StartupRunEntry ([string]$Name) {
    try {
        $props = Get-ItemProperty -LiteralPath $runKeyPath -Name $Name -ErrorAction SilentlyContinue
        return ($null -ne $props -and -not [string]::IsNullOrWhiteSpace([string]$props.$Name))
    } catch {
        return $false
    }
}

function Write-SilentVbsLauncher ([string]$VbsPath, [string]$TargetScript, [string]$ExtraArgs = '') {
    $dir = Split-Path -Parent $VbsPath
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $escapedScript = $TargetScript.Replace('"', '""')
    $escapedPs = $psExe.Replace('"', '""')
    $extra = if ([string]::IsNullOrWhiteSpace($ExtraArgs)) { '' } else { " $ExtraArgs" }
    # Aguarda ate 30s caso o disco secundario/rede ainda esteja montando no boot do Windows
    $vbsContent = @"
Option Explicit
Dim fso, sh, i, target, cmd
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
target = "$escapedScript"
For i = 1 To 30
    If fso.FileExists(target) Then Exit For
    WScript.Sleep 1000
Next
If fso.FileExists(target) Then
    cmd = """$escapedPs"" -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & target & """$extra"
    sh.Run cmd, 0, False
End If
"@
    [System.IO.File]::WriteAllText($VbsPath, $vbsContent, [System.Text.Encoding]::ASCII)
}

if ($Status -or (-not $Apply -and -not $Uninstall -and -not $DryRun)) {
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    $trayTask = Get-ScheduledTask -TaskName $TrayTaskName -ErrorAction SilentlyContinue
    $procs = @(Get-RunningWatcherProcesses)
    $trayProcs = @(Get-RunningTrayProcesses)
    $runWatcher = Test-StartupRunEntry $TaskName
    $runTray = Test-StartupRunEntry $TrayTaskName
    $report = [PSCustomObject]@{
        task_name           = $TaskName
        startup_run_watcher = $runWatcher
        startup_run_tray    = $runTray
        task_registered     = ($null -ne $task)
        task_state          = if ($task) { [string]$task.State } else { 'NotInstalled' }
        watcher_running     = ($procs.Count -gt 0)
        watcher_pids        = @($procs | ForEach-Object { [int]$_.ProcessId })
        tray_registered     = ($null -ne $trayTask)
        tray_running        = ($trayProcs.Count -gt 0)
        tray_pids           = @($trayProcs | ForEach-Object { [int]$_.ProcessId })
        watcher_script      = $watcherScript
        log_path            = $logPath
    }
    $report | ConvertTo-Json -Depth 4
    exit 0
}

if ($Uninstall) {
    if ($DryRun) {
        Write-Host "[PREVIA] Removeria inicializacao do Windows (HKCU Run + tarefas '$TaskName' e '$TrayTaskName') e encerraria processos ativos." -ForegroundColor Yellow
        exit 0
    }
    foreach ($rn in @($TaskName, $TrayTaskName)) {
        if (Test-StartupRunEntry $rn) {
            Remove-ItemProperty -LiteralPath $runKeyPath -Name $rn -ErrorAction SilentlyContinue
            Write-Host "[OK] Entrada de inicializacao '$rn' removida de HKCU Run." -ForegroundColor Green
        }
    }
    foreach ($vf in @($watcherVbs, $trayVbs)) {
        if (Test-Path -LiteralPath $vf -PathType Leaf) {
            Remove-Item -LiteralPath $vf -Force -ErrorAction SilentlyContinue
        }
    }
    foreach ($tn in @($TaskName, $TrayTaskName)) {
        $existing = Get-ScheduledTask -TaskName $tn -ErrorAction SilentlyContinue
        if ($existing) {
            Stop-ScheduledTask -TaskName $tn -ErrorAction SilentlyContinue
            Unregister-ScheduledTask -TaskName $tn -Confirm:$false
            Write-Host "[OK] Tarefa agendada '$tn' removida." -ForegroundColor Green
        }
    }
    foreach ($p in @(Get-RunningWatcherProcesses) + @(Get-RunningTrayProcesses)) {
        Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
        Write-Host "[OK] Processo encerrado (PID $($p.ProcessId))." -ForegroundColor Green
    }
    exit 0
}

$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$wscriptExe = Join-Path $env:SystemRoot 'System32\wscript.exe'
$taskArgs = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$watcherScript`" -Hidden"

if ($DryRun -and -not $Apply) {
    Write-Host "[PREVIA] Configuraria inicializacao automatica com o Windows ($env:USERNAME):" -ForegroundColor Yellow
    Write-Host "  Registro HKCU Run : $TaskName e $TrayTaskName (via wscript silencioso, sem janela preta)" -ForegroundColor Gray
    Write-Host "  Tarefa agendada   : '$TaskName' e '$TrayTaskName' (gatilho Ao fazer logon + 15s)" -ForegroundColor Gray
    Write-Host "  Comando Watcher   : $psExe $taskArgs" -ForegroundColor Gray
    Write-Host '  Use -Apply para registrar e iniciar agora.' -ForegroundColor Cyan
    exit 0
}

# 1. Inicializacao primaria via HKCU\...\Run (visivel no Gerenciador de Tarefas -> Aplicativos de inicializacao)
Write-SilentVbsLauncher -VbsPath $watcherVbs -TargetScript $watcherScript -ExtraArgs '-Hidden'
Set-ItemProperty -LiteralPath $runKeyPath -Name $TaskName -Value "`"$wscriptExe`" //B //NoLogo `"$watcherVbs`""
Write-Host "[OK] Inicializacao com o Windows ativada para '$TaskName' (HKCU Run)." -ForegroundColor Green

if (Test-Path -LiteralPath $trayScript -PathType Leaf) {
    Write-SilentVbsLauncher -VbsPath $trayVbs -TargetScript $trayScript
    Set-ItemProperty -LiteralPath $runKeyPath -Name $TrayTaskName -Value "`"$wscriptExe`" //B //NoLogo `"$trayVbs`""
    Write-Host "[OK] Inicializacao com o Windows ativada para '$TrayTaskName' (HKCU Run)." -ForegroundColor Green
}

# 2. Tarefa agendada de respaldo (com atraso de 15s para garantir explorer.exe e discos prontos; Mutex impede duplicacao)
$action = New-ScheduledTaskAction -Execute $psExe -Argument $taskArgs -WorkingDirectory $scriptDir
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$trigger.Delay = 'PT15S'
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit ([TimeSpan]::Zero) `
    -MultipleInstances IgnoreNew `
    -StartWhenAvailable

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'Inicia silenciosamente o monitor de telemetria CloudCartridge ao fazer login para detectar jogos abertos no RetroArch.' -Force | Out-Null
Write-Host "[OK] Tarefa agendada '$TaskName' registrada para o usuario $env:USERNAME." -ForegroundColor Green

# Reiniciar processo em segundo plano via launcher silencioso para garantir versao atualizada
Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
foreach ($p in @(Get-RunningWatcherProcesses)) {
    Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
}
Start-Sleep -Milliseconds 400
Start-Process -FilePath $wscriptExe -ArgumentList "//B //NoLogo `"$watcherVbs`"" -WindowStyle Hidden
Start-Sleep -Milliseconds 1500

$running = @(Get-RunningWatcherProcesses)
if ($running.Count -gt 0) {
    Write-Host "[OK] CloudROM Watcher ativo em segundo plano (PID: $(($running | ForEach-Object { $_.ProcessId }) -join ', '))." -ForegroundColor Green
} else {
    Write-Warning ("O servico foi registrado, mas o processo ainda nao apareceu na lista ativa. Verifique o log em: $logPath")
}

if (Test-Path -LiteralPath $trayScript -PathType Leaf) {
    $trayArgs = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$trayScript`""
    $trayAction = New-ScheduledTaskAction -Execute $psExe -Argument $trayArgs -WorkingDirectory $scriptDir
    Register-ScheduledTask -TaskName $TrayTaskName -Action $trayAction -Trigger $trigger -Principal $principal -Settings $settings -Description 'Icone da bandeja do sistema CloudCartridge com atalhos rapidos de cache, saves e diagnostico.' -Force | Out-Null
    Stop-ScheduledTask -TaskName $TrayTaskName -ErrorAction SilentlyContinue
    foreach ($p in @(Get-RunningTrayProcesses)) {
        Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Milliseconds 400
    Start-Process -FilePath $wscriptExe -ArgumentList "//B //NoLogo `"$trayVbs`"" -WindowStyle Hidden
    Start-Sleep -Milliseconds 1500
    $trayRunning = @(Get-RunningTrayProcesses)
    if ($trayRunning.Count -gt 0) {
        Write-Host "[OK] Icone da bandeja CloudCartridge ativo (PID: $(($trayRunning | ForEach-Object { $_.ProcessId }) -join ', '))." -ForegroundColor Green
    }
}
