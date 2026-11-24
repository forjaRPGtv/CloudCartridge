# ==============================================================================
# CloudROM Telemetry Dashboard - Open-Source Edition
# Com Cloud Save Sync, Multi-Disc Pre-fetch & Campanha Fixada (Pin)
# Arthur Reis Projetos
# ==============================================================================

[CmdletBinding()]
param (
    [string]$FilePath = '',
    [switch]$LaunchAfter = $false,
    [switch]$DashboardOnly = $false,
    [switch]$PrefetchOnly = $false,
    [switch]$AlwaysOnTop = $false,
    [switch]$Popout = $false,
    [switch]$NoWaitAfter = $false,
    [switch]$NoLogo = $false,
    [switch]$NoColor = $false,
    [switch]$Ascii = $false
)

$ErrorActionPreference = 'Stop'
try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
}
catch {}

$script:IsInteractive = $false
try {
    $script:IsInteractive = (-not [Console]::IsOutputRedirected)
}
catch {
    $script:IsInteractive = $false
}

$script:UseColor = ($script:IsInteractive -and -not $NoColor)
$script:UseUnicode = ($script:IsInteractive -and -not $Ascii)

# Ajustar tamanho e titulo da janela
if ($script:IsInteractive) {
    try {
        $host.UI.RawUI.WindowTitle = 'Telemetria CloudCartridge - Downloads & Retencao de Jogos'
        $currentSize = $host.UI.RawUI.WindowSize
        $maxWidth = $host.UI.RawUI.MaxWindowSize.Width
        $maxHeight = $host.UI.RawUI.MaxWindowSize.Height
        if ($Popout -and -not $DashboardOnly -and -not [string]::IsNullOrWhiteSpace($FilePath)) {
            $targetWidth = 66
            $targetHeight = 9
            if ($maxWidth -gt 0) { $targetWidth = [math]::Min($targetWidth, $maxWidth) }
            if ($maxHeight -gt 0) { $targetHeight = [math]::Min($targetHeight, $maxHeight) }
            $host.UI.RawUI.WindowSize = New-Object System.Management.Automation.Host.Size([math]::Min($currentSize.Width, $targetWidth), [math]::Min($currentSize.Height, $targetHeight))
            $host.UI.RawUI.BufferSize = New-Object System.Management.Automation.Host.Size($targetWidth, $targetHeight)
            $host.UI.RawUI.WindowSize = New-Object System.Management.Automation.Host.Size($targetWidth, $targetHeight)
        }
        else {
            $targetWidth = [math]::Max($currentSize.Width, 94)
            $targetHeight = [math]::Max($currentSize.Height, 34)
            if ($maxWidth -gt 0) { $targetWidth = [math]::Min($targetWidth, $maxWidth) }
            if ($maxHeight -gt 0) { $targetHeight = [math]::Min($targetHeight, $maxHeight) }
            if ($host.UI.RawUI.BufferSize.Width -lt $targetWidth) {
                $host.UI.RawUI.BufferSize = New-Object System.Management.Automation.Host.Size($targetWidth, [math]::Max($host.UI.RawUI.BufferSize.Height, $targetHeight))
            }
            if ($currentSize.Width -lt $targetWidth -or $currentSize.Height -lt $targetHeight) {
                $host.UI.RawUI.WindowSize = New-Object System.Management.Automation.Host.Size($targetWidth, $targetHeight)
            }
        }
    }
    catch {}
}

$scriptDir = $PSScriptRoot
$configFile = Join-Path $scriptDir 'config.json'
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
$script:Locale = Get-CloudCartridgeLocale -Language $config.language -LocalesRoot (Join-Path $scriptDir 'locales')
function Get-UiLabel ([string]$Key, [string]$Fallback) {
    return Get-CloudCartridgeText -Locale $script:Locale -Key $Key -Fallback $Fallback
}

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

function Get-RegistryData {
    if (Test-Path -LiteralPath $registryFile) {
        try {
            return Get-Content -LiteralPath $registryFile -Raw -Encoding UTF8 | ConvertFrom-Json
        }
        catch {}
    }
    return [PSCustomObject]@{ retention_days = $retentionDays; games = [PSCustomObject]@{} }
}

function Save-RegistryData ($reg) {
    Write-CloudCartridgeJsonAtomic -InputObject $reg -Path $registryFile -Depth 5
}

function Get-TelemetryBoxWidth {
    if ($Popout) {
        $width = 64
        if ($script:IsInteractive) {
            try {
                $winWidth = $host.UI.RawUI.WindowSize.Width
                if ($winWidth -ge 44) {
                    $width = [math]::Max(52, [math]::Min(64, $winWidth - 2))
                }
            }
            catch {}
        }
        return $width
    }
    $width = 88
    if ($script:IsInteractive) {
        try {
            $winWidth = $host.UI.RawUI.WindowSize.Width
            if ($winWidth -ge 40) {
                $width = [math]::Max(66, [math]::Min(92, $winWidth - 2))
            }
        }
        catch {}
    }
    return $width
}

function Get-TelemetryBoxChars {
    if ($script:UseUnicode) {
        return @{
            TL     = [string][char]0x250C
            TR     = [string][char]0x2510
            BL     = [string][char]0x2514
            BR     = [string][char]0x2518
            H      = [string][char]0x2500
            V      = [string][char]0x2502
            ML     = [string][char]0x251C
            MR     = [string][char]0x2524
            Filled = [string][char]0x2588
            Empty  = [string][char]0x2591
        }
    }
    return @{
        TL     = '+'
        TR     = '+'
        BL     = '+'
        BR     = '+'
        H      = '-'
        V      = '|'
        ML     = '+'
        MR     = '+'
        Filled = '#'
        Empty  = '.'
    }
}

function Format-TelemetryText ([string]$text, [int]$maxLength) {
    if ($null -eq $text) { $text = '' }
    if ($maxLength -le 0) { return '' }
    if ($text.Length -le $maxLength) { return $text }
    if ($maxLength -le 3) { return $text.Substring(0, $maxLength) }
    return $text.Substring(0, $maxLength - 3) + '...'
}

function Format-TelemetrySize ([double]$bytes) {
    if ($bytes -lt 0) { $bytes = 0 }
    if ($bytes -ge 1GB) {
        return ('{0:N2} GB' -f ($bytes / 1GB))
    }
    elseif ($bytes -ge 1MB) {
        return ('{0:N2} MB' -f ($bytes / 1MB))
    }
    elseif ($bytes -ge 1KB) {
        return ('{0:N1} KB' -f ($bytes / 1KB))
    }
    return ('{0:N0} B' -f $bytes)
}

function Format-TelemetryDuration ([double]$seconds) {
    if ($seconds -lt 0 -or [double]::IsNaN($seconds) -or [double]::IsInfinity($seconds)) {
        return '--:--'
    }
    $totalSecs = [int][math]::Round($seconds)
    $ts = [TimeSpan]::FromSeconds($totalSecs)
    if ($ts.TotalHours -ge 1) {
        return ('{0:D2}:{1:D2}:{2:D2}' -f [int][math]::Floor($ts.TotalHours), $ts.Minutes, $ts.Seconds)
    }
    return ('{0:D2}:{1:D2}' -f $ts.Minutes, $ts.Seconds)
}

function Get-ProgressBar ([double]$percent, [int]$barWidth = 44) {
    $clamped = [math]::Max(0.0, [math]::Min(100.0, $percent))
    if ($barWidth -lt 4) { $barWidth = 4 }
    $chars = Get-TelemetryBoxChars
    $completedWidth = [int][math]::Floor(($clamped / 100.0) * $barWidth)
    if ($clamped -ge 100.0) { $completedWidth = $barWidth }
    $remainingWidth = [math]::Max(0, $barWidth - $completedWidth)
    return ($chars.Filled * $completedWidth) + ($chars.Empty * $remainingWidth)
}

