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
    @{ Id = 'telemetry';        Group = 'cache';      Label = 'Ver Jogos em Cache & Telemetria' },
    @{ Id = 'purge';            Group = 'cache';      Label = 'Limpar Jogos Expirados Agora' },
    @{ Id = 'retention_policy'; Group = 'cache';      Label = 'Retencao do Cache (3/7/14/30/Off)' },
    @{ Id = 'saves';            Group = 'saves';      Label = 'Diagnosticar Saves (Save Doctor)' },
    @{ Id = 'saves_dir';        Group = 'saves';      Label = 'Abrir Pasta de Saves' },
    @{ Id = 'detect_emulators'; Group = 'emulators';  Label = 'Detectar Emuladores e Nucleos Agora' },
    @{ Id = 'manual_emulator';  Group = 'emulators';  Label = 'Apontar Emulador Manualmente...' },
    @{ Id = 'playlists_preview';Group = 'emulators';  Label = 'Sincronizar Playlists (Previa)' },
    @{ Id = 'thumbs_preview';   Group = 'emulators';  Label = 'Reparar Capas Ausentes (Previa)' },
    @{ Id = 'popout_corner';    Group = 'popout';     Label = 'Canto do Popout (4 cantos)' },
    @{ Id = 'popout_complete';  Group = 'popout';     Label = 'Ao Concluir Download (Minimizar/Fechar)' },
    @{ Id = 'doctor';           Group = 'quick';      Label = 'Diagnostico Completo (Doctor)' },
    @{ Id = 'host_monitor';     Group = 'quick';      Label = 'Monitor do Host' },
    @{ Id = 'launcher';         Group = 'quick';      Label = 'Jogar (Launcher no Terminal)' },
    @{ Id = 'retroarch';        Group = 'quick';      Label = 'Abrir RetroArch' },
    @{ Id = 'exit';             Group = 'system';     Label = 'Sair da Bandeja' }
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

    function Backup-FileBeforeEdit ([string]$PathToBackup) {
        if (Test-Path -LiteralPath $PathToBackup -PathType Leaf) {
            $stamp = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')
            $backupDir = Join-Path $scriptDir 'backups'
            if (-not (Test-Path -LiteralPath $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
            $name = Split-Path $PathToBackup -Leaf
            Copy-Item -LiteralPath $PathToBackup -Destination (Join-Path $backupDir "$name.$stamp.bak") -Force
        }
    }

    function Show-TrayToast ([string]$Title, [string]$Text) {
        try {
            $trayIcon.BalloonTipTitle = $Title
            $trayIcon.BalloonTipText = $Text
            $trayIcon.ShowBalloonTip(2500)
        } catch {}
    }

    function Select-ManualEmulatorExecutable ([string]$EmulatorTitle, [string[]]$Systems, [string]$DefaultArgs, [switch]$IsRetroArch) {
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Title = "Selecionar executavel de $EmulatorTitle"
        $dlg.Filter = 'Executaveis (*.exe)|*.exe'
        $dlg.CheckFileExists = $true
        if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
        $selectedExe = $dlg.FileName

        if ($IsRetroArch) {
            Backup-FileBeforeEdit $ConfigPath
            $script:config = Update-CloudCartridgeConfig -ConfigPath $ConfigPath -Values @{ retroarch_path = $selectedExe }
            Show-TrayToast 'CloudCartridge' "RetroArch atualizado para: $selectedExe"
            return
        }

        $standalonePath = Join-Path $scriptDir 'standalone_emulators.json'
        $templatePath = Join-Path $scriptDir 'standalone_emulators.template.json'
        $data = [PSCustomObject]@{}
        if (Test-Path -LiteralPath $standalonePath -PathType Leaf) {
            Backup-FileBeforeEdit $standalonePath
            try { $data = Get-Content -LiteralPath $standalonePath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $data = [PSCustomObject]@{} }
        } elseif (Test-Path -LiteralPath $templatePath -PathType Leaf) {
            try { $data = Get-Content -LiteralPath $templatePath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $data = [PSCustomObject]@{} }
        }

        foreach ($sys in $Systems) {
            $entry = [PSCustomObject]@{
                EmulatorName = $EmulatorTitle
                Executable   = $selectedExe
                Arguments    = $DefaultArgs
            }
            if ($data.PSObject.Properties[$sys]) {
                $data.$sys = $entry
            } else {
                $data | Add-Member -MemberType NoteProperty -Name $sys -Value $entry
            }
        }
        Write-CloudCartridgeJsonAtomic -InputObject $data -Path $standalonePath -Depth 6
        Show-TrayToast 'CloudCartridge' "$EmulatorTitle configurado com backup previo."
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

    # --- SUBMENU: JOGOS & CACHE ---
    $smCache = New-Object System.Windows.Forms.ToolStripMenuItem('Jogos && Cache')
    $miTelemetry = New-Object System.Windows.Forms.ToolStripMenuItem('Ver Jogos em Cache && Telemetria')
    $miTelemetry.Add_Click({ Start-ScriptTerminal -ScriptName 'CloudROM_Telemetry.ps1' -ExtraArgs @('-DashboardOnly') })
    $null = $smCache.DropDownItems.Add($miTelemetry)

    $miPurge = New-Object System.Windows.Forms.ToolStripMenuItem('Limpar Jogos Expirados Agora')
    $miPurge.Add_Click({
        $launcher = Join-Path $scriptDir 'CloudROM_Launcher.ps1'
        Start-TerminalAction "& `"$launcher`" -PurgeOnly; Write-Host ''; Write-Host 'Pressione Enter para fechar...' -ForegroundColor Gray; Read-Host"
    })
    $null = $smCache.DropDownItems.Add($miPurge)

    $smRetention = New-Object System.Windows.Forms.ToolStripMenuItem('Retencao do Cache')
    $retentionItems = @{}
    foreach ($opt in @(
        @{ Key = '3';   Label = '3 dias (Padrao)'; Days = 3;    Enabled = $true },
        @{ Key = '7';   Label = '7 dias';          Days = 7;    Enabled = $true },
        @{ Key = '14';  Label = '14 dias';         Days = 14;   Enabled = $true },
        @{ Key = '30';  Label = '30 dias';         Days = 30;   Enabled = $true },
        @{ Key = 'off'; Label = 'Desativada (Off)';Days = $null;Enabled = $false }
    )) {
        $mi = New-Object System.Windows.Forms.ToolStripMenuItem($opt.Label)
        $mi.Tag = $opt
        $mi.Add_Click({
            param($s, $e)
            $chosen = $s.Tag
            Backup-FileBeforeEdit $ConfigPath
            $script:config = Update-CloudCartridgeConfig -ConfigPath $ConfigPath -Values @{ retention_days = $chosen.Days; cleanup_enabled = $chosen.Enabled }
            Show-TrayToast 'CloudCartridge' "Retencao atualizada: $($chosen.Label)"
        })
        $retentionItems[$opt.Key] = $mi
        $null = $smRetention.DropDownItems.Add($mi)
    }
    $null = $smCache.DropDownItems.Add($smRetention)
    $null = $menu.Items.Add($smCache)

    # --- SUBMENU: SAVES (SAVE GUARDIAN) ---
    $smSaves = New-Object System.Windows.Forms.ToolStripMenuItem('Saves (Save Guardian)')
    $miSaves = New-Object System.Windows.Forms.ToolStripMenuItem('Diagnosticar Saves (Save Doctor)')
    $miSaves.Add_Click({
        $cli = Join-Path $scriptDir 'CloudCartridge.ps1'
        Start-TerminalAction "& `"$cli`" saves doctor; Write-Host ''; Write-Host 'Pressione Enter para fechar...' -ForegroundColor Gray; Read-Host"
    })
    $null = $smSaves.DropDownItems.Add($miSaves)

    $miSavesDir = New-Object System.Windows.Forms.ToolStripMenuItem('Abrir Pasta de Saves')
    $miSavesDir.Add_Click({
        $script:config = Get-CloudCartridgeConfig -ConfigPath $ConfigPath
        $dirs = @(Get-CloudCartridgeLocalSaveDirectories -RetroArchPath $script:config.retroarch_path -LocalRomsPath $script:config.local_roms_path)
        $targetDir = $dirs | Where-Object { Test-Path -LiteralPath $_ -PathType Container } | Select-Object -First 1
        if ($targetDir) { Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$targetDir`"" }
    })
    $null = $smSaves.DropDownItems.Add($miSavesDir)
    $null = $menu.Items.Add($smSaves)

    # --- SUBMENU: EMULADORES & BIBLIOTECA ---
    $smEmulators = New-Object System.Windows.Forms.ToolStripMenuItem('Emuladores && Biblioteca')
    $miDetect = New-Object System.Windows.Forms.ToolStripMenuItem('Detectar Emuladores e Nucleos Agora')
    $miDetect.Add_Click({
        $cli = Join-Path $scriptDir 'CloudCartridge.ps1'
        Start-TerminalAction "& `"$cli`" detect --refresh; Write-Host ''; Write-Host 'Pressione Enter para fechar...' -ForegroundColor Gray; Read-Host"
    })
    $null = $smEmulators.DropDownItems.Add($miDetect)

    $smManualEmu = New-Object System.Windows.Forms.ToolStripMenuItem('Apontar Emulador Manualmente...')
    foreach ($emuOpt in @(
        @{ Label = 'RetroArch (retroarch.exe)...';     Name = 'RetroArch';   Systems = @(); Args = ''; IsRA = $true },
        @{ Label = 'PCSX2 (PlayStation 2)...';         Name = 'PCSX2';       Systems = @('Sony - PlayStation 2'); Args = '-batch -nogui "{ROM}"'; IsRA = $false },
        @{ Label = 'Dolphin (GameCube / Wii)...';      Name = 'Dolphin';     Systems = @('Nintendo - GameCube', 'Nintendo - Wii'); Args = '-b -e "{ROM}"'; IsRA = $false },
        @{ Label = 'Cemu (Wii U)...';                  Name = 'Cemu';        Systems = @('Nintendo - Wii U'); Args = '-f -g "{ROM}"'; IsRA = $false },
        @{ Label = 'RPCS3 (PlayStation 3)...';         Name = 'RPCS3';       Systems = @('Sony - PlayStation 3'); Args = '"{ROM}"'; IsRA = $false },
        @{ Label = 'Citra / Fork (Nintendo 3DS)...';   Name = 'Citra';       Systems = @('Nintendo - 3DS'); Args = '"{ROM}"'; IsRA = $false },
        @{ Label = 'DuckStation (PlayStation 1)...';   Name = 'DuckStation'; Systems = @('Sony - PlayStation'); Args = '-batch -fullscreen "{ROM}"'; IsRA = $false }
    )) {
        $miEmu = New-Object System.Windows.Forms.ToolStripMenuItem($emuOpt.Label)
        $miEmu.Tag = $emuOpt
        $miEmu.Add_Click({
            param($s, $e)
            $info = $s.Tag
            Select-ManualEmulatorExecutable -EmulatorTitle $info.Name -Systems $info.Systems -DefaultArgs $info.Args -IsRetroArch:$info.IsRA
        })
        $null = $smManualEmu.DropDownItems.Add($miEmu)
    }
    $null = $smEmulators.DropDownItems.Add($smManualEmu)

    $null = $smEmulators.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))

    $miPlaylists = New-Object System.Windows.Forms.ToolStripMenuItem('Sincronizar Playlists (Previa)')
    $miPlaylists.Add_Click({
        $cli = Join-Path $scriptDir 'CloudCartridge.ps1'
        Start-TerminalAction "& `"$cli`" playlists sync --dry-run; Write-Host ''; Write-Host 'Pressione Enter para fechar...' -ForegroundColor Gray; Read-Host"
    })
    $null = $smEmulators.DropDownItems.Add($miPlaylists)

    $miThumbs = New-Object System.Windows.Forms.ToolStripMenuItem('Reparar Capas Ausentes (Previa)')
    $miThumbs.Add_Click({
        $cli = Join-Path $scriptDir 'CloudCartridge.ps1'
        Start-TerminalAction "& `"$cli`" thumbnails plan; Write-Host ''; Write-Host 'Pressione Enter para fechar...' -ForegroundColor Gray; Read-Host"
    })
    $null = $smEmulators.DropDownItems.Add($miThumbs)
    $null = $menu.Items.Add($smEmulators)

    # --- SUBMENU: PREFERENCIAS DO POPOUT ---
    $smPopout = New-Object System.Windows.Forms.ToolStripMenuItem('Preferencias do Popout')
    $smCorner = New-Object System.Windows.Forms.ToolStripMenuItem('Canto da Tela')
    $cornerItems = @{}
    foreach ($cOpt in @(
        @{ Key = 'bottom-left';  Label = 'Inferior Esquerdo' },
        @{ Key = 'bottom-right'; Label = 'Inferior Direito' },
        @{ Key = 'top-left';     Label = 'Superior Esquerdo' },
        @{ Key = 'top-right';    Label = 'Superior Direito' }
    )) {
        $miC = New-Object System.Windows.Forms.ToolStripMenuItem($cOpt.Label)
        $miC.Tag = $cOpt.Key
        $miC.Add_Click({
            param($s, $e)
            $cornerKey = [string]$s.Tag
            Backup-FileBeforeEdit $ConfigPath
            $script:config = Update-CloudCartridgeConfig -ConfigPath $ConfigPath -Values @{ popout_corner = $cornerKey }
            Show-TrayToast 'CloudCartridge' "Canto do popout alterado para: $cornerKey"
        })
        $cornerItems[$cOpt.Key] = $miC
        $null = $smCorner.DropDownItems.Add($miC)
    }
    $null = $smPopout.DropDownItems.Add($smCorner)

    $smComplete = New-Object System.Windows.Forms.ToolStripMenuItem('Ao Concluir Download')
    $miMin = New-Object System.Windows.Forms.ToolStripMenuItem('Minimizar (Manter Sync de Saves)')
    $miMin.Add_Click({
        Backup-FileBeforeEdit $ConfigPath
        $script:config = Update-CloudCartridgeConfig -ConfigPath $ConfigPath -Values @{ popout_close_on_complete = $false }
        Show-TrayToast 'CloudCartridge' 'Popout ira minimizar ao concluir.'
    })
    $miClose = New-Object System.Windows.Forms.ToolStripMenuItem('Fechar Automaticamente')
    $miClose.Add_Click({
        Backup-FileBeforeEdit $ConfigPath
        $script:config = Update-CloudCartridgeConfig -ConfigPath $ConfigPath -Values @{ popout_close_on_complete = $true }
        Show-TrayToast 'CloudCartridge' 'Popout ira fechar ao concluir.'
    })
    $null = $smComplete.DropDownItems.Add($miMin)
    $null = $smComplete.DropDownItems.Add($miClose)
    $null = $smPopout.DropDownItems.Add($smComplete)
    $null = $menu.Items.Add($smPopout)

    $null = $menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))

    # --- ACESSO RAPIDO ---
    $miLauncher = New-Object System.Windows.Forms.ToolStripMenuItem('Jogar (Launcher no Terminal)')
    $miLauncher.Add_Click({ Start-ScriptTerminal -ScriptName 'CloudROM_Launcher.ps1' })
    $null = $menu.Items.Add($miLauncher)

    $miRetroArch = New-Object System.Windows.Forms.ToolStripMenuItem('Abrir RetroArch')
    $miRetroArch.Add_Click({
        $script:config = Get-CloudCartridgeConfig -ConfigPath $ConfigPath
        if ($script:config.retroarch_path -and (Test-Path -LiteralPath $script:config.retroarch_path -PathType Leaf)) {
            Start-Process -FilePath $script:config.retroarch_path
        }
    })
    $null = $menu.Items.Add($miRetroArch)

    $miDoctor = New-Object System.Windows.Forms.ToolStripMenuItem('Diagnostico Completo (Doctor)')
    $miDoctor.Add_Click({
        $cli = Join-Path $scriptDir 'CloudCartridge.ps1'
        Start-TerminalAction "& `"$cli`" doctor; Write-Host ''; Write-Host 'Pressione Enter para fechar...' -ForegroundColor Gray; Read-Host"
    })
    $null = $menu.Items.Add($miDoctor)

    $miHostMonitor = New-Object System.Windows.Forms.ToolStripMenuItem('Monitor do Host')
    $miHostMonitor.Add_Click({ Start-ScriptTerminal -ScriptName 'CloudCartridge.HostMonitor.ps1' })
    $null = $menu.Items.Add($miHostMonitor)

    $null = $menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))

    $miExit = New-Object System.Windows.Forms.ToolStripMenuItem('Sair da Bandeja')
    $miExit.Add_Click({
        $trayIcon.Visible = $false
        $trayIcon.Dispose()
        [System.Windows.Forms.Application]::Exit()
    })
    $null = $menu.Items.Add($miExit)

    # Sincronizar marcacoes Checked sempre que o menu abrir
    $menu.Add_Opening({
        try {
            $script:config = Get-CloudCartridgeConfig -ConfigPath $ConfigPath
            $curRet = if (-not $script:config.cleanup_enabled -or $null -eq $script:config.retention_days) { 'off' } else { [string]$script:config.retention_days }
            foreach ($k in $retentionItems.Keys) { $retentionItems[$k].Checked = ($k -eq $curRet) }
            $curCorner = [string]$script:config.popout_corner
            foreach ($k in $cornerItems.Keys) { $cornerItems[$k].Checked = ($k -eq $curCorner) }
            $miMin.Checked = (-not [bool]$script:config.popout_close_on_complete)
            $miClose.Checked = ([bool]$script:config.popout_close_on_complete)
        } catch {}
    })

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
