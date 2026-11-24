# ==============================================================================
# CloudCartridge.Login.ps1 - Area de Login & Perfis Isolados de Saves (BETA)
# Cada usuario autenticado recebe uma pasta propria em _RA_SAVES\profiles\<UUID>
# Credenciais protegidas localmente via Windows DPAPI (nunca em logs ou Git)
# ==============================================================================

[CmdletBinding()]
param(
    [string]$ConfigPath = '',
    [string]$DatabasePath = '',
    [string]$CredentialPath = '',
    [switch]$StatusOnly
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

$scriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($ConfigPath)) { $ConfigPath = Join-Path $scriptDir 'config.json' }
Import-Module (Join-Path $scriptDir 'CloudCartridge.Core.psm1') -Force
Import-Module (Join-Path $scriptDir 'CloudCartridge.Host.psm1') -Force

$config = Get-CloudCartridgeConfig -ConfigPath $ConfigPath
$baseSavesRoot = if ($config.google_drive_roms_path) {
    Join-Path $config.google_drive_roms_path '_RA_SAVES'
} else {
    Join-Path $config.local_roms_path '_RA_SAVES'
}
if ([string]::IsNullOrWhiteSpace($DatabasePath)) {
    $DatabasePath = Join-Path $baseSavesRoot '_beta_profiles.json'
}
if ([string]::IsNullOrWhiteSpace($CredentialPath)) {
    $CredentialPath = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'CloudCartridge\active-profile.dpapi.json'
}

if ($StatusOnly) {
    $active = Get-CloudCartridgeActiveProfileSaveRoot -BaseSavesRoot $baseSavesRoot -CredentialPath $CredentialPath -DatabasePath $DatabasePath
    $active | ConvertTo-Json -Depth 4
    exit 0
}

$isInteractive = $false
try { $isInteractive = (-not [Console]::IsOutputRedirected) } catch {}
if ($isInteractive) {
    try { $host.UI.RawUI.WindowTitle = 'CloudCartridge - Login & Perfis de Saves (BETA)' } catch {}
}

$w = 82
$tl = [string][char]0x250C; $tr = [string][char]0x2510
$bl = [string][char]0x2514; $br = [string][char]0x2518
$h  = [string][char]0x2500; $v  = [string][char]0x2502
$ml = [string][char]0x251C; $mr = [string][char]0x2524

function Draw-Top ([string]$title) {
    $inner = $w - 2; $t = " $title "
    $l = [math]::Max(2, [int][math]::Floor(($inner - $t.Length) / 2))
    $r = [math]::Max(0, $inner - $l - $t.Length)
    Write-Host ($tl + ($h * $l)) -NoNewline -ForegroundColor Cyan
    Write-Host $t -NoNewline -ForegroundColor Yellow
    Write-Host (($h * $r) + $tr) -ForegroundColor Cyan
}
function Draw-Div { Write-Host ($ml + ($h * ($w - 2)) + $mr) -ForegroundColor DarkCyan }
function Draw-Bot { Write-Host ($bl + ($h * ($w - 2)) + $br) -ForegroundColor Cyan }
function Draw-Line ([string]$text, [ConsoleColor]$color = [ConsoleColor]::White) {
    $inner = $w - 2
    $s = " $text"
    if ($s.Length -gt ($inner - 1)) { $s = $s.Substring(0, $inner - 4) + '...' }
    Write-Host $v -NoNewline -ForegroundColor Cyan
    Write-Host $s.PadRight($inner) -NoNewline -ForegroundColor $color
    Write-Host $v -ForegroundColor Cyan
}