function Write-UiText {
    param(
        [string]$Text,
        [ConsoleColor]$ForegroundColor = [ConsoleColor]::Gray,
        [switch]$NoNewline
    )
    if ($script:UseColor) {
        if ($NoNewline) {
            Write-Host $Text -NoNewline -ForegroundColor $ForegroundColor
        }
        else {
            Write-Host $Text -ForegroundColor $ForegroundColor
        }
    }
    else {
        if ($NoNewline) {
            Write-Host $Text -NoNewline
        }
        else {
            Write-Host $Text
        }
    }
}

function Write-BoxTop ([string]$title, [int]$boxWidth, [ConsoleColor]$borderColor = [ConsoleColor]::Cyan, [ConsoleColor]$titleColor = [ConsoleColor]::Yellow) {
    $c = Get-TelemetryBoxChars
    $inner = $boxWidth - 2
    if ([string]::IsNullOrWhiteSpace($title)) {
        Write-UiText ($c.TL + ($c.H * $inner) + $c.TR) -ForegroundColor $borderColor
        return
    }
    $cleanTitle = ' ' + (Format-TelemetryText $title ([math]::Max(10, $inner - 6))) + ' '
    $leftPad = [math]::Max(2, [int][math]::Floor(($inner - $cleanTitle.Length) / 2))
    $rightPad = [math]::Max(0, $inner - $leftPad - $cleanTitle.Length)
    Write-UiText ($c.TL + ($c.H * $leftPad)) -ForegroundColor $borderColor -NoNewline
    Write-UiText $cleanTitle -ForegroundColor $titleColor -NoNewline
    Write-UiText (($c.H * $rightPad) + $c.TR) -ForegroundColor $borderColor
}

function Write-BoxDivider ([int]$boxWidth, [ConsoleColor]$borderColor = [ConsoleColor]::DarkCyan) {
    $c = Get-TelemetryBoxChars
    $inner = $boxWidth - 2
    Write-UiText ($c.ML + ($c.H * $inner) + $c.MR) -ForegroundColor $borderColor
}

function Write-BoxBottom ([int]$boxWidth, [ConsoleColor]$borderColor = [ConsoleColor]::Cyan) {
    $c = Get-TelemetryBoxChars
    $inner = $boxWidth - 2
    Write-UiText ($c.BL + ($c.H * $inner) + $c.BR) -ForegroundColor $borderColor
}

function Write-BoxKeyValue ([string]$label, [string]$value, [int]$boxWidth, [ConsoleColor]$valueColor = [ConsoleColor]::White, [ConsoleColor]$borderColor = [ConsoleColor]::Cyan) {
    $c = Get-TelemetryBoxChars
    $inner = $boxWidth - 2
    $prefix = (' {0,-11}: ' -f $label)
    $maxValLen = [math]::Max(8, $inner - $prefix.Length - 1)
    $cleanVal = Format-TelemetryText $value $maxValLen
    $padding = ' ' * [math]::Max(0, $inner - $prefix.Length - $cleanVal.Length)
    Write-UiText $c.V -ForegroundColor $borderColor -NoNewline
    Write-UiText $prefix -ForegroundColor DarkGray -NoNewline
    Write-UiText ($cleanVal + $padding) -ForegroundColor $valueColor -NoNewline
    Write-UiText $c.V -ForegroundColor $borderColor
}

function Set-TelemetryCursor ([int]$left, [int]$top) {
    try {
        if ($script:IsInteractive -and $top -ge 0 -and $top -lt [Console]::BufferHeight) {
            [Console]::CursorLeft = $left
            [Console]::CursorTop = $top
        }
    }
    catch {}
}

