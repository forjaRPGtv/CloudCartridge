# ==============================================================================
# CloudCartridge.Tray.ps1 - Icone na Bandeja do Sistema (Fita SNES)
# Menu rapido no botao esquerdo e direito para atalhos de terminal do CloudCartridge
# ==============================================================================

[CmdletBinding()]
param(
    [string]$ConfigPath = '',
    [switch]$ListMenu
)

$ErrorActionPreference = 'Stop'
$scriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $ConfigPath = Join-Path $scriptDir 'config.json'
}

$coreModule = Join-Path $scriptDir 'CloudCartridge.Core.psm1'
Import-Module $coreModule -Force
$config = Get-CloudCartridgeConfig -ConfigPath $ConfigPath

$menuDefinition = @(
    @{ Id = 'telemetry'; Label = 'Ver Jogos em Cache & Telemetria' },
    @{ Id = 'purge';     Label = 'Limpar Jogos Expirados (Cache)' },
    @{ Id = 'saves';     Label = 'Ver Saves (Save Doctor)' },
    @{ Id = 'saves_dir'; Label = 'Abrir Pasta de Saves' },
    @{ Id = 'doctor';    Label = 'Diagnostico Completo (Doctor)' },
    @{ Id = 'launcher';  Label = 'Jogar (Launcher no Terminal)' },
    @{ Id = 'retroarch'; Label = 'Abrir RetroArch' },
    @{ Id = 'exit';      Label = 'Sair da Bandeja' }
)

if ($ListMenu) {
    $menuDefinition | ForEach-Object { [PSCustomObject]$_ } | ConvertTo-Json -Depth 3
    exit 0
}

function Get-TrayMutexName ([string]$seed) {
    $norm = ([System.IO.Path]::GetFullPath($seed)).ToLowerInvariant()
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($norm))
        $hex = ([System.BitConverter]::ToString($bytes) -replace '-', '').Substring(0, 16)
        return "Local\CloudCartridge_Tray_$hex"
    } finally {
        $sha.Dispose()
    }
}

$mutexName = Get-TrayMutexName $ConfigPath
$createdNew = $false
$trayMutex = New-Object System.Threading.Mutex($true, $mutexName, [ref]$createdNew)
if (-not $createdNew) {
    $trayMutex.Dispose()
    exit 0
}

