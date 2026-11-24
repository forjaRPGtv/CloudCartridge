# ==============================================================================
# Setup_Background_Watcher.ps1 - Monitor Silencioso no Logon do Windows
# Registra/remove tarefa agendada por usuario (sem admin, sem janela aberta)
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
$logPath = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'CloudCartridge\watcher.log'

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

if ($Status -or (-not $Apply -and -not $Uninstall -and -not $DryRun)) {
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    $trayTask = Get-ScheduledTask -TaskName $TrayTaskName -ErrorAction SilentlyContinue
    $procs = @(Get-RunningWatcherProcesses)
    $trayProcs = @(Get-RunningTrayProcesses)
    $report = [PSCustomObject]@{
        task_name        = $TaskName
        task_registered  = ($null -ne $task)
        task_state       = if ($task) { [string]$task.State } else { 'NotInstalled' }
        watcher_running  = ($procs.Count -gt 0)
        watcher_pids     = @($procs | ForEach-Object { [int]$_.ProcessId })
        tray_registered  = ($null -ne $trayTask)
        tray_running     = ($trayProcs.Count -gt 0)
        tray_pids        = @($trayProcs | ForEach-Object { [int]$_.ProcessId })
        watcher_script   = $watcherScript
        log_path         = $logPath
    }
    $report | ConvertTo-Json -Depth 4
    exit 0
}

if ($Uninstall) {
    if ($DryRun) {
        Write-Host "[PREVIA] Removeria as tarefas agendadas '$TaskName' e '$TrayTaskName' e encerraria processos ativos." -ForegroundColor Yellow
        exit 0
    }
    foreach ($tn in @($TaskName, $TrayTaskName)) {
        $existing = Get-ScheduledTask -TaskName $tn -ErrorAction SilentlyContinue
        if ($existing) {
            Stop-ScheduledTask -TaskName $tn -ErrorAction SilentlyContinue
            Unregister-ScheduledTask -TaskName $tn -Confirm:$false
            Write-Host "[OK] Tarefa agendada '$tn' removida." -ForegroundColor Green
        } else {
            Write-Host "[INFO] Tarefa agendada '$tn' nao estava registrada." -ForegroundColor Gray
        }
    }
    foreach ($p in @(Get-RunningWatcherProcesses) + @(Get-RunningTrayProcesses)) {
        Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
        Write-Host "[OK] Processo encerrado (PID $($p.ProcessId))." -ForegroundColor Green
    }
    exit 0
}

$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$taskArgs = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$watcherScript`" -Hidden"

if ($DryRun -and -not $Apply) {
    Write-Host "[PREVIA] Registraria tarefa agendada por usuario '$TaskName':" -ForegroundColor Yellow
    Write-Host "  Gatilho : Ao fazer logon ($env:USERNAME)" -ForegroundColor Gray
    Write-Host "  Comando : $psExe $taskArgs" -ForegroundColor Gray
    Write-Host '  Use -Apply para registrar e iniciar agora.' -ForegroundColor Cyan
    exit 0
}

$action = New-ScheduledTaskAction -Execute $psExe -Argument $taskArgs -WorkingDirectory $scriptDir
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit ([TimeSpan]::Zero) `
    -MultipleInstances IgnoreNew `
    -StartWhenAvailable

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'Inicia silenciosamente o monitor de telemetria CloudCartridge ao fazer login para detectar jogos abertos no RetroArch.' -Force | Out-Null
Write-Host "[OK] Tarefa agendada '$TaskName' registrada para o usuario $env:USERNAME." -ForegroundColor Green

# Reiniciar processo em segundo plano para garantir versao atualizada
Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
foreach ($p in @(Get-RunningWatcherProcesses)) {
    Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
}
Start-Sleep -Milliseconds 500
Start-ScheduledTask -TaskName $TaskName
Start-Sleep -Milliseconds 1500

$running = @(Get-RunningWatcherProcesses)
if ($running.Count -gt 0) {
    Write-Host "[OK] CloudROM Watcher ativo em segundo plano (PID: $(($running | ForEach-Object { $_.ProcessId }) -join ', '))." -ForegroundColor Green
} else {
    Write-Warning ("A tarefa foi registrada, mas o processo ainda nao apareceu na lista ativa. Verifique o log em: $logPath")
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
    Start-ScheduledTask -TaskName $TrayTaskName
    Start-Sleep -Milliseconds 1200
    $trayRunning = @(Get-RunningTrayProcesses)
    if ($trayRunning.Count -gt 0) {
        Write-Host "[OK] Icone da bandeja CloudCartridge ativo (PID: $(($trayRunning | ForEach-Object { $_.ProcessId }) -join ', '))." -ForegroundColor Green
    }
}