function Ensure-TelemetryWindowNative {
    if (-not ([System.Management.Automation.PSTypeName]'CloudCartridge.ConsoleWindowNativeV4').Type) {
        Add-Type -Namespace 'CloudCartridge' -Name 'ConsoleWindowNativeV4' -MemberDefinition @'
            [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
            public struct RECT {
                public int Left;
                public int Top;
                public int Right;
                public int Bottom;
            }

            [System.Runtime.InteropServices.DllImport("kernel32.dll")]
            public static extern System.IntPtr GetConsoleWindow();

            [System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
            public static extern System.IntPtr GetStdHandle(int nStdHandle);

            [System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
            public static extern bool GetConsoleMode(System.IntPtr hConsoleHandle, out uint lpMode);

            [System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
            public static extern bool SetConsoleMode(System.IntPtr hConsoleHandle, uint dwMode);

            [System.Runtime.InteropServices.DllImport("user32.dll")]
            public static extern System.IntPtr GetAncestor(System.IntPtr hwnd, uint gaFlags);

            [System.Runtime.InteropServices.DllImport("user32.dll")]
            public static extern bool IsWindowVisible(System.IntPtr hwnd);

            [System.Runtime.InteropServices.DllImport("user32.dll")]
            public static extern bool GetWindowRect(System.IntPtr hWnd, out RECT lpRect);

            [System.Runtime.InteropServices.DllImport("user32.dll")]
            public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, ref RECT pvParam, uint fWinIni);

            [System.Runtime.InteropServices.DllImport("user32.dll")]
            public static extern bool ShowWindow(System.IntPtr hWnd, int nCmdShow);

            [System.Runtime.InteropServices.DllImport("user32.dll")]
            public static extern int GetWindowLong(System.IntPtr hWnd, int nIndex);

            [System.Runtime.InteropServices.DllImport("user32.dll")]
            public static extern int SetWindowLong(System.IntPtr hWnd, int nIndex, int dwNewLong);

            [System.Runtime.InteropServices.DllImport("user32.dll", SetLastError = true)]
            public static extern bool SetWindowPos(
                System.IntPtr hWnd,
                System.IntPtr hWndInsertAfter,
                int X,
                int Y,
                int cx,
                int cy,
                uint uFlags
            );
'@
    }
}

function Enable-TelemetryVirtualTerminal {
    if (-not $script:IsInteractive -or -not $script:UseColor) { return $false }
    try {
        Ensure-TelemetryWindowNative
        $stdOut = [CloudCartridge.ConsoleWindowNativeV4]::GetStdHandle(-11)
        if ($stdOut -eq [System.IntPtr]::Zero) { return $false }
        [uint32]$mode = 0
        if (-not [CloudCartridge.ConsoleWindowNativeV4]::GetConsoleMode($stdOut, [ref]$mode)) { return $false }
        $vtFlag = [uint32]0x0004
        if (($mode -band $vtFlag) -ne 0) { return $true }
        return [CloudCartridge.ConsoleWindowNativeV4]::SetConsoleMode($stdOut, ($mode -bor $vtFlag))
    }
    catch {
        return $false
    }
}

function Get-TelemetryWindowHandle {
    Ensure-TelemetryWindowNative
    $hwnd = [CloudCartridge.ConsoleWindowNativeV4]::GetConsoleWindow()
    if ($hwnd -ne [System.IntPtr]::Zero) {
        $rootOwner = [CloudCartridge.ConsoleWindowNativeV4]::GetAncestor($hwnd, 3)
        if ($rootOwner -ne [System.IntPtr]::Zero -and [CloudCartridge.ConsoleWindowNativeV4]::IsWindowVisible($rootOwner)) {
            $hwnd = $rootOwner
        }
    }
    return $hwnd
}

function Set-TelemetryWindowTopMost ([bool]$Enable, [string]$DockCorner = '', [switch]$FixedSize) {
    if (-not $script:IsInteractive) { return }
    try {
        $hwnd = Get-TelemetryWindowHandle
        if ($hwnd -eq [System.IntPtr]::Zero) { return }
        if ($FixedSize) {
            $gwlStyle = -16
            $wsThickFrame = 0x00040000
            $wsMaximizeBox = 0x00010000
            $style = [CloudCartridge.ConsoleWindowNativeV4]::GetWindowLong($hwnd, $gwlStyle)
            $newStyle = $style -band (-bnot ($wsThickFrame -bor $wsMaximizeBox))
            $null = [CloudCartridge.ConsoleWindowNativeV4]::SetWindowLong($hwnd, $gwlStyle, $newStyle)
        }
        $insertAfter = if ($Enable) { [System.IntPtr](-1) } else { [System.IntPtr](-2) }
        if (-not [string]::IsNullOrWhiteSpace($DockCorner)) {
            $workArea = New-Object CloudCartridge.ConsoleWindowNativeV4+RECT
            $winRect = New-Object CloudCartridge.ConsoleWindowNativeV4+RECT
            $gotWork = [CloudCartridge.ConsoleWindowNativeV4]::SystemParametersInfo(0x0030, 0, [ref]$workArea, 0)
            $gotRect = [CloudCartridge.ConsoleWindowNativeV4]::GetWindowRect($hwnd, [ref]$winRect)
            if ($gotWork -and $gotRect) {
                $winWidth = [math]::Max(200, $winRect.Right - $winRect.Left)
                $winHeight = [math]::Max(120, $winRect.Bottom - $winRect.Top)
                $margin = 14
                switch ($DockCorner.ToLowerInvariant()) {
                    'bottom-right' {
                        $targetX = [math]::Max($workArea.Left + $margin, $workArea.Right - $winWidth - $margin)
                        $targetY = [math]::Max($workArea.Top + 8, $workArea.Bottom - $winHeight - $margin)
                    }
                    'top-left' {
                        $targetX = $workArea.Left + $margin
                        $targetY = $workArea.Top + $margin
                    }
                    'top-right' {
                        $targetX = [math]::Max($workArea.Left + $margin, $workArea.Right - $winWidth - $margin)
                        $targetY = $workArea.Top + $margin
                    }
                    default {
                        $targetX = $workArea.Left + $margin
                        $targetY = [math]::Max($workArea.Top + 8, $workArea.Bottom - $winHeight - $margin)
                    }
                }
                $flags = [uint32](0x0001 -bor 0x0020 -bor 0x0040) # SWP_NOSIZE | SWP_FRAMECHANGED | SWP_SHOWWINDOW
                $null = [CloudCartridge.ConsoleWindowNativeV4]::SetWindowPos($hwnd, $insertAfter, $targetX, $targetY, 0, 0, $flags)
                return
            }
        }
        $flags = [uint32](0x0001 -bor 0x0002 -bor 0x0040) # SWP_NOSIZE | SWP_NOMOVE | SWP_SHOWWINDOW
        $null = [CloudCartridge.ConsoleWindowNativeV4]::SetWindowPos($hwnd, $insertAfter, 0, 0, 0, 0, $flags)
    }
    catch {}
}

function Minimize-TelemetryWindow {
    if (-not $script:IsInteractive) { return }
    try {
        $hwnd = Get-TelemetryWindowHandle
        if ($hwnd -ne [System.IntPtr]::Zero) {
            $null = [CloudCartridge.ConsoleWindowNativeV4]::ShowWindow($hwnd, 6) # SW_MINIMIZE
        }
    }
    catch {}
}

function Render-DownloadProgressBlock {
    param(
        [int]$AnchorTop,
        [int]$AnchorLeft = 0,
        [int]$BoxWidth,
        [double]$Percent,
        [long]$BytesRead,
        [long]$TotalBytes,
        [double]$InstantSpeedMBs,
        [double]$AverageSpeedMBs,
        [double]$ElapsedSec,
        [double]$EtaSec,
        [string]$PhaseText,
        [string]$SpinnerChar,
        [ConsoleColor]$BarColor = [ConsoleColor]::Green,
        [ConsoleColor]$PhaseColor = [ConsoleColor]::Yellow,
        [switch]$NoTrailingNewline
    )

    $c = Get-TelemetryBoxChars
    $inner = $BoxWidth - 2
    $clampedPct = [math]::Max(0.0, [math]::Min(100.0, $Percent))
    $pctText = ('{0,5:N1}%' -f $clampedPct)

    # Linha 0: Fase + Percentual alinhado a direita
    $leftPhase = " [$SpinnerChar] $PhaseText"
    $maxPhaseLen = [math]::Max(10, $inner - $pctText.Length - 2)
    $leftPhase = Format-TelemetryText $leftPhase $maxPhaseLen
    $gap0 = ' ' * [math]::Max(1, $inner - $leftPhase.Length - $pctText.Length - 1)

    # Linha 1: Barra de progresso ocupando toda a largura util do card
    $barWidth = [math]::Max(20, $inner - 4)
    $completedWidth = [int][math]::Floor(($clampedPct / 100.0) * $barWidth)
    if ($clampedPct -ge 100.0) { $completedWidth = $barWidth }
    $remainingWidth = [math]::Max(0, $barWidth - $completedWidth)
    $filledPart = $c.Filled * $completedWidth
    $emptyPart = $c.Empty * $remainingWidth

    # Linha 2: Transferido
    $bytesValue = '{0} / {1}' -f (Format-TelemetrySize $BytesRead), (Format-TelemetrySize $TotalBytes)

    # Linha 3: Velocidade
    $speedValue = if ($AverageSpeedMBs -gt 0 -or $InstantSpeedMBs -gt 0) {
        '{0:N2} MB/s  (media: {1:N2} MB/s)' -f $InstantSpeedMBs, $AverageSpeedMBs
    }
    else {
        'Calculando...'
    }

    # Linha 4: Tempo / ETA
    $elapsedText = Format-TelemetryDuration $ElapsedSec
    $etaText = if ($clampedPct -ge 100.0) {
        '00:00'
    }
    elseif ($EtaSec -ge 0 -and -not [double]::IsInfinity($EtaSec)) {
        '~' + (Format-TelemetryDuration $EtaSec)
    }
    else {
        'calculando...'
    }
    $timeValue = "$elapsedText decorrido  |  Restante: $etaText"

    if ($AnchorTop -ge 0) {
        Set-TelemetryCursor -left $AnchorLeft -top $AnchorTop
    }

    # Linha 0
    Write-UiText $c.V -ForegroundColor Cyan -NoNewline
    Write-UiText $leftPhase -ForegroundColor $PhaseColor -NoNewline
    Write-UiText $gap0 -ForegroundColor Gray -NoNewline
    Write-UiText ($pctText + ' ') -ForegroundColor Yellow -NoNewline
    Write-UiText $c.V -ForegroundColor Cyan -NoNewline:$NoTrailingNewline

    # Linha 1
    if ($AnchorTop -ge 0) { Set-TelemetryCursor -left $AnchorLeft -top ($AnchorTop + 1) }
    Write-UiText ($c.V + ' [') -ForegroundColor Cyan -NoNewline
    if ($filledPart.Length -gt 0) {
        Write-UiText $filledPart -ForegroundColor $BarColor -NoNewline
    }
    if ($emptyPart.Length -gt 0) {
        Write-UiText $emptyPart -ForegroundColor DarkGray -NoNewline
    }
    Write-UiText ('] ' + $c.V) -ForegroundColor Cyan -NoNewline:$NoTrailingNewline

    # Linha 2: Transferido (no modo Popout combina bytes + velocidade em 1 linha compacta)
    if ($Popout) {
        $speedShort = if ($AverageSpeedMBs -gt 0 -or $InstantSpeedMBs -gt 0) {
            '{0:N2} MB/s' -f $InstantSpeedMBs
        }
        else {
            'calculando...'
        }
        $compactStats = ' {0} / {1}  |  {2}' -f (Format-TelemetrySize $BytesRead), (Format-TelemetrySize $TotalBytes), $speedShort
        $compactStats = Format-TelemetryText $compactStats $inner
        if ($AnchorTop -ge 0) { Set-TelemetryCursor -left $AnchorLeft -top ($AnchorTop + 2) }
        Write-UiText $c.V -ForegroundColor Cyan -NoNewline
        Write-UiText $compactStats.PadRight($inner) -ForegroundColor White -NoNewline
        Write-UiText $c.V -ForegroundColor Cyan -NoNewline:$NoTrailingNewline

        $compactTime = Format-TelemetryText (" $timeValue") $inner
        if ($AnchorTop -ge 0) { Set-TelemetryCursor -left $AnchorLeft -top ($AnchorTop + 3) }
        Write-UiText $c.V -ForegroundColor Cyan -NoNewline
        Write-UiText $compactTime.PadRight($inner) -ForegroundColor DarkGray -NoNewline
        Write-UiText $c.V -ForegroundColor Cyan -NoNewline:$NoTrailingNewline
    }
    else {
        if ($AnchorTop -ge 0) { Set-TelemetryCursor -left 0 -top ($AnchorTop + 2) }
        Write-BoxKeyValue -label 'Baixado' -value $bytesValue -boxWidth $BoxWidth -valueColor White

        # Linha 3
        if ($AnchorTop -ge 0) { Set-TelemetryCursor -left 0 -top ($AnchorTop + 3) }
        Write-BoxKeyValue -label 'Velocidade' -value $speedValue -boxWidth $BoxWidth -valueColor Cyan

        # Linha 4
        if ($AnchorTop -ge 0) { Set-TelemetryCursor -left 0 -top ($AnchorTop + 4) }
        Write-BoxKeyValue -label 'Tempo' -value $timeValue -boxWidth $BoxWidth -valueColor White
    }
}

function Get-RemainingTimeStr ([DateTime]$lastPlayed, [bool]$isPinned) {
    if ($isPinned) {
        return '[FIXADO] EM CAMPANHA (NUNCA EXPIRA)'
    }
    if (-not $config.cleanup_enabled) {
        return 'RETENCAO DESATIVADA'
    }
    $expireTime = $lastPlayed.AddDays($retentionDays)
    $now = Get-Date
    $diff = $expireTime - $now

    if ($diff.TotalSeconds -le 0) {
        return 'Expirando na proxima limpeza'
    }

    $days = $diff.Days
    $hours = $diff.Hours
    $mins = $diff.Minutes

    if ($days -gt 0) {
        return "$days dia(s), $hours h e $mins min"
    }
    elseif ($hours -gt 0) {
        return "$hours h e $mins min"
    }
    else {
        return "$mins minuto(s)"
    }
}

function Sync-CloudSaves ([string]$gamePath) {
    if (-not $config.enable_cloud_save_sync -or -not $cloudSavesDir -or -not (Test-Path -LiteralPath $cloudSavesDir)) { return }
    Write-UiText "`n[Save Guardian] Verificando saves gerados durante a partida..." -ForegroundColor Cyan
    $gameBase = [System.IO.Path]::GetFileNameWithoutExtension($gamePath)
    $cleanGameBase = $gameBase -replace '\s*\([^\)]*\)', ''

    $localSaveSources = Get-CloudCartridgeLocalSaveDirectories -RetroArchPath $config.retroarch_path -LocalRomsPath $baseDir
    $raCfgPaths = @()
    if (-not [string]::IsNullOrWhiteSpace($config.retroarch_path)) {
        $raCfgCandidate = Join-Path ([System.IO.Path]::GetDirectoryName([System.IO.Path]::GetFullPath($config.retroarch_path))) 'retroarch.cfg'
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
                            Write-UiText "  [CONFLITO] Ambas as versoes preservadas: $($s.Name)" -ForegroundColor Yellow
                        }
                        elseif ($result.decision -ne 'noop') {
                            $syncedCount++
                            Write-UiText "  -> Save protegido (3-vias/$($result.decision)): $($s.Name)" -ForegroundColor Green
                        }
                    }
                    else {
                        $result = Copy-CloudCartridgeSaveSafely -SourcePath $s.FullName -DestinationPath $destFile -DestinationRoot $cloudSavesDir
                        if ($result.status -ne 'unchanged') {
                            $syncedCount++
                            Write-UiText "  -> Save sincronizado com versao protegida: $($s.Name)" -ForegroundColor Green
                        }
                    }
                }
                catch {
                    Write-UiText "  [AVISO] Save nao sincronizado ($($s.Name)): $($_.Exception.Message)" -ForegroundColor Yellow
                }
            }
        }
    }

    if ($syncedCount -gt 0) {
        Write-UiText "[Save Guardian] Sucesso: $syncedCount save(s) reconciliados e versionados na nuvem!" -ForegroundColor Green
    }
    if ($conflictCount -gt 0) {
        Write-UiText "[Save Guardian] Atencao: $conflictCount conflito(s) preservados sem sobrescrita. Rode 'CloudCartridge saves doctor'." -ForegroundColor Yellow
    }
}

