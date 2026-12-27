# ==============================================================================
#  exportar-backup-cpd.ps1
#  Exporta o banco MySQL 'cpd_trabalho' deste PC para backups\
# ==============================================================================
param([switch]$ModoSilencioso)

$DeployDir = $PSScriptRoot
$ProjRoot  = Split-Path -Parent $DeployDir
$BackupDir = Join-Path $ProjRoot "backups"
New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null

function Find-MySqlDump {
    $dirs = @(
        "C:\Program Files\MySQL\MySQL Server 8.4\bin\mysqldump.exe",
        "C:\Program Files\MySQL\MySQL Server 8.0\bin\mysqldump.exe",
        "C:\Program Files\MySQL\MySQL Server 8.3\bin\mysqldump.exe",
        "C:\xampp\mysql\bin\mysqldump.exe"
    )
    foreach ($p in $dirs) { if (Test-Path -LiteralPath $p) { return $p } }
    $c = Get-Command mysqldump.exe -ErrorAction SilentlyContinue
    if ($c -and (Test-Path $c.Source)) { return $c.Source }
    return $null
}

$dumpExe = Find-MySqlDump
if (-not $dumpExe) {
    Write-Host "[ERRO] mysqldump.exe nao encontrado neste PC." -ForegroundColor Red
    if (-not $ModoSilencioso) { Read-Host "Pressione ENTER para sair" }
    exit 1
}

$stamp   = Get-Date -Format "yyyyMMdd_HHmmss"
$outFile = Join-Path $BackupDir "cpd_trabalho_backup_$stamp.sql"

Write-Host "Exportando banco 'cpd_trabalho' para $outFile ..." -ForegroundColor Cyan
$cmd = "`"$dumpExe`" -u root --default-character-set=utf8mb4 --single-transaction --routines --triggers cpd_trabalho > `"$outFile`""
cmd.exe /c $cmd

if ((Test-Path -LiteralPath $outFile) -and ((Get-Item -LiteralPath $outFile).Length -gt 200)) {
    $kb = [math]::Round(((Get-Item -LiteralPath $outFile).Length / 1KB), 1)
    Write-Host "[OK] Backup CPD salvo com sucesso ($kb KB)!" -ForegroundColor Green
    Write-Host "     Arquivo: $outFile"
} else {
    if (Test-Path -LiteralPath $outFile) { Remove-Item -LiteralPath $outFile -Force -ErrorAction SilentlyContinue }
    Write-Host "[AVISO] O banco 'cpd_trabalho' nao existe ou nao retornou dados." -ForegroundColor Yellow
}

if (-not $ModoSilencioso) {
    Write-Host ""
    Read-Host "Pressione ENTER para fechar"
}
