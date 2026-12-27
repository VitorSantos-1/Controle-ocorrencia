# ==============================================================================
#  instalar-servidor-cpd.ps1
#  Configura ESTE PC/Notebook como o novo SERVIDOR do CPD (MySQL porta 3306),
#  instala o Formulario CPD neste PC e gera os novos atalhos/instaladores das
#  lojas ja vinculados ao IP deste novo servidor.
# ==============================================================================
param(
    [string]$IpServidor = "",
    [switch]$ModoSilencioso,
    [string]$UserDesktopB64 = "",
    [string]$UserStartupB64 = "",
    [string]$UserLocalAppB64 = ""
)

$ErrorActionPreference = "Continue"

function Decode-B64([string]$s, [string]$fallback) {
    if ([string]::IsNullOrWhiteSpace($s)) { return $fallback }
    try { return [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($s)) } catch { return $fallback }
}
function Encode-B64([string]$s) {
    return [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($s))
}

$UserDesktop  = Decode-B64 $UserDesktopB64  ([Environment]::GetFolderPath("Desktop"))
$UserStartup  = Decode-B64 $UserStartupB64  ([Environment]::GetFolderPath("Startup"))
$UserLocalApp = Decode-B64 $UserLocalAppB64 $env:LOCALAPPDATA

# 1. Auto-elevacao para Administrador
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "Solicitando permissao de Administrador para configurar Firewall (3306) e MySQL..." -ForegroundColor Yellow
    $argList = @(
        "-NoProfile", "-ExecutionPolicy", "Bypass",
        "-File", "`"$PSCommandPath`"",
        "-UserDesktopB64", (Encode-B64 $UserDesktop),
        "-UserStartupB64", (Encode-B64 $UserStartup),
        "-UserLocalAppB64", (Encode-B64 $UserLocalApp)
    )
    if ($IpServidor) { $argList += @("-IpServidor", $IpServidor) }
    if ($ModoSilencioso) { $argList += "-ModoSilencioso" }
    Start-Process -FilePath "powershell.exe" -ArgumentList $argList -Verb RunAs
    exit
}

$DeployDir = $PSScriptRoot
$ProjRoot  = Split-Path -Parent $DeployDir
Set-Location -LiteralPath $ProjRoot

Write-Host ""
Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host "   INSTALADOR DE SERVIDOR - FORMULARIO CPD (MYSQL REDE PORTA 3306)" -ForegroundColor Cyan
Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host "Pasta do projeto: $ProjRoot"
Write-Host ""

# 2. Detectar IP da Rede Local (LAN)
function Get-BestLanIP {
    try {
        $configs = Get-NetIPConfiguration -ErrorAction SilentlyContinue | Where-Object {
            $_.NetAdapter.Status -eq "Up" -and
            $_.IPv4DefaultGateway -ne $null -and
            $_.InterfaceAlias -notmatch "WSL|Hyper-V|vEthernet|VirtualBox|VMware|Docker|Loopback|Bluetooth"
        }
        foreach ($c in $configs) {
            foreach ($ipObj in $c.IPv4Address) {
                $ip = $ipObj.IPAddress
                if ($ip -and $ip -notmatch "^127\." -and $ip -notmatch "^169\.254\.") { return $ip }
            }
        }
    } catch {}
    try {
        $udp = New-Object System.Net.Sockets.UdpClient("8.8.8.8", 53)
        $ip = $udp.Client.LocalEndPoint.Address.IPAddressToString
        $udp.Close()
        if ($ip -and $ip -ne "127.0.0.1") { return $ip }
    } catch {}
    try {
        $ips = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object {
            $_.IPAddress -notmatch "^(127\.|169\.254\.)" -and $_.InterfaceAlias -notmatch "WSL|Hyper-V|vEthernet|Loopback"
        }
        if ($ips) { return $ips[0].IPAddress }
    } catch {}
    return "127.0.0.1"
}

$ipDetectado = Get-BestLanIP
if ([string]::IsNullOrWhiteSpace($IpServidor)) {
    if ($ModoSilencioso) {
        $IpServidor = $ipDetectado
    } else {
        Write-Host "IP da rede detectado neste PC/Notebook: " -NoNewline
        Write-Host $ipDetectado -ForegroundColor Green
        $digitado = Read-Host "Pressione ENTER para usar [$ipDetectado] ou digite outro IP fixo"
        if ([string]::IsNullOrWhiteSpace($digitado)) {
            $IpServidor = $ipDetectado
        } else {
            $IpServidor = $digitado.Trim() -replace "^https?://", "" -replace ":\d+.*$", ""
        }
    }
}
Write-Host "[OK] Novo Servidor MySQL do CPD definido: $IpServidor`:3306" -ForegroundColor Green
Write-Host ""

function Refresh-EnvPath {
    $m = [Environment]::GetEnvironmentVariable("Path", "Machine")
    $u = [Environment]::GetEnvironmentVariable("Path", "User")
    $env:Path = "$m;$u"
}

# 3. Garantir Python 3
function Find-PythonExe {
    $candidates = @(
        "C:\Anaconda3\python.exe",
        "$UserLocalApp\Programs\Python\Python312\python.exe",
        "$UserLocalApp\Programs\Python\Python311\python.exe",
        "$UserLocalApp\Programs\Python\Python313\python.exe",
        "C:\Python312\python.exe",
        "C:\Python311\python.exe",
        "C:\Program Files\Python312\python.exe",
        "C:\Program Files\Python311\python.exe"
    )
    foreach ($p in $candidates) {
        if ($p -and (Test-Path -LiteralPath $p)) { return $p }
    }
    $cmds = Get-Command python.exe -All -ErrorAction SilentlyContinue
    foreach ($c in $cmds) {
        if ($c.Source -and $c.Source -notmatch "WindowsApps" -and (Test-Path -LiteralPath $c.Source)) {
            return $c.Source
        }
    }
    return $null
}

Write-Host "[1/6] Verificando Python 3 e dependencias..." -ForegroundColor Cyan
$pyExe = Find-PythonExe
if (-not $pyExe) {
    Write-Host "  Python nao encontrado neste PC. Instalando Python 3.12 via winget..." -ForegroundColor Yellow
    winget install -e --id Python.Python.3.12 --scope machine --accept-package-agreements --accept-source-agreements --silent
    Refresh-EnvPath
    $pyExe = Find-PythonExe
}
if (-not $pyExe) {
    Write-Host "  [ERRO] Python nao localizado." -ForegroundColor Red
    if (-not $ModoSilencioso) { Read-Host "Pressione ENTER para sair" }
    exit 1
}
$cpdDeps = @("fastapi", "uvicorn", "pydantic", "passlib", "bcrypt", "python-jose", "mysql-connector-python", "pywebview", "pythonnet")
& $pyExe -m pip install --quiet --disable-pip-version-check @cpdDeps
Write-Host "  [OK] Python e pacotes prontos." -ForegroundColor Green

# WebView2 Runtime
$wv2 = Test-Path "HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}"
if (-not $wv2) { $wv2 = Test-Path "HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}" }
if (-not $wv2) {
    winget install -e --id Microsoft.EdgeWebView2Runtime --accept-package-agreements --accept-source-agreements --silent | Out-Null
}

# 4. Garantir MySQL Server escutando na rede (0.0.0.0:3306) e no boot
function Find-MySqlBin {
    $dirs = @(
        "C:\Program Files\MySQL\MySQL Server 8.4\bin",
        "C:\Program Files\MySQL\MySQL Server 8.0\bin",
        "C:\Program Files\MySQL\MySQL Server 8.3\bin",
        "C:\Program Files\MySQL\MySQL Server 8.2\bin",
        "C:\Program Files\MariaDB*\bin",
        "C:\xampp\mysql\bin"
    )
    foreach ($d in $dirs) {
        $resolved = Get-Item -Path $d -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -First 1
        if ($resolved -and (Test-Path (Join-Path $resolved.FullName "mysql.exe"))) {
            return $resolved.FullName
        }
    }
    $c = Get-Command mysql.exe -ErrorAction SilentlyContinue
    if ($c -and (Test-Path $c.Source)) { return (Split-Path -Parent $c.Source) }
    return $null
}

Write-Host "[2/6] Verificando MySQL Server (acesso em rede porta 3306)..." -ForegroundColor Cyan
$mysqlBin = Find-MySqlBin
if (-not $mysqlBin) {
    Write-Host "  MySQL nao encontrado neste PC. Instalando MySQL Server via winget..." -ForegroundColor Yellow
    winget install -e --id Oracle.MySQL --accept-package-agreements --accept-source-agreements --silent
    Refresh-EnvPath
    $mysqlBin = Find-MySqlBin
}

if ($mysqlBin) {
    $machinePath = [Environment]::GetEnvironmentVariable("Path", "Machine")
    if ($machinePath -notlike "*$mysqlBin*") {
        [Environment]::SetEnvironmentVariable("Path", "$machinePath;$mysqlBin", "Machine")
        Refresh-EnvPath
    }
    $svc = Get-Service | Where-Object { $_.Name -match "^(MySQL|MariaDB)" } | Select-Object -First 1
    if (-not $svc) {
        $mysqldExe = Join-Path $mysqlBin "mysqld.exe"
        $mysqlBase = Split-Path -Parent $mysqlBin
        $dataDir   = Join-Path $mysqlBase "data"
        $myIni     = Join-Path $mysqlBase "my.ini"
        if (-not (Test-Path $myIni)) {
            $baseSlash = $mysqlBase -replace "\\", "/"
            $dataSlash = $dataDir   -replace "\\", "/"
            $iniLines = @(
                "[mysqld]",
                "basedir=`"$baseSlash`"",
                "datadir=`"$dataSlash`"",
                "port=3306",
                "bind-address=0.0.0.0",
                "character-set-server=utf8mb4",
                "collation-server=utf8mb4_unicode_ci",
                "max_allowed_packet=256M"
            )
            [System.IO.File]::WriteAllLines($myIni, $iniLines, [System.Text.Encoding]::ASCII)
        }
        if ((Test-Path $mysqldExe) -and -not (Test-Path $dataDir)) {
            Write-Host "  Inicializando banco MySQL neste PC..." -ForegroundColor Yellow
            & $mysqldExe --defaults-file="$myIni" --initialize-insecure | Out-Null
        }
        if (Test-Path $mysqldExe) {
            & $mysqldExe --install MySQL84 --defaults-file="$myIni" | Out-Null
            $svc = Get-Service -Name "MySQL84" -ErrorAction SilentlyContinue
        }
    }
    if ($svc) {
        Set-Service -Name $svc.Name -StartupType Automatic -ErrorAction SilentlyContinue
        if ($svc.Status -ne "Running") {
            Start-Service -Name $svc.Name -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 3
        }
        Write-Host "  [OK] Servico $($svc.Name) ativo na porta 3306." -ForegroundColor Green
    }
}

# 5. Criar banco 'cpd_trabalho', liberar usuario de rede ('root'@'%') e restaurar backup
Write-Host "[3/6] Configurando banco 'cpd_trabalho' e permissoes das lojas..." -ForegroundColor Cyan

# Atualiza config.json do projeto para o novo IP
$cfgObj = @{
    version  = "3.1.0"
    host     = $IpServidor
    port     = 3306
    user     = "root"
    password = ""
    database = "cpd_trabalho"
}
$cfgJsonText = ($cfgObj | ConvertTo-Json -Depth 3) + "`r`n"
[System.IO.File]::WriteAllText((Join-Path $ProjRoot "config.json"), $cfgJsonText, [System.Text.Encoding]::UTF8)

if ($mysqlBin) {
    $mysqlExe = Join-Path $mysqlBin "mysql.exe"
    $sqlNet = "CREATE DATABASE IF NOT EXISTS cpd_trabalho CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci; " +
              "CREATE USER IF NOT EXISTS 'root'@'%' IDENTIFIED BY ''; " +
              "GRANT ALL PRIVILEGES ON *.* TO 'root'@'%' WITH GRANT OPTION; " +
              "FLUSH PRIVILEGES;"
    & $mysqlExe -u root --default-character-set=utf8mb4 -e $sqlNet 2>$null

    $tableCount = (& $mysqlExe -u root -N -s -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='cpd_trabalho';" 2>$null)
    $factCount = "0"
    if ([int]$tableCount -gt 0) {
        $factCount = (& $mysqlExe -u root -N -s -e "SELECT COUNT(*) FROM cpd_trabalho.fact_recebimento;" 2>$null)
    }

    $backupDir = Join-Path $ProjRoot "backups"
    New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
    $latestBackup = Get-ChildItem -LiteralPath $backupDir -Filter "*.sql" -ErrorAction SilentlyContinue |
        Where-Object { $_.Length -gt 200 } |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1

    if ($latestBackup -and ([string]::IsNullOrWhiteSpace($factCount) -or [int]$factCount -eq 0)) {
        Write-Host "  Importando backup encontrado: $($latestBackup.Name)..." -ForegroundColor Yellow
        $cmdImport = "`"$mysqlExe`" -u root --default-character-set=utf8mb4 cpd_trabalho < `"$($latestBackup.FullName)`""
        cmd.exe /c $cmdImport
        Write-Host "  [OK] Dados do backup importados para 'cpd_trabalho'." -ForegroundColor Green
    } elseif ($latestBackup) {
        Write-Host "  Banco 'cpd_trabalho' ja possui registros ($factCount recebimentos). Backup mantido em backups\." -ForegroundColor Gray
    }
}

# Inicializa/migra tabelas do CPD (usando localhost temporariamente caso firewall ainda esteja sendo aplicado)
Push-Location -LiteralPath $ProjRoot
& $pyExe -c "import cpd_mysql; cpd_mysql.MYSQL_CONFIG['host']='127.0.0.1'; cpd_mysql.MYSQL_INIT_CONFIG['host']='127.0.0.1'; cpd_mysql.init_mysql()"
Pop-Location
Write-Host "  [OK] Banco 'cpd_trabalho' e acesso em rede prontos." -ForegroundColor Green

# 6. Liberar porta 3306 (MySQL CPD) no Firewall do Windows
Write-Host "[4/6] Liberando porta TCP 3306 no Firewall do Windows..." -ForegroundColor Cyan
Remove-NetFirewallRule -DisplayName "CPD MySQL 3306" -ErrorAction SilentlyContinue
New-NetFirewallRule -DisplayName "CPD MySQL 3306" -Direction Inbound -LocalPort 3306 -Protocol TCP -Action Allow -Profile Any | Out-Null
Write-Host "  [OK] Porta 3306 liberada para as estacoes do CPD." -ForegroundColor Green

# 7. Garantir Formulario_CPD.exe, instalar neste PC Servidor e criar atalho na Area de Trabalho
Write-Host "[5/6] Instalando Formulario CPD neste PC e criando atalho na Area de Trabalho..." -ForegroundColor Cyan
$cpdExeSrc = Join-Path $ProjRoot "Formulario_CPD.exe"
if (-not (Test-Path -LiteralPath $cpdExeSrc)) {
    # Se estiver rodando a partir de nfe-recebimento-cpd e o .exe estiver no irmao Cpd_form_project, reaproveita
    $siblingExe = Join-Path (Split-Path -Parent $ProjRoot) "Cpd_form_project\Formulario_CPD.exe"
    if (Test-Path -LiteralPath $siblingExe) {
        Copy-Item -LiteralPath $siblingExe -Destination $cpdExeSrc -Force
    } else {
        Write-Host "  Compilando Formulario_CPD.exe (PyInstaller)..." -ForegroundColor Yellow
        & $pyExe -m pip install --quiet pyinstaller
        Push-Location -LiteralPath $ProjRoot
        & $pyExe build_desktop.py
        Pop-Location
        $builtDist = Join-Path $ProjRoot "dist\Formulario_CPD.exe"
        if (Test-Path -LiteralPath $builtDist) {
            Copy-Item -LiteralPath $builtDist -Destination $cpdExeSrc -Force
        }
    }
}

$iconSrc = Join-Path $ProjRoot "app_icon.ico"
$appLocalDir = Join-Path $UserLocalApp "Programs\Formulario_CPD"
New-Item -ItemType Directory -Force -Path $appLocalDir | Out-Null

if (Test-Path -LiteralPath $cpdExeSrc) {
    Copy-Item -LiteralPath $cpdExeSrc -Destination (Join-Path $appLocalDir "Formulario_CPD.exe") -Force
}
if (Test-Path -LiteralPath $iconSrc) {
    Copy-Item -LiteralPath $iconSrc -Destination (Join-Path $appLocalDir "app_icon.ico") -Force
}
[System.IO.File]::WriteAllText((Join-Path $appLocalDir "config.json"), $cfgJsonText, [System.Text.Encoding]::UTF8)

$ws = New-Object -ComObject WScript.Shell
$deskCpdLnk = Join-Path $UserDesktop "Formulario CPD Recebimentos.lnk"
$dLnk = $ws.CreateShortcut($deskCpdLnk)
$dLnk.TargetPath       = Join-Path $appLocalDir "Formulario_CPD.exe"
$dLnk.Arguments        = ""
$dLnk.WorkingDirectory = $appLocalDir
if (Test-Path (Join-Path $appLocalDir "app_icon.ico")) {
    $dLnk.IconLocation = "$(Join-Path $appLocalDir 'app_icon.ico'),0"
}
$dLnk.Description = "Formulario CPD Recebimentos"
$dLnk.Save()
Write-Host "  [OK] Formulario CPD instalado e atalho criado na Area de Trabalho." -ForegroundColor Green

# 8. Gerar TODOS os novos atalhos / instaladores das Lojas vinculados a $IpServidor
Write-Host "[6/6] Gerando atalhos e instalador das Lojas/CPD vinculados a $IpServidor..." -ForegroundColor Cyan

# 8.1 Se Inno Setup (ISCC.exe) existir neste PC, recompila Formulario_CPD_Setup_v3.1.exe com o novo config.json
$isccCandidates = @(
    "C:\Program Files\Inno Setup 7\ISCC.exe",
    "C:\Program Files (x86)\Inno Setup 6\ISCC.exe",
    "C:\Program Files\Inno Setup 6\ISCC.exe",
    "$UserLocalApp\Programs\Inno Setup 7\ISCC.exe"
)
$isccExe = $isccCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
$issCpd  = Join-Path $ProjRoot "installer_cpd.iss"
if ($isccExe -and (Test-Path $issCpd) -and (Test-Path $cpdExeSrc)) {
    Write-Host "  Recompilando instalador Formulario_CPD_Setup_v3.1.exe com novo IP..." -ForegroundColor Yellow
    Push-Location -LiteralPath $ProjRoot
    & $isccExe /Q $issCpd
    Pop-Location
}

$outClientesDir = Join-Path $ProjRoot "Atalhos_Clientes_Novo_Servidor"
New-Item -ItemType Directory -Force -Path $outClientesDir | Out-Null

# 8.2 Gera "Atualizar Atalho e Servidor CPD.bat" (1 arquivo unico leve para PCs que JA tem o CPD instalado,
#     e que tambem instala do zero se estiver junto do Formulario_CPD.exe na mesma pasta!)
$icoBytes = if (Test-Path $iconSrc) { [System.IO.File]::ReadAllBytes($iconSrc) } else { [byte[]]@() }
$icoB64   = [Convert]::ToBase64String($icoBytes)

$cpdUpdaterBat = @(
    "@echo off",
    "title Instalar ou Atualizar Atalho CPD ($IpServidor)",
    "powershell -NoProfile -ExecutionPolicy Bypass -Command `"`$m=[char]35+'CPDINSTALL'+[char]35; `$f=Get-Content -LiteralPath '%~f0' -Raw; `$here='%~dp0'; Invoke-Expression (`$f.Substring(`$f.IndexOf(`$m)+`$m.Length))`"",
    "echo.",
    "pause",
    "exit /b",
    "#CPDINSTALL#",
    "`$ErrorActionPreference='SilentlyContinue'",
    "`$ip='$IpServidor'",
    "`$b64='$icoB64'",
    "`$appDir=Join-Path `$env:LOCALAPPDATA 'Programs\Formulario_CPD'",
    "New-Item -ItemType Directory -Force -Path `$appDir | Out-Null",
    "`$exeDst=Join-Path `$appDir 'Formulario_CPD.exe'",
    "`$icoDst=Join-Path `$appDir 'app_icon.ico'",
    "`$exeSrc=Join-Path `$here 'Formulario_CPD.exe'",
    "if (Test-Path `$exeSrc) {",
    "  Stop-Process -Name 'Formulario_CPD' -Force -ErrorAction SilentlyContinue",
    "  Start-Sleep -Milliseconds 500",
    "  Copy-Item -LiteralPath `$exeSrc -Destination `$exeDst -Force",
    "}",
    "`$setupSrc=Join-Path `$here 'Formulario_CPD_Setup_v3.1.exe'",
    "if ((-not (Test-Path `$exeDst)) -and (Test-Path `$setupSrc)) {",
    "  Start-Process -FilePath `$setupSrc -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART' -Wait",
    "}",
    "if (`$b64.Length -gt 0) { try { [IO.File]::WriteAllBytes(`$icoDst,[Convert]::FromBase64String(`$b64)) } catch {} }",
    "`$cfg='{""version"":""3.1.0"",""host"":""'+`$ip+'"",""port"":3306,""user"":""root"",""password"":"""",""database"":""cpd_trabalho""}'",
    "[IO.File]::WriteAllText((Join-Path `$appDir 'config.json'), `$cfg, [Text.Encoding]::UTF8)",
    "if (Test-Path `$exeDst) {",
    "  `$desk=[Environment]::GetFolderPath('Desktop')",
    "  `$lnkPath=Join-Path `$desk 'Formulario CPD Recebimentos.lnk'",
    "  `$ws=New-Object -ComObject WScript.Shell",
    "  `$lnk=`$ws.CreateShortcut(`$lnkPath)",
    "  `$lnk.TargetPath=`$exeDst",
    "  `$lnk.Arguments=''",
    "  `$lnk.WorkingDirectory=`$appDir",
    "  if (Test-Path `$icoDst) { `$lnk.IconLocation=`"`$icoDst,0`" }",
    "  `$lnk.Description='Formulario CPD Recebimentos'",
    "  `$lnk.Save()",
    "  Write-Host ''",
    "  Write-Host '==========================================================' -ForegroundColor Green",
    "  Write-Host '  [OK] Formulario CPD e Atalho vinculados ao novo servidor!' -ForegroundColor Green",
    "  Write-Host '==========================================================' -ForegroundColor Green",
    "  Write-Host ('  Servidor MySQL: {0}:3306' -f `$ip)",
    "  Write-Host ('  Atalho criado : {0}' -f `$lnkPath)",
    "} else {",
    "  Write-Host '[AVISO] Formulario_CPD.exe ainda nao esta instalado neste PC.' -ForegroundColor Yellow",
    "  Write-Host '        Coloque Formulario_CPD.exe ou Formulario_CPD_Setup_v3.1.exe junto deste .bat e rode novamente.' -ForegroundColor Yellow",
    "}"
)

$outCpdBat = Join-Path $outClientesDir "Instalar ou Atualizar Atalho CPD.bat"
[System.IO.File]::WriteAllLines($outCpdBat, $cpdUpdaterBat, [System.Text.Encoding]::ASCII)
[System.IO.File]::WriteAllLines((Join-Path $DeployDir "Instalar ou Atualizar Atalho CPD.bat"), $cpdUpdaterBat, [System.Text.Encoding]::ASCII)

if (Test-Path $cpdExeSrc) {
    Copy-Item -LiteralPath $cpdExeSrc -Destination (Join-Path $outClientesDir "Formulario_CPD.exe") -Force
}
$setupCpdExe = Join-Path $ProjRoot "dist_installer\Formulario_CPD_Setup_v3.1.exe"
if (Test-Path $setupCpdExe) {
    Copy-Item -LiteralPath $setupCpdExe -Destination (Join-Path $outClientesDir "Formulario_CPD_Setup_v3.1.exe") -Force
}
[System.IO.File]::WriteAllText((Join-Path $outClientesDir "config.json"), $cfgJsonText, [System.Text.Encoding]::UTF8)

$resumoTxt = @(
    "================================================================",
    "  FORMULARIO CPD - ATALHOS VINCULADOS AO NOVO SERVIDOR",
    "  Servidor MySQL configurado: $IpServidor (porta 3306)",
    "================================================================",
    "",
    "COMO ATUALIZAR OU INSTALAR NOS PCS DAS LOJAS (CPD):",
    "",
    "1) SE O PC DA LOJA JA TEM O FORMULARIO CPD INSTALADO:",
    "   Envie APENAS o arquivo 'Instalar ou Atualizar Atalho CPD.bat'",
    "   e de 2 cliques nele. Ele troca o IP no config.json para",
    "   $IpServidor na hora e atualiza o atalho da Area de Trabalho!",
    "",
    "2) SE FOR UM PC NOVO (SEM O CPD INSTALADO):",
    "   Copie esta pasta inteira (ou 'Instalar ou Atualizar Atalho CPD.bat'",
    "   junto de 'Formulario_CPD.exe') e de 2 cliques no .bat!",
    "================================================================"
)
[System.IO.File]::WriteAllLines((Join-Path $outClientesDir "LEIA-ME-NOVO-SERVIDOR.txt"), $resumoTxt, [System.Text.Encoding]::ASCII)

Write-Host ""
Write-Host "======================================================================" -ForegroundColor Green
Write-Host "  [SUCESSO] SERVIDOR CPD CONFIGURADO NESTE PC!" -ForegroundColor Green
Write-Host "======================================================================" -ForegroundColor Green
Write-Host "  MySQL em rede ativo : $IpServidor`:3306 (banco cpd_trabalho)"
Write-Host "  Atalho deste PC     : $deskCpdLnk"
Write-Host "  Atalhos das Lojas   : $outClientesDir\Instalar ou Atualizar Atalho CPD.bat"
Write-Host "======================================================================" -ForegroundColor Green

if (-not $ModoSilencioso) {
    Write-Host ""
    Read-Host "Pressione ENTER para concluir"
}