function Check-And-PrefetchMultiDisc ([string]$gamePath) {
    $parentDir = Split-Path $gamePath -Parent
    $fileName = [System.IO.Path]::GetFileName($gamePath)

    if ($fileName -match '(.*)[\(\[]?(Disc|Disk|CD)\s*1[\)\]]?(.*)') {
        $prefix = $matches[1].Trim()
        $otherDiscs = Get-ChildItem -LiteralPath $parentDir -File -ErrorAction SilentlyContinue |
        Where-Object {
            $_.Name -ne $fileName -and
            $_.Name -match [regex]::Escape($prefix) -and
            $_.Name -match '(Disc|Disk|CD)\s*[2-9]'
        }

        if ($otherDiscs -and $otherDiscs.Count -gt 0) {
            $boxWidth = Get-TelemetryBoxWidth
            Write-UiText ''
            Write-BoxTop -title "MULTI-DISCO DETECTADO ($($otherDiscs.Count + 1) discos)" -boxWidth $boxWidth -borderColor Magenta -titleColor Yellow
            foreach ($d in $otherDiscs) {
                Write-BoxKeyValue -label 'Disco' -value ("$($d.Name) ($(Format-TelemetrySize $d.Length))") -boxWidth $boxWidth -valueColor Gray -borderColor Magenta
            }
            Write-BoxKeyValue -label 'Acao' -value 'Pre-baixando discos adicionais para evitar pausas na campanha...' -boxWidth $boxWidth -valueColor Cyan -borderColor Magenta
            Write-BoxBottom -boxWidth $boxWidth -borderColor Magenta

            foreach ($d in $otherDiscs) {
                Write-UiText "`n -> Pre-baixando: $($d.Name)..." -ForegroundColor Yellow
                & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -FilePath $d.FullName -PrefetchOnly
            }
        }
    }
}

