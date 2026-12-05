# ==============================================================================
# CloudCartridge.TrayViews.ps1 - Telas Wireframe Amigaveis para a Bandeja
# Apresenta diagnostico, saves, emuladores, cache, playlists e capas em pt-BR
# ==============================================================================

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('doctor', 'detect', 'saves', 'purge', 'playlists', 'thumbnails', 'support')]
    [string]$View,
    [string]$ConfigPath = '',
    [string]$Language = '',
    [switch]$NoPause,
    [switch]$Ascii,
    [switch]$NoColor
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

$script:IsInteractive = $false
try { $script:IsInteractive = (-not [Console]::IsOutputRedirected) } catch { $script:IsInteractive = $false }
$script:UseColor = ($script:IsInteractive -and -not $NoColor)
$script:UseUnicode = ($script:IsInteractive -and -not $Ascii)

$scriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $ConfigPath = Join-Path $scriptDir 'config.json'
}

Import-Module (Join-Path $scriptDir 'CloudCartridge.Core.psm1') -Force
$sgPath = Join-Path $scriptDir 'CloudCartridge.SaveGuardian.psm1'
if (Test-Path -LiteralPath $sgPath -PathType Leaf) {
    Import-Module $sgPath -Force
}

$config = Get-CloudCartridgeConfig -ConfigPath $ConfigPath
$effectiveLang = if (-not [string]::IsNullOrWhiteSpace($Language)) { $Language } else { [string]$config.language }
$locale = Get-CloudCartridgeLocale -Language $effectiveLang -LocalesRoot (Join-Path $scriptDir 'locales')
function T ([string]$Key, [string]$Fallback = '') {
    return Get-CloudCartridgeText -Locale $locale -Key $Key -Fallback $Fallback
}
$cliPath = Join-Path $scriptDir 'CloudCartridge.ps1'
$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

if ($script:IsInteractive) {
    try {
        $host.UI.RawUI.WindowTitle = "CloudCartridge - $($View.ToUpperInvariant())"
        if ($host.UI.RawUI.WindowSize.Width -lt 88) {
            $maxW = $host.UI.RawUI.MaxWindowSize.Width
            $targetW = if ($maxW -gt 0) { [math]::Min(90, $maxW) } else { 90 }
            $host.UI.RawUI.BufferSize = New-Object System.Management.Automation.Host.Size([math]::Max($host.UI.RawUI.BufferSize.Width, $targetW), [math]::Max($host.UI.RawUI.BufferSize.Height, 34))
            $host.UI.RawUI.WindowSize = New-Object System.Management.Automation.Host.Size($targetW, [math]::Min(32, $host.UI.RawUI.MaxWindowSize.Height))
        }
        Clear-Host
    } catch {}
}

$boxWidth = 84
function Get-ViewChars {
    if ($script:UseUnicode) {
        return @{
            TL = [string][char]0x250C; TR = [string][char]0x2510
            BL = [string][char]0x2514; BR = [string][char]0x2518
            H  = [string][char]0x2500; V  = [string][char]0x2502
            ML = [string][char]0x251C; MR = [string][char]0x2524
        }
    }
    return @{ TL = '+'; TR = '+'; BL = '+'; BR = '+'; H = '-'; V = '|'; ML = '+'; MR = '+' }
}

function Cut-Text ([string]$text, [int]$maxLen) {
    if ($null -eq $text) { $text = '' }
    if ($text.Length -le $maxLen) { return $text }
    if ($maxLen -le 3) { return $text.Substring(0, $maxLen) }
    return $text.Substring(0, $maxLen - 3) + '...'
}

function Out-Ui ([string]$text, [ConsoleColor]$color = [ConsoleColor]::Gray, [switch]$NoNewline) {
    if ($script:UseColor) {
        if ($NoNewline) { Write-Host $text -NoNewline -ForegroundColor $color } else { Write-Host $text -ForegroundColor $color }
    } else {
        if ($NoNewline) { Write-Host $text -NoNewline } else { Write-Host $text }
    }
}

