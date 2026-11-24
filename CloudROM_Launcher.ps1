# ==============================================================================
# CloudROM Launcher & Cache Manager - Open-Source Edition
# Arthur Reis Projetos
# ==============================================================================

[CmdletBinding()]
param (
    [string]$GamePath = '',
    [switch]$PurgeOnly = $false
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$scriptDir = $PSScriptRoot
$configFile = Join-Path $scriptDir "config.json"
$modulePath = Join-Path $scriptDir 'CloudCartridge.Core.psm1'
$saveGuardianPath = Join-Path $scriptDir 'CloudCartridge.SaveGuardian.psm1'
$hostModulePath = Join-Path $scriptDir 'CloudCartridge.Host.psm1'
Import-Module $modulePath -Force
if (Test-Path -LiteralPath $saveGuardianPath -PathType Leaf) {
    Import-Module $saveGuardianPath -Force
}
if (Test-Path -LiteralPath $hostModulePath -PathType Leaf) {
    Import-Module $hostModulePath -Force
}
$config = Get-CloudCartridgeConfig -ConfigPath $configFile

$baseDir = $config.local_roms_path
$gDrivePath = $config.google_drive_roms_path
$cloudSavesDir = if ($gDrivePath) { Join-Path $gDrivePath '_RA_SAVES' } else { '' }
if ($cloudSavesDir -and (Get-Command 'Get-CloudCartridgeActiveProfileSaveRoot' -ErrorAction SilentlyContinue)) {
    $betaDbPath = Join-Path $cloudSavesDir '_beta_profiles.json'
    $activeProf = Get-CloudCartridgeActiveProfileSaveRoot -BaseSavesRoot $cloudSavesDir -DatabasePath $betaDbPath
    if ($activeProf.authenticated -and $activeProf.save_root) {
        $cloudSavesDir = $activeProf.save_root
        if (-not (Test-Path -LiteralPath $cloudSavesDir)) {
            try { New-Item -ItemType Directory -Path $cloudSavesDir -Force | Out-Null } catch {}
        }
    }
}
$retentionDays = if ($config.cleanup_enabled -and $null -ne $config.retention_days) { [int]$config.retention_days } else { 0 }
$registryFile = Join-Path $baseDir '.cache_registry.json'
$coreMappingFile = Join-Path $scriptDir "core_mapping.json"
$standaloneFile = Join-Path $scriptDir "standalone_emulators.json"
$telemetryScript = Join-Path $scriptDir "CloudROM_Telemetry.ps1"
$retroArchExe = $config.retroarch_path

$coreMapping = @{}
if (Test-Path -LiteralPath $coreMappingFile) {
    try { $coreMapping = Get-Content -LiteralPath $coreMappingFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
}

$standaloneMapping = @{}
if (Test-Path -LiteralPath $standaloneFile) {
    try { $standaloneMapping = Get-Content -LiteralPath $standaloneFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
}

function Get-CacheRegistry {
    if (Test-Path -LiteralPath $registryFile) {
        try { return Get-Content -LiteralPath $registryFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
    }
    return [PSCustomObject]@{ retention_days = $retentionDays; games = @{} }
}

function Save-CacheRegistry ($reg) {
    Write-CloudCartridgeJsonAtomic -InputObject $reg -Path $registryFile -Depth 5
}

function Sync-CloudSaves ([string]$gamePath) {
    if (-not $config.enable_cloud_save_sync -or -not $cloudSavesDir -or -not (Test-Path -LiteralPath $cloudSavesDir)) { return }
    Write-Host "`n[Save Guardian] Verificando saves gerados durante a partida..." -ForegroundColor Cyan
    $gameBase = [System.IO.Path]::GetFileNameWithoutExtension($gamePath)
    $cleanGameBase = $gameBase -replace '\s*\([^\)]*\)', ''
    
    $localSaveSources = Get-CloudCartridgeLocalSaveDirectories -RetroArchPath $retroArchExe -LocalRomsPath $baseDir
    $raCfgPaths = @()
    if (-not [string]::IsNullOrWhiteSpace($retroArchExe)) {
        $raCfgCandidate = Join-Path ([System.IO.Path]::GetDirectoryName([System.IO.Path]::GetFullPath($retroArchExe))) 'retroarch.cfg'
        if (Test-Path -LiteralPath $raCfgCandidate -PathType Leaf) { $raCfgPaths = @($raCfgCandidate) }
    }
    $useGuardian = ($null -ne (Get-Command 'Invoke-CloudCartridgeSaveReconcileGuarded' -ErrorAction SilentlyContinue))
    $manifestPath = Join-Path $cloudSavesDir '.save_guardian_manifest.json'
    $historyRoot = Join-Path $cloudSavesDir '.save_guardian_history'

    $syncedCount = 0
    $conflictCount = 0
    foreach ($source in $localSaveSources) {
        if (Test-Path -LiteralPath $source) {
            $recentSaves = Get-ChildItem -LiteralPath $source -Recurse -File -ErrorAction SilentlyContinue |
                Where-Object { 
                    ($_.Name -like "*$cleanGameBase*" -or $_.Name -like "*$gameBase*") -and
                    ($_.Extension -match '^\.(srm|state|mcd|sav|state[0-9]+)$') -and
                    ((Get-Date) - $_.LastWriteTime).TotalMinutes -le 60
                }

            foreach ($s in $recentSaves) {
                try {
                    $rel = $s.FullName.Substring($source.Length).TrimStart('\', '/')
                    $destFile = Join-Path $cloudSavesDir $rel
                    $destFolder = Split-Path $destFile -Parent
                    if (-not (Test-Path -LiteralPath $destFolder)) {
                        New-Item -ItemType Directory -Path $destFolder -Force | Out-Null
                    }
                    if ($useGuardian) {
                        $saveKey = $rel.Replace('\', '/')
                        $result = Invoke-CloudCartridgeSaveReconcileGuarded `
                            -SaveKey $saveKey `
                            -LocalPath $s.FullName `
                            -RemotePath $destFile `
                            -LocalRoot $source `
                            -RemoteRoot $cloudSavesDir `
                            -ManifestPath $manifestPath `
                            -HistoryRoot $historyRoot `
                            -RetroArchConfigPaths $raCfgPaths `
                            -CloudCartridgeSyncEnabled $true `
                            -RetainVersions 5 `
                            -Apply
                        if ($result.decision -eq 'conflict') {
                            $conflictCount++
                            Write-Host "  [CONFLITO] Ambas as versoes preservadas: $($s.Name)" -ForegroundColor Yellow
                        } elseif ($result.decision -ne 'noop') {
                            $syncedCount++
                            Write-Host "  -> Save protegido (3-vias/$($result.decision)): $($s.Name)" -ForegroundColor Green
                        }
                    } else {
                        $result = Copy-CloudCartridgeSaveSafely -SourcePath $s.FullName -DestinationPath $destFile -DestinationRoot $cloudSavesDir
                        if ($result.status -ne 'unchanged') {
                            $syncedCount++
                            Write-Host "  -> Save sincronizado com versao protegida: $($s.Name)" -ForegroundColor Green
                        }
                    }
                } catch {
                    Write-Host "  [AVISO] Save nao sincronizado ($($s.Name)): $($_.Exception.Message)" -ForegroundColor Yellow
                }
            }
        }
    }

    if ($syncedCount -gt 0) {
        Write-Host "[Save Guardian] Sucesso: $syncedCount save(s) reconciliados e versionados na nuvem!" -ForegroundColor Green
    }
    if ($conflictCount -gt 0) {
        Write-Host "[Save Guardian] Atencao: $conflictCount conflito(s) preservados sem sobrescrita. Rode 'CloudCartridge saves doctor'." -ForegroundColor Yellow
    }
}

function Invoke-CachePurge {
    if (-not $config.cleanup_enabled) {
        Write-Host "`n[Auto-Purge] Limpeza automatica desabilitada na configuracao.`n" -ForegroundColor Gray
        return
    }
    Write-Host "`n[Auto-Purge] Verificando jogos com mais de $retentionDays dias sem uso..." -ForegroundColor Cyan
    $results = @(Invoke-CloudCartridgeCacheCleanup -RegistryPath $registryFile -ManagedRoot $baseDir -RetentionDays $retentionDays -CleanupEnabled $true)
    foreach ($result in @($results | Where-Object { $_.decision -eq 'dehydrated' })) {
        Write-Host "  -> Espaco liberado no PC: $($result.title)" -ForegroundColor Yellow
    }
    foreach ($result in @($results | Where-Object { $_.decision -eq 'failed' })) {
        Write-Warning "Falha ao liberar '$($result.title)': $($result.reason)"
    }
    $purgedCount = @($results | Where-Object { $_.decision -eq 'dehydrated' }).Count
    if ($purgedCount -gt 0) {
        Write-Host "[Auto-Purge] Limpeza concluida: $purgedCount jogo(s) liberados.`n" -ForegroundColor Green
    } else {
        Write-Host "[Auto-Purge] Nenhum jogo expirado no momento. Cache 100% otimizado.`n" -ForegroundColor Gray
    }
}

function Hydrate-GameFile ([string]$filePath) {
    if (-not (Test-Path -LiteralPath $filePath)) {
        throw "Arquivo nao encontrado: $filePath"
    }

    if (Test-Path -LiteralPath $telemetryScript) {
        $conhostExe = Join-Path $env:SystemRoot 'System32\conhost.exe'
        $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        if ((Test-Path -LiteralPath $conhostExe -PathType Leaf) -and (-not [Console]::IsOutputRedirected)) {
            $conhostArgs = @(
                "`"$psExe`"",
                '-NoProfile',
                '-ExecutionPolicy', 'Bypass',
                '-File', "`"$telemetryScript`"",
                '-FilePath', "`"$filePath`"",
                '-NoWaitAfter',
                '-AlwaysOnTop',
                '-Popout'
            )
            Start-Process -FilePath $conhostExe -ArgumentList $conhostArgs -WindowStyle Normal -Wait
        } else {
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $telemetryScript -FilePath $filePath -NoWaitAfter -AlwaysOnTop -Popout
        }
    }
}

function Start-GameWithEmulator ([string]$filePath) {
    $platform = Split-Path (Split-Path $filePath -Parent) -Leaf
    Write-Host "`n[Launcher] Inicializando $platform..." -ForegroundColor Cyan

    if ($standaloneMapping.PSObject.Properties[$platform]) {
        $emu = $standaloneMapping.$platform
        if (Test-Path -LiteralPath $emu.Executable) {
            Write-Host "Emulador Standalone Detectado: $($emu.EmulatorName)" -ForegroundColor Green
            Write-Host "Executando partida... (o terminal retornara ao fechar o jogo)" -ForegroundColor Yellow

            $argsFormatted = $emu.Arguments.Replace('{ROM}', $filePath)
            $proc = Start-Process -FilePath $emu.Executable -ArgumentList $argsFormatted -Wait -PassThru

            Sync-CloudSaves $filePath
            Write-Host "`n[CloudROM] Partida encerrada! Retencao ativa por $retentionDays dias." -ForegroundColor Green
            return
        }
    }

    $coreInfo = if ($coreMapping.PSObject.Properties[$platform]) { $coreMapping.$platform } else { $null }

    if ($coreInfo -and (Test-Path -LiteralPath $coreInfo.CorePath) -and (Test-Path -LiteralPath $retroArchExe)) {
        Write-Host "Emulador: RetroArch" -ForegroundColor Green
        Write-Host "Core: $($coreInfo.CoreName)" -ForegroundColor Gray
        Write-Host "Executando partida... (o terminal retornara ao fechar o jogo)" -ForegroundColor Yellow

        $proc = Start-Process -FilePath $retroArchExe -ArgumentList "-L", "`"$($coreInfo.CorePath)`"", "`"$filePath`"" -Wait -PassThru
    } else {
        Write-Host "Iniciando com o aplicativo padrao do sistema..." -ForegroundColor Yellow
        $proc = Start-Process -FilePath $filePath -Wait -PassThru
    }

    Sync-CloudSaves $filePath
    Write-Host "`n[CloudROM] Partida encerrada! Retencao ativa por $retentionDays dias." -ForegroundColor Green
}

if ($PurgeOnly) {
    Invoke-CachePurge
    exit 0
}

if ($GamePath) {
    Invoke-CachePurge
    Hydrate-GameFile $GamePath
    Start-GameWithEmulator $GamePath
    exit 0
}

function Show-MainMenu {
    Clear-Host
    Write-Host "=================================================================" -ForegroundColor Cyan
    Write-Host "       CloudROM Manager PRO - Jogos na Nuvem & Telemetria        " -ForegroundColor Yellow
    Write-Host "                  Open-Source Edition                            " -ForegroundColor Gray
    Write-Host "=================================================================" -ForegroundColor Cyan
    Write-Host " [1] Buscar Jogo por Nome (Pesquisa Rapida em todos os consoles)" -ForegroundColor White
    Write-Host " [2] Navegar por Console / Plataforma" -ForegroundColor White
    Write-Host " [3] Ver Jogos em Cache & Prazos (Abrir Dashboard de Telemetria)" -ForegroundColor White
    Write-Host " [4]  Fixar / Desafixar Jogo em Campanha (Nunca expirar)" -ForegroundColor Yellow
    Write-Host " [5] Limpar Cache Agora (Liberar espaco de jogos > $retentionDays dias)" -ForegroundColor White
    Write-Host " [0] Sair" -ForegroundColor Gray
    Write-Host "=================================================================" -ForegroundColor Cyan
    
    $choice = Read-Host "Escolha uma opcao"
    return $choice
}

Invoke-CachePurge

while ($true) {
    $option = Show-MainMenu
    switch ($option) {
        '1' {
            $query = Read-Host "`nDigite parte do nome do jogo (ex: mario, crash, sonic, zelda)"
            if (-not [string]::IsNullOrWhiteSpace($query)) {
                Write-Host "`nBuscando jogos..." -ForegroundColor Gray
                $found = Get-ChildItem -LiteralPath $baseDir -Recurse -File -Filter "*$query*" -ErrorAction SilentlyContinue |
                    Where-Object { $_.DirectoryName -notlike '*_RA_*' -and $_.DirectoryName -notlike '*_INSTALLERS*' -and $_.DirectoryName -notlike '*cheats*' } |
                    Select-Object -First 30

                if (-not $found -or $found.Count -eq 0) {
                    Write-Host "Nenhum jogo encontrado com o termo '$query'." -ForegroundColor Red
                    Start-Sleep -Seconds 2
                } else {
                    Write-Host "`nJogos encontrados:" -ForegroundColor Green
                    for ($i = 0; $i -lt $found.Count; $i++) {
                        $item = $found[$i]
                        $plat = Split-Path $item.DirectoryName -Leaf
                        $sizeMB = [math]::Round($item.Length / 1MB, 1)
                        Write-Host " [$($i + 1)] [$plat] $($item.BaseName) ($sizeMB MB)" -ForegroundColor White
                    }
                    Write-Host " [0] Cancelar" -ForegroundColor Gray

                    $pick = Read-Host "`nEscolha o numero do jogo para jogar"
                    $pickIdx = [int]$pick - 1
                    if ($pickIdx -ge 0 -and $pickIdx -lt $found.Count) {
                        $selectedGame = $found[$pickIdx].FullName
                        Hydrate-GameFile $selectedGame
                        Start-GameWithEmulator $selectedGame
                        Write-Host "`nPressione qualquer tecla para continuar..." -ForegroundColor Gray
                        [void][System.Console]::ReadKey($true)
                    }
                }
            }
        }
        '2' {
            Write-Host "`nConsoles Disponiveis:" -ForegroundColor Cyan
            $platforms = Get-ChildItem -LiteralPath $baseDir -Directory |
                Where-Object { $_.Name -notlike '_RA_*' -and $_.Name -notlike '_*' -and $_.Name -ne 'cheats' -and $_.Name -ne 'Arcade' -and $_.Name -ne 'Vectrex' -and $_.Name -ne 'Jaguar' } |
                Sort-Object Name

            for ($i = 0; $i -lt $platforms.Count; $i++) {
                Write-Host " [$($i + 1)] $($platforms[$i].Name)" -ForegroundColor White
            }
            Write-Host " [0] Voltar" -ForegroundColor Gray

            $pickPlat = Read-Host "`nEscolha o console"
            $platIdx = [int]$pickPlat - 1
            if ($platIdx -ge 0 -and $platIdx -lt $platforms.Count) {
                $targetPlatDir = $platforms[$platIdx].FullName
                $platName = $platforms[$platIdx].Name
                Write-Host "`nCarregando jogos de $platName..." -ForegroundColor Gray

                $games = Get-ChildItem -LiteralPath $targetPlatDir -File | Sort-Object Name | Select-Object -First 50
                if (-not $games -or $games.Count -eq 0) {
                    Write-Host "Nenhum jogo encontrado nesta pasta." -ForegroundColor Yellow
                    Start-Sleep -Seconds 2
                } else {
                    for ($j = 0; $j -lt $games.Count; $j++) {
                        $g = $games[$j]
                        $sMB = [math]::Round($g.Length / 1MB, 1)
                        Write-Host " [$($j + 1)] $($g.BaseName) ($sMB MB)" -ForegroundColor White
                    }
                    Write-Host " [0] Cancelar" -ForegroundColor Gray

                    $pickGame = Read-Host "`nEscolha o jogo para jogar"
                    $gIdx = [int]$pickGame - 1
                    if ($gIdx -ge 0 -and $gIdx -lt $games.Count) {
                        $selectedGame = $games[$gIdx].FullName
                        Hydrate-GameFile $selectedGame
                        Start-GameWithEmulator $selectedGame
                        Write-Host "`nPressione qualquer tecla para continuar..." -ForegroundColor Gray
                        [void][System.Console]::ReadKey($true)
                    }
                }
            }
        }
        '3' {
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $telemetryScript -DashboardOnly
        }
        '4' {
            Write-Host "`n=== FIXAR / DESAFIXAR JOGO EM CAMPANHA ( NUNCA EXPIRA) ===" -ForegroundColor Yellow
            $reg = Get-CacheRegistry
            if (-not $reg.games -or $reg.games.PSObject.Properties.Count -eq 0) {
                Write-Host "Nenhum jogo em cache local no momento." -ForegroundColor Gray
                Start-Sleep -Seconds 2
            } else {
                $keys = @($reg.games.PSObject.Properties.Name)
                $activeList = @()
                for ($k = 0; $k -lt $keys.Count; $k++) {
                    $item = $reg.games.($keys[$k])
                    if ($item.status -eq 'local_cached') {
                        $activeList += [PSCustomObject]@{ Key = $keys[$k]; Title = $item.title; Pinned = [bool]$item.is_pinned; System = $item.system }
                    }
                }

                if ($activeList.Count -eq 0) {
                    Write-Host "Nenhum jogo baixado no momento." -ForegroundColor Gray
                    Start-Sleep -Seconds 2
                } else {
                    for ($m = 0; $m -lt $activeList.Count; $m++) {
                        $act = $activeList[$m]
                        $star = if ($act.Pinned) { " [FIXADO]" } else { "   [NORMAL]" }
                        Write-Host " [$($m + 1)] $star [$($act.System)] $($act.Title)" -ForegroundColor White
                    }
                    Write-Host " [0] Cancelar" -ForegroundColor Gray

                    $togglePick = Read-Host "`nEscolha o numero do jogo para alternar o status de campanha"
                    $tIdx = [int]$togglePick - 1
                    if ($tIdx -ge 0 -and $tIdx -lt $activeList.Count) {
                        $targetKey = $activeList[$tIdx].Key
                        $currentPin = [bool]$reg.games.$targetKey.is_pinned
                        $reg.games.$targetKey.is_pinned = (-not $currentPin)
                        Save-CacheRegistry $reg
                        $newStatus = if (-not $currentPin) { " FIXADO EM CAMPANHA (NUNCA EXPIRA)" } else { "NORMAL (Expira em $retentionDays dias)" }
                        Write-Host "`nStatus atualizado: $newStatus!" -ForegroundColor Green
                        Start-Sleep -Seconds 2
                    }
                }
            }
        }
        '5' {
            Invoke-CachePurge
            Write-Host "Pressione qualquer tecla para voltar..." -ForegroundColor Gray
            [void][System.Console]::ReadKey($true)
        }
        '0' {
            Write-Host "`nAte logo!" -ForegroundColor Green
            exit 0
        }
    }
}