function Draw-InstalledGamesPanel {
    param(
        [int]$BoxWidth = 88,
        [int]$MaxVisibleGames = 0
    )

    $retentionLabel = if ($config.cleanup_enabled) { "RETENCAO: $retentionDays DIAS" } else { 'RETENCAO: OFF' }
    Write-BoxTop -title "CACHE LOCAL & CONTAGEM REGRESSIVA ($retentionLabel)" -boxWidth $BoxWidth -borderColor DarkCyan -titleColor Yellow

    $reg = Get-RegistryData
    $cachedItems = New-Object System.Collections.Generic.List[object]
    $totalBytesCached = 0.0

    if ($reg.games) {
        $keys = @($reg.games.PSObject.Properties.Name)
        foreach ($k in $keys) {
            $item = $reg.games.$k
            if ($item.status -eq 'local_cached' -and (Test-Path -LiteralPath $k)) {
                $sizeMB = if ($item.size_mb) { [double]$item.size_mb } else { 0.0 }
                $totalBytesCached += ($sizeMB * 1MB)
                $dt = if ($item.last_played) { [DateTime]$item.last_played } else { Get-Date }
                $cachedItems.Add([PSCustomObject]@{
                        Title      = [string]$item.title
                        System     = [string]$item.system
                        SizeMB     = $sizeMB
                        LastPlayed = $dt
                        IsPinned   = [bool]$item.is_pinned
                    })
            }
        }
    }

    $installedCount = $cachedItems.Count
    $c = Get-TelemetryBoxChars
    $inner = $BoxWidth - 2

    if ($installedCount -eq 0) {
        $emptyMsg = Format-TelemetryText ' Nenhum jogo ocupando espaco local no momento. Biblioteca 100% na nuvem.' $inner
        Write-UiText $c.V -ForegroundColor DarkCyan -NoNewline
        Write-UiText $emptyMsg.PadRight($inner) -ForegroundColor Gray -NoNewline
        Write-UiText $c.V -ForegroundColor DarkCyan
    }
    else {
        $sorted = @($cachedItems | Sort-Object @{ Expression = { $_.IsPinned }; Descending = $true }, @{ Expression = { $_.LastPlayed }; Descending = $true })
        $displayList = if ($MaxVisibleGames -gt 0 -and $sorted.Count -gt $MaxVisibleGames) {
            @($sorted | Select-Object -First $MaxVisibleGames)
        }
        else {
            $sorted
        }

        foreach ($entry in $displayList) {
            $remStr = Get-RemainingTimeStr $entry.LastPlayed $entry.IsPinned
            $tag = if ($entry.IsPinned) { '[FIX]' } else { '     ' }
            $titleLine = " $tag [$($entry.System)] $($entry.Title) ($([math]::Round($entry.SizeMB, 1)) MB)"
            $titleLine = Format-TelemetryText $titleLine $inner
            Write-UiText $c.V -ForegroundColor DarkCyan -NoNewline
            Write-UiText $titleLine.PadRight($inner) -ForegroundColor White -NoNewline
            Write-UiText $c.V -ForegroundColor DarkCyan

            $metaText = if ($entry.IsPinned) {
                "       Jogado em $($entry.LastPlayed.ToString('dd/MM HH:mm')) | $remStr"
            }
            else {
                "       Jogado em $($entry.LastPlayed.ToString('dd/MM HH:mm')) | Expira em: $remStr"
            }
            $metaText = Format-TelemetryText $metaText $inner
            $metaColor = if ($entry.IsPinned) { [ConsoleColor]::Green } else { [ConsoleColor]::Yellow }
            Write-UiText $c.V -ForegroundColor DarkCyan -NoNewline
            Write-UiText $metaText.PadRight($inner) -ForegroundColor $metaColor -NoNewline
            Write-UiText $c.V -ForegroundColor DarkCyan
        }

        $hiddenCount = $installedCount - $displayList.Count
        if ($hiddenCount -gt 0) {
            $moreText = Format-TelemetryText " ... + $hiddenCount outro(s) jogo(s) em cache local (abra o Dashboard para ver todos)" $inner
            Write-UiText $c.V -ForegroundColor DarkCyan -NoNewline
            Write-UiText $moreText.PadRight($inner) -ForegroundColor DarkGray -NoNewline
            Write-UiText $c.V -ForegroundColor DarkCyan
        }

        Write-BoxDivider -boxWidth $BoxWidth -borderColor DarkCyan
        $summaryText = Format-TelemetryText (" Total em cache: {0} em {1} jogo(s) | [FIX] = nunca expira | Saves nunca sao apagados" -f (Format-TelemetrySize $totalBytesCached), $installedCount) $inner
        Write-UiText $c.V -ForegroundColor DarkCyan -NoNewline
        Write-UiText $summaryText.PadRight($inner) -ForegroundColor Green -NoNewline
        Write-UiText $c.V -ForegroundColor DarkCyan
    }

    Write-BoxBottom -boxWidth $BoxWidth -borderColor DarkCyan
}

$boxWidth = Get-TelemetryBoxWidth

if ($script:IsInteractive) {
    try { Clear-Host } catch {}
}

if ($DashboardOnly -or [string]::IsNullOrWhiteSpace($FilePath)) {
    Write-BoxTop -title 'CLOUDCARTRIDGE :: TELEMETRIA & CACHE' -boxWidth $boxWidth -borderColor Cyan -titleColor Yellow
    Write-BoxKeyValue -label 'Status' -value 'Standby / Monitorando requisicoes de jogos' -boxWidth $boxWidth -valueColor Gray
    Write-BoxBottom -boxWidth $boxWidth -borderColor Cyan
    Write-UiText ''
    Draw-InstalledGamesPanel -BoxWidth $boxWidth
    if ($script:IsInteractive) {
        Write-UiText "`nPressione qualquer tecla para fechar..." -ForegroundColor Gray
        [void][System.Console]::ReadKey($true)
    }
    exit 0
}

$fileItem = Get-Item -LiteralPath $FilePath
$fileName = $fileItem.Name
$shortTitle = Format-TelemetryText ([System.IO.Path]::GetFileNameWithoutExtension($FilePath)) 38
$totalBytes = [long]$fileItem.Length
$totalMB = [math]::Round($totalBytes / 1MB, 2)
$platform = Split-Path (Split-Path $FilePath -Parent) -Leaf
$downloadJournal = Join-Path $baseDir '.download_jobs.json'
$catalogId = Get-CloudCartridgeCatalogIdForPath -Path $FilePath
$jobPriority = if ($PrefetchOnly) { 'prefetch' } else { 'current' }
$registration = Register-CloudCartridgeDownloadJob -JournalPath $downloadJournal -ManagedRoot $baseDir -FilePath $FilePath -CatalogId $catalogId -Priority $jobPriority
$dedupNotice = ''
if ($registration.deduplicated) {
    $dedupNotice = "Job compartilhado ($($registration.job.job_id)); aguardando..."
}
$downloadJobId = $registration.job.job_id
$ownsDownloadJob = $false
while (-not $ownsDownloadJob) {
    $currentJob = @(Get-CloudCartridgeDownloadJobs -JournalPath $downloadJournal | Where-Object { $_.job_id -eq $downloadJobId } | Select-Object -First 1)
    if ($currentJob.Count -eq 0) { throw "Job de download desapareceu: $downloadJobId" }
    if ($currentJob[0].state -eq 'completed') {
        Write-UiText '[Fila] Download compartilhado concluido e validado.' -ForegroundColor Green
        exit 0
    }
    if ($currentJob[0].state -eq 'failed') {
        throw "Download compartilhado falhou: $($currentJob[0].error)"
    }
    $ownsDownloadJob = Enter-CloudCartridgeDownloadJob -JournalPath $downloadJournal -JobId $downloadJobId -MaxConcurrent ([int]$config.max_concurrent_downloads)
    if ($ownsDownloadJob) { break }
    Start-Sleep -Milliseconds 250
}
$resumeBytes = if ($currentJob[0].bytes_downloaded) { [long]$currentJob[0].bytes_downloaded } else { 0 }
if ($resumeBytes -lt 0 -or $resumeBytes -ge $totalBytes) { $resumeBytes = 0 }
$null = Set-CloudCartridgeDownloadJobState -JournalPath $downloadJournal -JobId $downloadJobId -State active -BytesDownloaded $resumeBytes -TotalBytes $totalBytes