function Draw-CardTop ([string]$title, [ConsoleColor]$border = [ConsoleColor]::Cyan) {
    $c = Get-ViewChars
    $inner = $boxWidth - 2
    $clean = ' ' + (Cut-Text $title ($inner - 6)) + ' '
    $left = [math]::Max(2, [int][math]::Floor(($inner - $clean.Length) / 2))
    $right = [math]::Max(0, $inner - $left - $clean.Length)
    Out-Ui ($c.TL + ($c.H * $left)) $border -NoNewline
    Out-Ui $clean Yellow -NoNewline
    Out-Ui (($c.H * $right) + $c.TR) $border
}

function Draw-CardDivider ([ConsoleColor]$border = [ConsoleColor]::DarkCyan) {
    $c = Get-ViewChars
    Out-Ui ($c.ML + ($c.H * ($boxWidth - 2)) + $c.MR) $border
}

function Draw-CardBottom ([ConsoleColor]$border = [ConsoleColor]::Cyan) {
    $c = Get-ViewChars
    Out-Ui ($c.BL + ($c.H * ($boxWidth - 2)) + $c.BR) $border
}

function Draw-CardRow ([string]$label, [string]$value, [ConsoleColor]$valueColor = [ConsoleColor]::White, [ConsoleColor]$border = [ConsoleColor]::Cyan) {
    $c = Get-ViewChars
    $inner = $boxWidth - 2
    $prefix = (' {0,-18}: ' -f $label)
    $val = Cut-Text $value ([math]::Max(10, $inner - $prefix.Length - 1))
    $pad = ' ' * [math]::Max(0, $inner - $prefix.Length - $val.Length)
    Out-Ui $c.V $border -NoNewline
    Out-Ui $prefix DarkGray -NoNewline
    Out-Ui ($val + $pad) $valueColor -NoNewline
    Out-Ui $c.V $border
}

function Draw-CardLine ([string]$text, [ConsoleColor]$color = [ConsoleColor]::Gray, [ConsoleColor]$border = [ConsoleColor]::Cyan) {
    $c = Get-ViewChars
    $inner = $boxWidth - 2
    $clean = Cut-Text (" $text") ($inner - 1)
    Out-Ui $c.V $border -NoNewline
    Out-Ui $clean.PadRight($inner) $color -NoNewline
    Out-Ui $c.V $border
}

function Invoke-CliJson ([string[]]$CliArgs) {
    $out = & $psExe -NoProfile -ExecutionPolicy Bypass -File $cliPath @CliArgs --json 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "Falha ao consultar CLI ($($CliArgs -join ' ')): $($out -join ' ')"
    }
    return (($out -join "`n") | ConvertFrom-Json)
}