try {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $icoPath = Join-Path $scriptDir 'assets\cloudcartridge-tray.ico'

    function Start-TerminalAction ([string]$CommandText) {
        $args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-Command', $CommandText)
        Start-Process -FilePath $psExe -ArgumentList $args -WorkingDirectory $scriptDir -WindowStyle Normal
    }

    function Start-ScriptTerminal ([string]$ScriptName, [string[]]$ExtraArgs = @()) {
        $target = Join-Path $scriptDir $ScriptName
        if (-not (Test-Path -LiteralPath $target -PathType Leaf)) { return }
        $args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$target`"") + $ExtraArgs
        Start-Process -FilePath $psExe -ArgumentList $args -WorkingDirectory $scriptDir -WindowStyle Normal
    }

    $trayIcon = New-Object System.Windows.Forms.NotifyIcon
    if (Test-Path -LiteralPath $icoPath -PathType Leaf) {
        $trayIcon.Icon = New-Object System.Drawing.Icon($icoPath)
    } else {
        $trayIcon.Icon = [System.Drawing.SystemIcons]::Application
    }
    $trayIcon.Text = 'CloudCartridge — Clique para atalhos'
    $trayIcon.Visible = $true

    $menu = New-Object System.Windows.Forms.ContextMenuStrip

    $header = New-Object System.Windows.Forms.ToolStripMenuItem('CloudCartridge — Atalhos')
    $header.Enabled = $false
    $null = $menu.Items.Add($header)
    $null = $menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))

    $miTelemetry = New-Object System.Windows.Forms.ToolStripMenuItem('Ver Jogos em Cache && Telemetria')
    $miTelemetry.Add_Click({
        Start-ScriptTerminal -ScriptName 'CloudROM_Telemetry.ps1' -ExtraArgs @('-DashboardOnly')
    })
    $null = $menu.Items.Add($miTelemetry)

    $miPurge = New-Object System.Windows.Forms.ToolStripMenuItem('Limpar Jogos Expirados (Cache)')
    $miPurge.Add_Click({
        $launcher = Join-Path $scriptDir 'CloudROM_Launcher.ps1'
        Start-TerminalAction "& `"$launcher`" -PurgeOnly; Write-Host ''; Write-Host 'Pressione Enter para fechar...' -ForegroundColor Gray; Read-Host"
    })
    $null = $menu.Items.Add($miPurge)

    $miSaves = New-Object System.Windows.Forms.ToolStripMenuItem('Ver Saves (Save Doctor)')
    $miSaves.Add_Click({
        $cli = Join-Path $scriptDir 'CloudCartridge.ps1'
        Start-TerminalAction "& `"$cli`" saves doctor; Write-Host ''; Write-Host 'Pressione Enter para fechar...' -ForegroundColor Gray; Read-Host"
    })
    $null = $menu.Items.Add($miSaves)

    $miSavesDir = New-Object System.Windows.Forms.ToolStripMenuItem('Abrir Pasta de Saves')
    $miSavesDir.Add_Click({
        $dirs = @(Get-CloudCartridgeLocalSaveDirectories -RetroArchPath $config.retroarch_path -LocalRomsPath $config.local_roms_path)
        $targetDir = $dirs | Where-Object { Test-Path -LiteralPath $_ -PathType Container } | Select-Object -First 1
        if ($targetDir) {
            Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$targetDir`""
        }
    })
    $null = $menu.Items.Add($miSavesDir)

    $miDoctor = New-Object System.Windows.Forms.ToolStripMenuItem('Diagnostico Completo (Doctor)')
    $miDoctor.Add_Click({
        $cli = Join-Path $scriptDir 'CloudCartridge.ps1'
        Start-TerminalAction "& `"$cli`" doctor; Write-Host ''; Write-Host 'Pressione Enter para fechar...' -ForegroundColor Gray; Read-Host"
    })
    $null = $menu.Items.Add($miDoctor)

    $null = $menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))

    $miLauncher = New-Object System.Windows.Forms.ToolStripMenuItem('Jogar (Launcher no Terminal)')
    $miLauncher.Add_Click({
        Start-ScriptTerminal -ScriptName 'CloudROM_Launcher.ps1'
    })
    $null = $menu.Items.Add($miLauncher)

    $miRetroArch = New-Object System.Windows.Forms.ToolStripMenuItem('Abrir RetroArch')
    $miRetroArch.Add_Click({
        if ($config.retroarch_path -and (Test-Path -LiteralPath $config.retroarch_path -PathType Leaf)) {
            Start-Process -FilePath $config.retroarch_path
        }
    })
    $null = $menu.Items.Add($miRetroArch)

    $null = $menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))

    $miExit = New-Object System.Windows.Forms.ToolStripMenuItem('Sair da Bandeja')
    $miExit.Add_Click({
        $trayIcon.Visible = $false
        $trayIcon.Dispose()
        [System.Windows.Forms.Application]::Exit()
    })
    $null = $menu.Items.Add($miExit)

    $trayIcon.ContextMenuStrip = $menu

    # Permitir abrir o menu tambem com o BOTAO ESQUERDO do mouse no icone da bandeja
    $showContextMenuMethod = [System.Windows.Forms.NotifyIcon].GetMethod('ShowContextMenu', [System.Reflection.BindingFlags]'Instance,NonPublic')
    $trayIcon.Add_MouseUp({
        param($sender, $e)
        if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
            if ($showContextMenuMethod) {
                $null = $showContextMenuMethod.Invoke($trayIcon, $null)
            } else {
                $menu.Show([System.Windows.Forms.Cursor]::Position)
            }
        }
    })

    $appContext = New-Object System.Windows.Forms.ApplicationContext
    [System.Windows.Forms.Application]::Run($appContext)
} finally {
    if ($trayIcon) {
        try { $trayIcon.Visible = $false; $trayIcon.Dispose() } catch {}
    }
    if ($trayMutex) {
        try { $trayMutex.ReleaseMutex() } catch {}
        $trayMutex.Dispose()
    }
}