# Desenho inicial do card com ancora dinamica (nunca usa numeros de linha fixos)
$modeLabel = if ($PrefetchOnly) {
    'Prefetch Multi-Disco (baixa prioridade)'
}
elseif ($AlwaysOnTop) {
    'Sobreposicao (no topo durante download) -> Cache Local'
}
else {
    'Streaming sob demanda -> Cache Local'
}
$originLabel = if ($dedupNotice) { "Google Drive (Nuvem) | $dedupNotice" } else { 'Google Drive (Nuvem)' }
$spinnerFrames = @('|', '/', '-', '\')
$spinnerIdx = 0
$progressAnchorTop = -1
$progressAnchorLeft = 0
$progressBoxWidth = $boxWidth
$footerAnchorTop = -1
$cursorWasVisible = $true
$logoLines = @()
$logoCols = 20
$logoRows = 10

if ($Popout -and (-not $NoLogo) -and $config.popout_show_console_logo -and $script:IsInteractive -and $script:UseColor -and (Get-Command 'Get-CloudCartridgeConsoleLogoAnsiLines' -ErrorAction SilentlyContinue)) {
    if (Enable-TelemetryVirtualTerminal) {
        $logoLines = @(Get-CloudCartridgeConsoleLogoAnsiLines -PlatformName $platform)
    }
}

$hasPopoutLogo = ($Popout -and $logoLines.Count -eq $logoRows)
if ($Popout -and $script:IsInteractive) {
    try {
        $targetW = if ($hasPopoutLogo) { 88 } else { 66 }
        $targetH = if ($hasPopoutLogo) { 11 } else { 9 }
        $maxW = $host.UI.RawUI.MaxWindowSize.Width
        $maxH = $host.UI.RawUI.MaxWindowSize.Height
        if ($maxW -gt 0) { $targetW = [math]::Min($targetW, $maxW) }
        if ($maxH -gt 0) { $targetH = [math]::Min($targetH, $maxH) }
        $curW = $host.UI.RawUI.WindowSize.Width
        $curH = $host.UI.RawUI.WindowSize.Height
        $bufW = [math]::Max($host.UI.RawUI.BufferSize.Width, $targetW)
        $bufH = [math]::Max($host.UI.RawUI.BufferSize.Height, $targetH)
        $host.UI.RawUI.BufferSize = New-Object System.Management.Automation.Host.Size($bufW, $bufH)
        $host.UI.RawUI.WindowSize = New-Object System.Management.Automation.Host.Size([math]::Min($curW, $targetW), [math]::Min($curH, $targetH))
        $host.UI.RawUI.BufferSize = New-Object System.Management.Automation.Host.Size($targetW, $targetH)
        $host.UI.RawUI.WindowSize = New-Object System.Management.Automation.Host.Size($targetW, $targetH)

        # Garantir que nenhuma linha jamais exceda a largura real obtida pela janela
        $actualW = $host.UI.RawUI.WindowSize.Width
        if ($hasPopoutLogo) {
            $progressAnchorLeft = $logoCols + 2
            $progressBoxWidth = [math]::Min(62, $actualW - $progressAnchorLeft - 2)
            if ($progressBoxWidth -lt 44) {
                $hasPopoutLogo = $false
                $progressAnchorLeft = 0
                $progressBoxWidth = [math]::Max(44, [math]::Min(64, $actualW - 2))
            }
        }
        else {
            $boxWidth = [math]::Max(44, [math]::Min(64, $actualW - 2))
            $progressBoxWidth = $boxWidth
        }
    }
    catch {
        $hasPopoutLogo = $false
        $progressAnchorLeft = 0
    }
}
elseif ($hasPopoutLogo) {
    $progressAnchorLeft = $logoCols + 2
    $progressBoxWidth = 62
}

if ($script:IsInteractive) {
    if ($Popout) {
        $dockCorner = if ($config.PSObject.Properties['popout_corner'] -and $config.popout_corner) { [string]$config.popout_corner } else { 'bottom-left' }
        Set-TelemetryWindowTopMost -Enable $true -DockCorner $dockCorner -FixedSize
    }
    elseif ($AlwaysOnTop) {
        Set-TelemetryWindowTopMost -Enable $true
    }
    try {
        $cursorWasVisible = [Console]::CursorVisible
        [Console]::CursorVisible = $false
    }
    catch {}
    try {
        Clear-Host
        $host.UI.RawUI.WindowTitle = "[  0.0%] $shortTitle - CloudCartridge"
    }
    catch {}
}

if ($hasPopoutLogo) {
    $c = Get-TelemetryBoxChars
    $rightInner = $progressBoxWidth - 2 # 60 colunas internas para telemetria

    # Linha 0: logo[0] sem borda a esquerda (card centralizado verticalmente nas linhas 1..8)
    [Console]::WriteLine(' ' + $logoLines[0] + ' ')

    # Linha 1: logo[1] + topo do card de telemetria
    $cleanTitle = ' CLOUDCARTRIDGE :: DOWNLOAD '
    $leftPad = [math]::Max(2, [int][math]::Floor(($rightInner - $cleanTitle.Length) / 2))
    $rightPad = [math]::Max(0, $rightInner - $leftPad - $cleanTitle.Length)
    [Console]::Write(' ' + $logoLines[1] + ' ')
    Write-UiText ($c.TL + ($c.H * $leftPad)) -ForegroundColor Cyan -NoNewline
    Write-UiText $cleanTitle -ForegroundColor Yellow -NoNewline
    Write-UiText (($c.H * $rightPad) + $c.TR) -ForegroundColor Cyan

    # Linha 2: logo[2] + titulo do jogo
    $compactHeader = Format-TelemetryText (" [$platform] $fileName") ($rightInner - 1)
    [Console]::Write(' ' + $logoLines[2] + ' ')
    Write-UiText $c.V -ForegroundColor Cyan -NoNewline
    Write-UiText $compactHeader.PadRight($rightInner) -ForegroundColor White -NoNewline
    Write-UiText $c.V -ForegroundColor Cyan

    # Linha 3: logo[3] + divisoria da telemetria
    [Console]::Write(' ' + $logoLines[3] + ' ')
    Write-UiText ($c.ML + ($c.H * $rightInner) + $c.MR) -ForegroundColor Cyan

    if ($script:IsInteractive) {
        try { $progressAnchorTop = [Console]::CursorTop } catch { $progressAnchorTop = -1 }
    }

    # Linhas 4..7: logo[4..7] fixo a esquerda + espaco da telemetria a direita
    for ($logoIdx = 4; $logoIdx -le 7; $logoIdx++) {
        [Console]::Write(' ' + $logoLines[$logoIdx] + ' ')
        Write-UiText ($c.V + (' ' * $rightInner) + $c.V) -ForegroundColor Cyan
    }

    # Linha 8: logo[8] + base do card de telemetria
    [Console]::Write(' ' + $logoLines[8] + ' ')
    Write-UiText ($c.BL + ($c.H * $rightInner) + $c.BR) -ForegroundColor Cyan

    # Linha 9: logo[9] sem borda a esquerda
    [Console]::WriteLine(' ' + $logoLines[9] + ' ')
}
elseif ($Popout) {
    $c = Get-TelemetryBoxChars
    $inner = $boxWidth - 2
    Write-BoxTop -title 'CLOUDCARTRIDGE :: DOWNLOAD' -boxWidth $boxWidth -borderColor Cyan -titleColor Yellow
    $compactHeader = Format-TelemetryText (" [$platform] $fileName") ($inner - 1)
    Write-UiText $c.V -ForegroundColor Cyan -NoNewline
    Write-UiText $compactHeader.PadRight($inner) -ForegroundColor White -NoNewline
    Write-UiText $c.V -ForegroundColor Cyan
    Write-BoxDivider -boxWidth $boxWidth -borderColor Cyan
    if ($script:IsInteractive) {
        try { $progressAnchorTop = [Console]::CursorTop } catch { $progressAnchorTop = -1 }
    }
}
else {
    Write-BoxTop -title 'CLOUDCARTRIDGE :: DOWNLOAD EM TEMPO REAL' -boxWidth $boxWidth -borderColor Cyan -titleColor Yellow
    Write-BoxKeyValue -label 'Modo' -value $modeLabel -boxWidth $boxWidth -valueColor Cyan
    Write-BoxKeyValue -label 'Plataforma' -value $platform -boxWidth $boxWidth -valueColor White
    Write-BoxKeyValue -label 'Arquivo' -value $fileName -boxWidth $boxWidth -valueColor White
    Write-BoxKeyValue -label 'Tamanho' -value (Format-TelemetrySize $totalBytes) -boxWidth $boxWidth -valueColor White
    Write-BoxKeyValue -label 'Origem' -value $originLabel -boxWidth $boxWidth -valueColor Cyan
    Write-BoxDivider -boxWidth $boxWidth -borderColor Cyan
    if ($script:IsInteractive) {
        try { $progressAnchorTop = [Console]::CursorTop } catch { $progressAnchorTop = -1 }
    }
}

$initialPercent = if ($totalBytes -gt 0) { [math]::Min(100.0, [math]::Round(($resumeBytes / $totalBytes) * 100.0, 1)) } else { 0.0 }
Render-DownloadProgressBlock `
    -AnchorTop $progressAnchorTop `
    -AnchorLeft $progressAnchorLeft `
    -BoxWidth $progressBoxWidth `
    -Percent $initialPercent `
    -BytesRead $resumeBytes `
    -TotalBytes $totalBytes `
    -InstantSpeedMBs 0 `
    -AverageSpeedMBs 0 `
    -ElapsedSec 0 `
    -EtaSec -1 `
    -PhaseText (Get-UiLabel 'dl_connecting' 'Iniciando conexao de streaming...') `
    -SpinnerChar $spinnerFrames[0] `
    -BarColor Green `
    -PhaseColor Yellow `
    -NoTrailingNewline:$hasPopoutLogo

if (-not $hasPopoutLogo) {
    Write-BoxBottom -boxWidth $boxWidth -borderColor Cyan
}
elseif ($script:IsInteractive -and $progressAnchorTop -ge 0) {
    Set-TelemetryCursor -left 0 -top ($progressAnchorTop + 5)
}

if (-not $Popout) {
    Write-UiText ''
    # Limitar linhas do painel de cache durante o download para nunca rolar o terminal
    # e desalinhar a ancora da barra de progresso.
    $maxVisibleCacheItems = 3
    if ($script:IsInteractive) {
        try {
            $availableRows = $host.UI.RawUI.WindowSize.Height - [Console]::CursorTop - 9
            if ($availableRows -ge 4) {
                $maxVisibleCacheItems = [math]::Min(6, [int][math]::Floor($availableRows / 2))
            }
            else {
                $maxVisibleCacheItems = 1
            }
        }
        catch {}
    }
    Draw-InstalledGamesPanel -BoxWidth $boxWidth -MaxVisibleGames $maxVisibleCacheItems
}

if ($script:IsInteractive) {
    try { $footerAnchorTop = [Console]::CursorTop } catch { $footerAnchorTop = -1 }
}

$buffer = New-Object byte[] (4 * 1024 * 1024)
$stream = $null
$stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
$readTotal = $resumeBytes
$lastUpdate = [DateTime]::MinValue
$lastTickBytes = $resumeBytes
$lastTickSec = 0.0
$smoothedSpeedMBs = 0.0

try {
    $stream = [System.IO.File]::OpenRead($FilePath)
    if ($resumeBytes -gt 0) {
        $null = $stream.Seek($resumeBytes, [System.IO.SeekOrigin]::Begin)
    }

    while ($readTotal -lt $totalBytes) {
        $bytesRead = $stream.Read($buffer, 0, $buffer.Length)
        if ($bytesRead -eq 0) { break }
        $readTotal += $bytesRead

        $now = [DateTime]::Now
        if (($now - $lastUpdate).TotalMilliseconds -ge 100 -or $readTotal -ge $totalBytes) {
            $lastUpdate = $now
            $percent = if ($totalBytes -gt 0) { [math]::Min(100.0, [math]::Round(($readTotal / $totalBytes) * 100.0, 1)) } else { 100.0 }
            $elapsedSec = $stopwatch.Elapsed.TotalSeconds
            $avgSpeedMBs = if ($elapsedSec -gt 0.01) { (($readTotal - $resumeBytes) / 1MB) / $elapsedSec } else { 0.0 }

            $deltaSec = $elapsedSec - $lastTickSec
            $deltaBytes = $readTotal - $lastTickBytes
            if ($deltaSec -gt 0.05) {
                $instMBs = ($deltaBytes / 1MB) / $deltaSec
                $smoothedSpeedMBs = if ($smoothedSpeedMBs -le 0.0) { $instMBs } else { ($smoothedSpeedMBs * 0.65) + ($instMBs * 0.35) }
                $lastTickSec = $elapsedSec
                $lastTickBytes = $readTotal
            }
            $effectiveSpeed = if ($smoothedSpeedMBs -gt 0.05) { $smoothedSpeedMBs } else { $avgSpeedMBs }
            $remainingMB = [math]::Max(0.0, ($totalBytes - $readTotal) / 1MB)
            $etaSec = if ($effectiveSpeed -gt 0.01 -and $remainingMB -gt 0) { $remainingMB / $effectiveSpeed } elseif ($readTotal -ge $totalBytes) { 0.0 } else { -1.0 }

            $spinnerIdx = ($spinnerIdx + 1) % $spinnerFrames.Count
            $phaseLabel = if ($readTotal -ge $totalBytes) { Get-UiLabel 'dl_done_transfer' 'Transferencia concluida' } else { Get-UiLabel 'dl_transferring' 'Transferindo arquivo...' }

            if ($script:IsInteractive -and $progressAnchorTop -ge 0) {
                try {
                    $host.UI.RawUI.WindowTitle = ("[{0,5:N1}%] {1} - CloudCartridge" -f $percent, $shortTitle)
                }
                catch {}
                Render-DownloadProgressBlock `
                    -AnchorTop $progressAnchorTop `
                    -AnchorLeft $progressAnchorLeft `
                    -BoxWidth $progressBoxWidth `
                    -Percent $percent `
                    -BytesRead $readTotal `
                    -TotalBytes $totalBytes `
                    -InstantSpeedMBs $effectiveSpeed `
                    -AverageSpeedMBs $avgSpeedMBs `
                    -ElapsedSec $elapsedSec `
                    -EtaSec $etaSec `
                    -PhaseText $phaseLabel `
                    -SpinnerChar $spinnerFrames[$spinnerIdx] `
                    -BarColor Green `
                    -PhaseColor Yellow `
                    -NoTrailingNewline:$hasPopoutLogo
            }

            $null = Set-CloudCartridgeDownloadJobState -JournalPath $downloadJournal -JobId $downloadJobId -State active -BytesDownloaded $readTotal -TotalBytes $totalBytes
        }
    }

    # Fase de verificacao SHA-256 (feedback visual claro para arquivos grandes)
    $finalElapsed = $stopwatch.Elapsed.TotalSeconds
    $finalAvgSpeed = if ($finalElapsed -gt 0.01) { (($readTotal - $resumeBytes) / 1MB) / $finalElapsed } else { 0.0 }
    if ($script:IsInteractive -and $progressAnchorTop -ge 0) {
        try {
            $host.UI.RawUI.WindowTitle = "[SHA256] $shortTitle - CloudCartridge"
        }
        catch {}
        Render-DownloadProgressBlock `
            -AnchorTop $progressAnchorTop `
            -AnchorLeft $progressAnchorLeft `
            -BoxWidth $progressBoxWidth `
            -Percent 100.0 `
            -BytesRead $totalBytes `
            -TotalBytes $totalBytes `
            -InstantSpeedMBs $finalAvgSpeed `
            -AverageSpeedMBs $finalAvgSpeed `
            -ElapsedSec $finalElapsed `
            -EtaSec 0 `
            -PhaseText (Get-UiLabel 'dl_validating' 'Validando integridade (SHA-256)...') `
            -SpinnerChar '*' `
            -BarColor Cyan `
            -PhaseColor Cyan `
            -NoTrailingNewline:$hasPopoutLogo
    }
}
catch {
    $null = Set-CloudCartridgeDownloadJobState -JournalPath $downloadJournal -JobId $downloadJobId -State failed -BytesDownloaded $readTotal -TotalBytes $totalBytes -ErrorMessage $_.Exception.Message
    if ($script:IsInteractive -and $footerAnchorTop -ge 0) {
        Set-TelemetryCursor -left 0 -top $footerAnchorTop
    }
    throw
}
finally {
    if ($stream) { $stream.Close(); $stream.Dispose() }
    $stopwatch.Stop()
    if ($script:IsInteractive) {
        if ($AlwaysOnTop -or $Popout) {
            Set-TelemetryWindowTopMost -Enable $false
        }
        try { [Console]::CursorVisible = $cursorWasVisible } catch {}
    }
}

$contentSha256 = (Get-FileHash -LiteralPath $FilePath -Algorithm SHA256).Hash.ToLowerInvariant()

$reg = Get-RegistryData
if (-not $reg.PSObject.Properties['games']) {
    $reg | Add-Member -MemberType NoteProperty -Name 'games' -Value ([PSCustomObject]@{})
}
elseif ($null -eq $reg.games) {
    $reg.games = [PSCustomObject]@{}
}
$cleanPath = $FilePath.Replace('/', '\')
$existingPinned = $false
if ($reg.games.PSObject.Properties[$cleanPath] -and $reg.games.$cleanPath.is_pinned) {
    $existingPinned = [bool]$reg.games.$cleanPath.is_pinned
}

$entry = [PSCustomObject]@{
    title       = [System.IO.Path]::GetFileNameWithoutExtension($FilePath)
    system      = $platform
    last_played = (Get-Date).ToString('o')
    size_mb     = $totalMB
    status      = 'local_cached'
    is_pinned   = $existingPinned
    sha256      = $contentSha256
}
if ($reg.games.PSObject.Properties[$cleanPath]) {
    $reg.games.$cleanPath = $entry
}
else {
    $reg.games | Add-Member -MemberType NoteProperty -Name $cleanPath -Value $entry
}
Save-RegistryData $reg
$null = Set-CloudCartridgeDownloadJobState -JournalPath $downloadJournal -JobId $downloadJobId -State completed -BytesDownloaded $readTotal -TotalBytes $totalBytes -ContentSha256 $contentSha256

$doneElapsed = $stopwatch.Elapsed.TotalSeconds
$doneAvgSpeed = if ($doneElapsed -gt 0.01) { (($readTotal - $resumeBytes) / 1MB) / $doneElapsed } else { 0.0 }
if ($script:IsInteractive -and $progressAnchorTop -ge 0) {
    try {
        $host.UI.RawUI.WindowTitle = "[PRONTO] $shortTitle - CloudCartridge"
    }
    catch {}
    Render-DownloadProgressBlock `
        -AnchorTop $progressAnchorTop `
        -AnchorLeft $progressAnchorLeft `
        -BoxWidth $progressBoxWidth `
        -Percent 100.0 `
        -BytesRead $totalBytes `
        -TotalBytes $totalBytes `
        -InstantSpeedMBs $doneAvgSpeed `
        -AverageSpeedMBs $doneAvgSpeed `
        -ElapsedSec $doneElapsed `
        -EtaSec 0 `
        -PhaseText (Get-UiLabel 'dl_verified' 'Concluido e verificado (SHA-256 OK)') `
        -SpinnerChar 'OK' `
        -BarColor Green `
        -PhaseColor Green `
        -NoTrailingNewline:$hasPopoutLogo
}