while ($true) {
    if ($isInteractive) { try { Clear-Host } catch {} }
    $active = Get-CloudCartridgeActiveProfileSaveRoot -BaseSavesRoot $baseSavesRoot -CredentialPath $CredentialPath -DatabasePath $DatabasePath
    $dbStatus = Get-CloudCartridgeHostStatus -DatabasePath $DatabasePath

    Draw-Top 'CLOUDCARTRIDGE :: LOGIN & SAVES POR USUARIO (BETA)'
    if ($active.authenticated) {
        Draw-Line ("Perfil Ativo   : $($active.display_name)  [Codigo: $($active.profile_code)]") Green
        Draw-Line ("Pasta de Saves : $($active.save_root)") Cyan
    } else {
        Draw-Line 'Perfil Ativo   : Nenhum usuario conectado (usando pasta padrao _RA_SAVES)' Yellow
    }
    Draw-Line ("Vagas Beta     : $($dbStatus.active_guests)/$($dbStatus.capacity) convidados ativos | Vagas livres: $($dbStatus.free_slots)") Gray
    Draw-Div
    Draw-Line '[1] Criar novo perfil e fazer login (gera pasta privada + chave de recuperacao)' White
    Draw-Line '[2] Entrar em perfil existente (Codigo 8 chars + Chave de Recuperacao)' White
    Draw-Line '[3] Listar perfis cadastrados (sem segredos)' White
    Draw-Line '[4] Sair do perfil atual (Logout - nunca apaga saves)' Yellow
    Draw-Line '[0] Fechar' Gray
    Draw-Bot

    $opt = Read-Host "`nEscolha uma opcao"
    switch ($opt) {
        '1' {
            $name = Read-Host 'Digite seu nome de exibicao (ex: Arthur, Israel)'
            if ([string]::IsNullOrWhiteSpace($name)) { continue }
            $customCode = Read-Host 'Codigo de perfil 8 chars (opcional, deixe vazio para gerar automatico)'
            try {
                $createArgs = @{ DatabasePath = $DatabasePath; DataRoot = $baseSavesRoot; DisplayName = $name }
                if (-not [string]::IsNullOrWhiteSpace($customCode)) { $createArgs['ProfileCode'] = $customCode.Trim() }
                $created = New-CloudCartridgeHostProfile @createArgs
                Write-Host ''
                Draw-Top 'ATENCAO - GUARDE SUA CHAVE DE RECUPERACAO'
                Draw-Line ("Nome           : $($created.display_name)") White
                Draw-Line ("Codigo Perfil  : $($created.profile_code)  (ID de apresentacao, NAO e senha)") Cyan
                Draw-Line ("CHAVE SECRETA  : $($created.recovery_key)") Yellow
                Draw-Div
                Draw-Line 'Salve a CHAVE SECRETA em um gerenciador de senhas agora.' Gray
                Draw-Line 'Ela sera exibida apenas esta vez e e obrigatoria para recuperar saves.' Gray
                Draw-Bot

                $confirm = Read-Host "`nConfirme digitando/colando sua CHAVE SECRETA"
                $confirmResult = $null
                try {
                    $confirmResult = Confirm-CloudCartridgeRecoveryKey -DatabasePath $DatabasePath -ProfileId $created.profile_id -RecoveryKey $confirm.Trim()
                } catch {}
                if (-not $confirmResult -or -not $confirmResult.confirmed) {
                    Write-Host '[ERRO] Chave nao confere. Login local nao gravado.' -ForegroundColor Red
                    Start-Sleep -Seconds 3
                    continue
                }

                $null = Save-CloudCartridgeClientCredential `
                    -CredentialPath $CredentialPath `
                    -ProfileId $created.profile_id `
                    -ProfileCode $created.profile_code `
                    -DeviceToken $created.device_token `
                    -RecoveryKey $created.recovery_key
                $userSaveDir = Join-Path (Join-Path $baseSavesRoot 'profiles') $created.profile_id
                if (-not (Test-Path -LiteralPath $userSaveDir)) {
                    New-Item -ItemType Directory -Path $userSaveDir -Force | Out-Null
                }
                Write-Host "`n[OK] Login concluido com DPAPI! Sua pasta isolada de saves:" -ForegroundColor Green
                Write-Host "     $userSaveDir" -ForegroundColor Cyan
                Start-Sleep -Seconds 3
            } catch {
                Write-Host "`n[ERRO] $($_.Exception.Message)" -ForegroundColor Red
                Start-Sleep -Seconds 3
            }
        }
        '2' {
            $code = Read-Host 'Codigo do perfil (8 caracteres, ex: K7M4P9XA)'
            $rkey = Read-Host 'Chave de Recuperacao secreta'
            try {
                $normCode = $code.Trim().ToUpperInvariant()
                $recovered = New-CloudCartridgeRecoveredDevice -DatabasePath $DatabasePath -ProfileCode $normCode -RecoveryKey $rkey.Trim()
                $summary = Get-CloudCartridgeHostProfileSummary -DatabasePath $DatabasePath -ProfileId $recovered.profile_id
                $welcomeName = if ($summary -and $summary.display_name) { $summary.display_name } else { $normCode }
                $null = Save-CloudCartridgeClientCredential `
                    -CredentialPath $CredentialPath `
                    -ProfileId $recovered.profile_id `
                    -ProfileCode $normCode `
                    -DeviceToken $recovered.device_token `
                    -RecoveryKey $rkey.Trim()
                Write-Host "`n[OK] Bem-vindo de volta, $welcomeName! Credencial protegida salva via DPAPI." -ForegroundColor Green
                Start-Sleep -Seconds 2
            } catch {
                Write-Host "`n[ERRO] Falha na autenticacao: $($_.Exception.Message)" -ForegroundColor Red
                Start-Sleep -Seconds 3
            }
        }
        '3' {
            Write-Host ''
            Draw-Top 'PERFIS CADASTRADOS (SEM SEGREDOS)'
            if (@($dbStatus.profiles).Count -eq 0) {
                Draw-Line 'Nenhum perfil cadastrado ainda.' Gray
            } else {
                foreach ($p in @($dbStatus.profiles)) {
                    $st = if ($p.active) { 'ATIVO' } else { 'REVOGADO' }
                    Draw-Line (" - $($p.display_name) | Codigo: $($p.profile_code) | $st | Dispositivos: $($p.devices)") White
                }
            }
            Draw-Bot
            Write-Host "`nPressione qualquer tecla para voltar..." -ForegroundColor Gray
            [void][System.Console]::ReadKey($true)
        }
        '4' {
            if (Test-Path -LiteralPath $CredentialPath -PathType Leaf) {
                Remove-Item -LiteralPath $CredentialPath -Force
                Write-Host "`n[OK] Logout realizado. Seus saves na nuvem permanecem intactos." -ForegroundColor Green
            } else {
                Write-Host "`n[INFO] Nenhum perfil conectado neste PC." -ForegroundColor Gray
            }
            Start-Sleep -Seconds 2
        }
        '0' { exit 0 }
    }
}