switch ($View) {
    'doctor' {
        $doc = Invoke-CliJson @('doctor')
        Draw-CardTop (T 'view_doctor_title' 'CLOUDCARTRIDGE :: DIAGNOSTICO GERAL') Cyan
        $okStatus = ($doc.status -eq 'ok')
        Draw-CardRow 'Status' $(if ($okStatus) { T 'view_status_ok' '[OK] TUDO PRONTO PARA JOGAR' } else { T 'view_status_warn' '[ATENCAO] HA ITENS PARA REVISAR' }) $(if ($okStatus) { 'Green' } else { 'Yellow' })
        Draw-CardDivider
        Draw-CardRow 'Pasta de Jogos' $(if ($doc.library.exists) { "[OK] Conectada ($($doc.library.path))" } else { "[AUSENTE] $($doc.library.path)" }) $(if ($doc.library.exists) { 'Green' } else { 'Red' })
        Draw-CardRow 'RetroArch' $(if ($doc.retroarch.state -eq 'detected') { "[OK] Encontrado ($($doc.retroarch.path))" } else { '[AUSENTE] Nao localizado' }) $(if ($doc.retroarch.state -eq 'detected') { 'Green' } else { 'Yellow' })
        Draw-CardRow 'Nucleos (Cores)' ("$($doc.cores.detected) de $($doc.cores.total) sistemas prontos (ausentes: $($doc.cores.missing))") $(if ($doc.cores.missing -eq 0) { 'Green' } else { 'Yellow' })
        Draw-CardRow 'Emuladores Extras' ("$($doc.emulators.unique_detected) emulador(es) standalone pronto(s)") 'Cyan'
        $retText = if ($doc.config.cleanup_enabled -and $null -ne $doc.config.retention_days) { "$($doc.config.retention_days) dia(s) sem uso" } else { 'Desativada (Off)' }
        Draw-CardRow 'Cache no PC' ("$($doc.cache.local_cached) jogo(s) no disco | Fixados: $($doc.cache.pinned) | Retencao: $retText") 'White'
        Draw-CardRow 'Saves na Nuvem' $(if ($doc.config.cloud_save_sync) { '[OK] Protecao ativa (Save Guardian 3-vias)' } else { 'Desativado na configuracao' }) $(if ($doc.config.cloud_save_sync) { 'Green' } else { 'Gray' })
        Draw-CardDivider
        if (@($doc.issues).Count -eq 0) {
            Draw-CardLine (T 'view_no_issues' '[OK] Nenhum problema encontrado. Voce pode abrir o RetroArch normalmente!') Green
        } else {
            Draw-CardLine 'Avisos encontrados:' Yellow
            foreach ($iss in @($doc.issues)) {
                Draw-CardLine " - $iss" Yellow
            }
        }
        Draw-CardBottom Cyan
    }

    'detect' {
        $det = Invoke-CliJson @('detect', '--refresh')
        Draw-CardTop (T 'view_detect_title' 'CLOUDCARTRIDGE :: EMULADORES E NUCLEOS DETECTADOS') Cyan
        Draw-CardLine 'EMULADORES STANDALONE (fora do RetroArch):' Yellow
        Draw-CardDivider
        foreach ($emu in @($det.emulators)) {
            $badge = if ($emu.state -eq 'detected') { '[PRONTO]       ' } else { '[NAO INSTALADO]' }
            $color = if ($emu.state -eq 'detected') { 'Green' } else { 'Yellow' }
            $ver = if ($emu.version) { " (v$($emu.version))" } else { '' }
            Draw-CardLine ("$badge $($emu.emulator)$ver - $($emu.system)") $color
        }
        Draw-CardDivider
        $coresTotal = @($det.cores).Count
        $coresOk = @($det.cores | Where-Object { $_.state -eq 'detected' }).Count
        $coresMissing = @($det.cores | Where-Object { $_.state -ne 'detected' })
        Draw-CardRow 'Nucleos RetroArch' ("$coresOk de $coresTotal sistemas com nucleo instalado") $(if ($coresMissing.Count -eq 0) { 'Green' } else { 'Yellow' })
        if ($coresMissing.Count -gt 0) {
            foreach ($mc in @($coresMissing | Select-Object -First 8)) {
                Draw-CardLine (" [AUSENTE] $($mc.system) -> $($mc.core_name)") Yellow
            }
        }
        Draw-CardDivider
        Draw-CardLine 'Dica: se instalou um emulador portatil em outro disco, use na bandeja:' DarkGray
        Draw-CardLine 'Emuladores & Biblioteca -> Apontar Emulador Manualmente...' Cyan
        Draw-CardBottom Cyan
    }

    'saves' {
        Draw-CardTop 'CLOUDCARTRIDGE :: SAUDE DOS SEUS SAVES (SAVE GUARDIAN)' Cyan
        $saveDirs = @(Get-CloudCartridgeLocalSaveDirectories -RetroArchPath $config.retroarch_path -LocalRomsPath $config.local_roms_path)
        $raCfg = ''
        if ($config.retroarch_path) {
            $retroArchDir = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetFullPath($config.retroarch_path))
            $candidateCfg = [System.IO.Path]::Combine($retroArchDir, 'retroarch.cfg')
            if (Test-Path -LiteralPath $candidateCfg -PathType Leaf) { $raCfg = $candidateCfg }
        }
        $nativeConflict = $false
        if ($raCfg -and (Get-Command 'Get-CloudCartridgeNativeSaveSyncState' -ErrorAction SilentlyContinue)) {
            $syncState = Get-CloudCartridgeNativeSaveSyncState -ConfigPaths @($raCfg) -CloudCartridgeSyncEnabled ([bool]$config.enable_cloud_save_sync)
            $nativeConflict = [bool]$syncState.conflict
        }
        Draw-CardRow 'Sync Automatico' $(if ($config.enable_cloud_save_sync) { '[OK] Ativo (3-vias, preserva conflitos e 5 versoes)' } else { 'Desativado' }) $(if ($config.enable_cloud_save_sync) { 'Green' } else { 'Yellow' })
        Draw-CardRow 'Conflito RetroArch' $(if ($nativeConflict) { '[ATENCAO] Cloud Sync nativo do RetroArch tambem esta ligado!' } else { '[OK] Nenhum conflito detectado' }) $(if ($nativeConflict) { 'Yellow' } else { 'Green' })
        Draw-CardDivider
        Draw-CardLine 'PASTAS DE SAVES MONITORADAS:' Yellow
        $totalSaveFiles = 0
        foreach ($d in $saveDirs) {
            if (Test-Path -LiteralPath $d -PathType Container) {
                $cnt = @(Get-ChildItem -LiteralPath $d -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -match '^\.(srm|state|mcd|sav|state[0-9]+)$' }).Count
                $totalSaveFiles += $cnt
                Draw-CardLine (" [OK] $d ($cnt arquivo(s))") Green
            } else {
                Draw-CardLine (" [--] $d (pasta ainda nao criada)") DarkGray
            }
        }
        $cloudDir = if ($config.google_drive_roms_path) { [System.IO.Path]::Combine($config.google_drive_roms_path, '_RA_SAVES') } else { '' }
        if ($cloudDir -and (Test-Path -LiteralPath $cloudDir -PathType Container)) {
            Draw-CardRow 'Backup na Nuvem' "[OK] Conectado ($cloudDir)" Green
        } else {
            Draw-CardRow 'Backup na Nuvem' '[AVISO] Pasta _RA_SAVES na nuvem nao localizada' Yellow
        }
        Draw-CardDivider
        Draw-CardLine "Total encontrado localmente: $totalSaveFiles arquivo(s) de save/savestate." White
        Draw-CardLine 'Seus saves nunca sao apagados na limpeza de cache.' DarkGray
        Draw-CardBottom Cyan
    }

    'purge' {
        Draw-CardTop 'CLOUDCARTRIDGE :: LIMPEZA DE ESPACO EM DISCO' Cyan
        $retDays = if ($config.cleanup_enabled -and $null -ne $config.retention_days) { [int]$config.retention_days } else { 0 }
        if (-not $config.cleanup_enabled) {
            Draw-CardRow 'Politica Atual' 'Limpeza automatica DESATIVADA (Off)' Yellow
            Draw-CardLine 'Nenhum jogo foi removido. Altere em: Jogos & Cache -> Retencao.' Gray
        } else {
            Draw-CardRow 'Politica Atual' "Remover cache de jogos sem uso ha mais de $retDays dia(s)" Cyan
            Draw-CardDivider
            $regPath = Join-Path $config.local_roms_path '.cache_registry.json'
            $results = @(Invoke-CloudCartridgeCacheCleanup -RegistryPath $regPath -ManagedRoot $config.local_roms_path -RetentionDays $retDays -CleanupEnabled $true)
            $freed = @($results | Where-Object { $_.decision -eq 'dehydrated' })
            $kept = @($results | Where-Object { $_.decision -ne 'dehydrated' -and $_.decision -ne 'failed' })
            $failed = @($results | Where-Object { $_.decision -eq 'failed' })
            Draw-CardRow 'Jogos Liberados' "$($freed.Count) jogo(s)" $(if ($freed.Count -gt 0) { 'Green' } else { 'White' })
            Draw-CardRow 'Jogos Mantidos' "$($kept.Count) jogo(s) (recentes ou fixados em campanha)" 'Cyan'
            if ($failed.Count -gt 0) {
                Draw-CardRow 'Observacoes' "$($failed.Count) item(ns) controlados pelo Google Drive streaming" 'Yellow'
            }
            if ($freed.Count -eq 0) {
                Draw-CardLine '[OK] Nenhum jogo expirado no momento. Seu cache ja esta otimizado!' Green
            }
        }
        Draw-CardDivider
        Draw-CardLine 'Garantia: a limpeza nunca apaga arquivos na nuvem nem os seus saves.' DarkGray
        Draw-CardBottom Cyan
    }

    'playlists' {
        Draw-CardTop 'CLOUDCARTRIDGE :: PREVIA DE PLAYLISTS DO RETROARCH' Cyan
        $raDir = if ($config.retroarch_path) { [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetFullPath($config.retroarch_path)) } else { '' }
        $plDir = if ($raDir) { Join-Path $raDir 'playlists' } else { '' }
        if ($plDir -and (Test-Path -LiteralPath $plDir -PathType Container)) {
            $lpls = @(Get-ChildItem -LiteralPath $plDir -File -Filter '*.lpl' -ErrorAction SilentlyContinue | Sort-Object Name)
            Draw-CardRow 'Pasta Playlists' $plDir Cyan
            Draw-CardRow 'Total de Sistemas' "$($lpls.Count) playlist(s) (.lpl) encontradas" Green
            Draw-CardDivider
            foreach ($pl in @($lpls | Select-Object -First 12)) {
                $count = 0
                try {
                    $json = Get-Content -LiteralPath $pl.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
                    if ($json.items) { $count = @($json.items).Count }
                } catch {}
                Draw-CardLine (" - {0,-44} {1,6} jogo(s)" -f (Cut-Text $pl.BaseName 44), $count) White
            }
            if ($lpls.Count -gt 12) {
                Draw-CardLine " ... + $($lpls.Count - 12) outra(s) playlist(s)" DarkGray
            }
        } else {
            Draw-CardLine '[AVISO] Pasta de playlists do RetroArch nao encontrada.' Yellow
        }
        Draw-CardDivider
        Draw-CardLine 'Modo somente leitura: nenhuma playlist foi alterada.' DarkGray
        Draw-CardBottom Cyan
    }

    'thumbnails' {
        Draw-CardTop 'CLOUDCARTRIDGE :: PREVIA DE CAPAS (THUMBNAILS)' Cyan
        $thumbDir = ''
        if ($config.retroarch_path) {
            $raDir = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetFullPath($config.retroarch_path))
            $raCfg = Join-Path $raDir 'retroarch.cfg'
            if (Test-Path -LiteralPath $raCfg -PathType Leaf) {
                $m = Select-String -LiteralPath $raCfg -Pattern '^\s*thumbnails_directory\s*=\s*"([^"]+)"' -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($m -and $m.Matches.Count -gt 0) { $thumbDir = $m.Matches[0].Groups[1].Value.Trim() }
            }
            if (-not $thumbDir -or $thumbDir -eq 'default') { $thumbDir = Join-Path $raDir 'thumbnails' }
        }
        if ($thumbDir -and (Test-Path -LiteralPath $thumbDir -PathType Container)) {
            $sysDirs = @(Get-ChildItem -LiteralPath $thumbDir -Directory -ErrorAction SilentlyContinue | Sort-Object Name)
            Draw-CardRow 'Pasta de Capas' $thumbDir Cyan
            Draw-CardRow 'Sistemas com Arte' "$($sysDirs.Count) pasta(s) de sistema" Green
            Draw-CardDivider
            foreach ($sd in @($sysDirs | Select-Object -First 10)) {
                $boxDir = Join-Path $sd.FullName 'Named_Boxarts'
                $boxCount = if (Test-Path -LiteralPath $boxDir) { @(Get-ChildItem -LiteralPath $boxDir -File -Filter '*.png' -ErrorAction SilentlyContinue).Count } else { 0 }
                Draw-CardLine (" - {0,-44} {1,6} capa(s)" -f (Cut-Text $sd.Name 44), $boxCount) White
            }
            if ($sysDirs.Count -gt 10) {
                Draw-CardLine " ... + $($sysDirs.Count - 10) outro(s) sistema(s)" DarkGray
            }
        } else {
            Draw-CardLine '[AVISO] Pasta de thumbnails nao encontrada.' Yellow
        }
        Draw-CardDivider
        Draw-CardLine 'Capas personalizadas nunca sao sobrescritas pelo CloudCartridge.' DarkGray
        Draw-CardBottom Cyan
    }

    'support' {
        Draw-CardTop (T 'view_support_title' 'CLOUDCARTRIDGE :: APOIAR O PROJETO (OPEN-SOURCE)') Cyan
        $supportPath = Join-Path $scriptDir 'support.json'
        $configuredCount = 0
        if (Test-Path -LiteralPath $supportPath -PathType Leaf) {
            try {
                $sup = Get-Content -LiteralPath $supportPath -Raw -Encoding UTF8 | ConvertFrom-Json
                Draw-CardLine 'O CloudCartridge e gratuito e open-source (Licenca MIT).' Green
                Draw-CardLine 'Doacoes sao 100% voluntarias e apoiam apenas o desenvolvimento do software.' Gray
                Draw-CardDivider
                if ($sup.channels) {
                    $pix = $sup.channels.pix
                    if ($pix -and (-not [string]::IsNullOrWhiteSpace([string]$pix.key_display) -or -not [string]::IsNullOrWhiteSpace([string]$pix.copy_paste))) {
                        $configuredCount++
                        $pixVal = if (-not [string]::IsNullOrWhiteSpace([string]$pix.key_display)) { [string]$pix.key_display } else { [string]$pix.copy_paste }
                        Draw-CardRow 'Pix (Brasil)' $pixVal Green
                        if ($pix.qr_image_path) {
                            $qrFull = Join-Path $scriptDir ([string]$pix.qr_image_path)
                            if (Test-Path -LiteralPath $qrFull -PathType Leaf) {
                                Draw-CardRow 'QR Code PNG' $qrFull Cyan
                            }
                        }
                    }
                    foreach ($propName in @('livepix', 'apoia_se', 'github_sponsors', 'kofi', 'buy_me_a_coffee', 'patreon', 'paypal')) {
                        $ch = $sup.channels.$propName
                        if ($ch -and -not [string]::IsNullOrWhiteSpace([string]$ch.url)) {
                            $configuredCount++
                            $lbl = if ($ch.label) { [string]$ch.label } else { $propName }
                            Draw-CardRow $lbl ([string]$ch.url) Cyan
                        }
                    }
                }
                if ($configuredCount -eq 0) {
                    Draw-CardLine '[INFO] Nenhum canal de doacao configurado ainda neste pacote.' Yellow
                    Draw-CardLine 'Para ativar, preencha os links desejados em: support.json' White
                    Draw-CardLine 'Canais suportados: Pix, LivePix, APOIA.se, GitHub Sponsors,' DarkGray
                    Draw-CardLine 'Ko-fi, Buy Me a Coffee, Patreon e PayPal.me.' DarkGray
                }
            } catch {
                Draw-CardLine '[AVISO] Nao foi possivel ler support.json.' Yellow
            }
        } else {
            Draw-CardLine '[INFO] Arquivo support.json nao encontrado.' Yellow
        }
        Draw-CardDivider
        Draw-CardLine 'Transparencia: doacoes nunca vendem ROMs, BIOS ou acesso a jogos.' DarkGray
        Draw-CardBottom Cyan
    }
}

if (-not $NoPause -and $script:IsInteractive) {
    Out-Ui ("`n" + (T 'view_press_key' 'Pressione qualquer tecla para fechar...')) Gray
    [void][System.Console]::ReadKey($true)
}