if ($script:IsInteractive -and $footerAnchorTop -ge 0) {
    Set-TelemetryCursor -left 0 -top $footerAnchorTop
}
Write-UiText ("`n [STATUS] DOWNLOAD 100% CONCLUIDO EM {0}! O jogo esta pronto." -f (Format-TelemetryDuration $doneElapsed)) -ForegroundColor Green
if (-not $NoWaitAfter) {
    Start-Sleep -Seconds 1
}

if ($config.enable_multi_disc_prefetch -and -not $PrefetchOnly) {
    Check-And-PrefetchMultiDisc $FilePath
}

if ($PrefetchOnly -or $NoWaitAfter) {
    exit 0
}

if ($LaunchAfter) {
    Write-UiText "`n Inicializando emulador agora..." -ForegroundColor Yellow
    Start-Sleep -Milliseconds 600

    $standaloneFile = Join-Path $scriptDir 'standalone_emulators.json'
    if (Test-Path -LiteralPath $standaloneFile) {
        try {
            $standaloneMapping = Get-Content -LiteralPath $standaloneFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($standaloneMapping.PSObject.Properties[$platform]) {
                $emu = $standaloneMapping.$platform
                if (Test-Path -LiteralPath $emu.Executable) {
                    $argsFormatted = $emu.Arguments.Replace('{ROM}', $FilePath)
                    Start-Process -FilePath $emu.Executable -ArgumentList $argsFormatted -Wait
                    Sync-CloudSaves $FilePath
                    Write-UiText "`n[Telemetria] Partida finalizada! Retencao ativa por $retentionDays dias." -ForegroundColor Green
                    Start-Sleep -Seconds 2
                    exit 0
                }
            }
        }
        catch {}
    }

    $coreMappingFile = Join-Path $scriptDir 'core_mapping.json'
    $retroArchExe = $config.retroarch_path
    $coreMapping = @{}
    if (Test-Path -LiteralPath $coreMappingFile) {
        $coreMapping = Get-Content -LiteralPath $coreMappingFile -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    $coreInfo = if ($coreMapping.PSObject.Properties[$platform]) { $coreMapping.$platform } else { $null }

    if ($coreInfo -and (Test-Path -LiteralPath $coreInfo.CorePath) -and (Test-Path -LiteralPath $retroArchExe)) {
        Start-Process -FilePath $retroArchExe -ArgumentList '-L', "`"$($coreInfo.CorePath)`"", "`"$FilePath`"" -Wait
    }
    else {
        Start-Process -FilePath $FilePath -Wait
    }

    Sync-CloudSaves $FilePath
    Write-UiText "`n[Telemetria] Partida finalizada! Retencao ativa por $retentionDays dias." -ForegroundColor Green
    Start-Sleep -Seconds 2
}
if (-not $LaunchAfter) {
    if ($Popout) {
        # No modo popout, aguarda 2s mostrando [OK] 100% e fecha ou minimiza conforme preferencia
        Start-Sleep -Seconds 2
        if ($config.PSObject.Properties['popout_close_on_complete'] -and [bool]$config.popout_close_on_complete) {
            exit 0
        }
        Minimize-TelemetryWindow
    }
    else {
        # Modo Companheiro Ativo: Janela permanece aberta durante a partida
        Write-UiText ''
        Write-BoxTop -title 'HUD COMPANHEIRO ATIVO' -boxWidth $boxWidth -borderColor DarkCyan -titleColor Cyan
        Write-BoxKeyValue -label 'Estado' -value 'Jogo em execucao no emulador (janela acompanha a partida)' -boxWidth $boxWidth -valueColor White -borderColor DarkCyan
        Write-BoxKeyValue -label 'Saves' -value 'Sincronizacao automatica para a nuvem ao encerrar o jogo' -boxWidth $boxWidth -valueColor Yellow -borderColor DarkCyan
        Write-BoxBottom -boxWidth $boxWidth -borderColor DarkCyan
    }

    $allEmuProcs = @('retroarch', 'pcsx2-qt', 'Dolphin', 'Cemu', 'rpcs3', 'citra-qt', 'duckstation-qt-x64-ReleaseLTCG')
    while ($true) {
        $activeEmu = Get-Process -Name $allEmuProcs -ErrorAction SilentlyContinue
        if (-not $activeEmu) {
            break
        }
        Start-Sleep -Seconds 2
    }

    Sync-CloudSaves $FilePath
    Write-UiText "`n[Telemetria] Partida finalizada! Saves sincronizados e retencao renovada por $retentionDays dias." -ForegroundColor Green
    Write-UiText 'Esta janela fechara em 5 segundos...' -ForegroundColor DarkGray
    Start-Sleep -Seconds 5
}
