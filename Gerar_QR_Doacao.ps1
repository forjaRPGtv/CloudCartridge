# ==============================================================================
# Gerar_QR_Doacao.ps1 - Gerador local de QR Code de doacao (PNG)
# Uso: .\Gerar_QR_Doacao.ps1 -Payload "https://seu-link-ou-pix" -Apply
# ==============================================================================

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Payload,
    [string]$OutputPath = '',
    [string]$Label = 'Apoie o CloudCartridge',
    [switch]$Apply
)

$ErrorActionPreference = 'Stop'
$scriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $OutputPath = Join-Path $scriptDir 'docs\assets\doacao-qr.png'
}
$OutputPath = [System.IO.Path]::GetFullPath($OutputPath)

if ([string]::IsNullOrWhiteSpace($Payload)) {
    throw 'Informe -Payload com o link de doacao ou codigo Pix copia-e-cola.'
}

$plan = [PSCustomObject][ordered]@{
    applied        = $false
    dry_run        = (-not $Apply)
    payload_length = $Payload.Length
    label          = $Label
    output_path    = $OutputPath
}

if (-not $Apply) {
    $plan | ConvertTo-Json -Depth 3
    exit 0
}

$outDir = Split-Path -Parent $OutputPath
if (-not (Test-Path -LiteralPath $outDir)) {
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
}

# Tenta gerador local via Python (qrcode ou segno) sem enviar dados pela rede
$pyExe = (Get-Command 'python' -ErrorAction SilentlyContinue)
if ($pyExe) {
    $pyCode = @'
import sys
payload, out_path = sys.argv[1], sys.argv[2]
try:
    import qrcode
    img = qrcode.make(payload)
    img.save(out_path)
    sys.exit(0)
except ImportError:
    pass
try:
    import segno
    qr = segno.make(payload)
    qr.save(out_path, scale=8, border=4)
    sys.exit(0)
except ImportError:
    sys.exit(2)
'@
    & $pyExe.Source -c $pyCode $Payload $OutputPath
    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $OutputPath -PathType Leaf)) {
        $plan.applied = $true
        $plan | ConvertTo-Json -Depth 3
        exit 0
    }
}

throw 'Para gerar o PNG offline, instale "qrcode" ou "segno" no Python (ex.: pip install qrcode[pil]) ou informe uma imagem PNG ja gerada do seu banco/LivePix.'
