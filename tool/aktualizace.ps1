# Self-update helper for Seznam (Windows).
# Usage: aktualizace.ps1 -Zdroj <extractDir> -Cil <installDir> -AppPid <processId>

param(
    [Parameter(Mandatory = $true)][string]$Zdroj,
    [Parameter(Mandatory = $true)][string]$Cil,
    [int]$AppPid = 0
)

$ErrorActionPreference = 'Continue'
$logDir = Join-Path $env:LOCALAPPDATA 'Seznam'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$logFile = Join-Path $logDir 'aktualizace.log'

function Write-Log([string]$msg) {
    $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg
    try { Add-Content -Path $logFile -Value $line -ErrorAction SilentlyContinue } catch {}
    try { Write-Host $line } catch {}
}

Write-Log "Start aktualizace: zdroj=$Zdroj cil=$Cil pid=$AppPid elevated=$([bool]([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))"

if (-not (Test-Path -LiteralPath $Zdroj)) {
    Write-Log "ERROR: zdroj neexistuje: $Zdroj"
    exit 1
}

if ($AppPid -gt 0) {
    try {
        $proc = Get-Process -Id $AppPid -ErrorAction SilentlyContinue
        if ($null -ne $proc) {
            Write-Log "Cekam na ukonceni PID $AppPid"
            $null = $proc.WaitForExit(90000)
            if (-not $proc.HasExited) {
                Stop-Process -Id $AppPid -Force -ErrorAction SilentlyContinue
                Start-Sleep -Seconds 2
            }
        }
    } catch {
        Write-Log "WARN: cekani na proces: $_"
    }
}

Get-Process -Name 'Seznam' -ErrorAction SilentlyContinue | ForEach-Object {
    try {
        if ($_.Path -and $_.Path.StartsWith($Cil, [System.StringComparison]::OrdinalIgnoreCase)) {
            Write-Log "Ukoncuji $($_.Id)"
            Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
        }
    } catch {}
}
Start-Sleep -Seconds 2

function Test-DirWritable([string]$path) {
    try {
        if (-not (Test-Path -LiteralPath $path)) {
            New-Item -ItemType Directory -Force -Path $path | Out-Null
        }
        $probe = Join-Path $path ('.seznam-write-' + [guid]::NewGuid().ToString('N'))
        [IO.File]::WriteAllText($probe, 'ok')
        Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
        return $true
    } catch {
        return $false
    }
}

if (-not (Test-DirWritable $Cil)) {
    Write-Log "WARN: cil neni zapisovatelny (Program Files?) — zkousim elevaci"
    $self = $MyInvocation.MyCommand.Path
    $arg = "-NoProfile -ExecutionPolicy Bypass -File `"$self`" -Zdroj `"$Zdroj`" -Cil `"$Cil`" -AppPid 0"
    try {
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $arg -Wait
        Write-Log 'Elevovany updater skoncil'
        exit 0
    } catch {
        Write-Log "ERROR: elevace selhala: $_"
        exit 1
    }
}

New-Item -ItemType Directory -Force -Path $Cil | Out-Null

$copied = $false
$retries = 10
for ($i = 1; $i -le $retries; $i++) {
    Write-Log "Kopiruji ($i/$retries)…"
    try {
        # robocopy: 0–7 = success with optional extras
        $null = & robocopy $Zdroj $Cil /E /R:2 /W:1 /NFL /NDL /NJH /NJS /NP
        $rc = $LASTEXITCODE
        if ($rc -le 7) {
            $copied = $true
            Write-Log "robocopy OK (code $rc)"
            break
        }
        Write-Log "WARN: robocopy code $rc"
    } catch {
        Write-Log "WARN: robocopy vyjimka: $_"
    }
    try {
        Copy-Item -Path (Join-Path $Zdroj '*') -Destination $Cil -Recurse -Force -ErrorAction Stop
        $copied = $true
        Write-Log 'Copy-Item OK'
        break
    } catch {
        Write-Log "WARN: Copy-Item selhalo: $_"
    }
    Start-Sleep -Seconds 2
}

if (-not $copied) {
    Write-Log 'ERROR: copy selhalo natrvalo'
    exit 1
}

$exe = Join-Path $Cil 'Seznam.exe'
if (-not (Test-Path -LiteralPath $exe)) {
    Write-Log "ERROR: chybi $exe"
    exit 1
}

Write-Log "Spoustim $exe"
try {
    Start-Process -FilePath $exe -WorkingDirectory $Cil
    Write-Log 'Hotovo'
    exit 0
} catch {
    Write-Log "ERROR: Start-Process selhal: $_"
    exit 1
}
