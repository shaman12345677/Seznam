# Self-update helper for Seznam (Windows).
# Usage: aktualizace.ps1 -Zdroj <extractDir> -Cil <installDir> -Pid <processId>

param(
    [Parameter(Mandatory = $true)][string]$Zdroj,
    [Parameter(Mandatory = $true)][string]$Cil,
    [int]$AppPid = 0
)

$ErrorActionPreference = 'Stop'
$logDir = Join-Path $env:LOCALAPPDATA 'Seznam'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$logFile = Join-Path $logDir 'aktualizace.log'

function Write-Log([string]$msg) {
    $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg
    Add-Content -Path $logFile -Value $line
    Write-Host $line
}

Write-Log "Start aktualizace: zdroj=$Zdroj cil=$Cil pid=$AppPid"

if (-not (Test-Path -LiteralPath $Zdroj)) {
    Write-Log "ERROR: zdroj neexistuje"
    exit 1
}

if ($AppPid -gt 0) {
    try {
        $proc = Get-Process -Id $AppPid -ErrorAction SilentlyContinue
        if ($null -ne $proc) {
            Write-Log "Čekám na ukončení PID $AppPid"
            $proc.WaitForExit(60000) | Out-Null
            if (-not $proc.HasExited) {
                Stop-Process -Id $AppPid -Force -ErrorAction SilentlyContinue
                Start-Sleep -Seconds 1
            }
        }
    } catch {
        Write-Log "WARN: čekání na proces: $_"
    }
}

# Kill any remaining Seznam.exe holding files in install dir
Get-Process -Name 'Seznam' -ErrorAction SilentlyContinue | ForEach-Object {
    try {
        if ($_.Path -and $_.Path.StartsWith($Cil, [System.StringComparison]::OrdinalIgnoreCase)) {
            Write-Log "Ukončuji $($_.Id)"
            Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
        }
    } catch {}
}
Start-Sleep -Seconds 1

New-Item -ItemType Directory -Force -Path $Cil | Out-Null

$retries = 8
for ($i = 1; $i -le $retries; $i++) {
    try {
        Write-Log "Kopíruji ($i/$retries)…"
        Copy-Item -Path (Join-Path $Zdroj '*') -Destination $Cil -Recurse -Force
        break
    } catch {
        Write-Log "WARN: copy selhalo: $_"
        if ($i -eq $retries) {
            Write-Log 'ERROR: copy selhalo natrvalo'
            exit 1
        }
        Start-Sleep -Seconds 2
    }
}

$exe = Join-Path $Cil 'Seznam.exe'
if (-not (Test-Path -LiteralPath $exe)) {
    Write-Log "ERROR: chybí $exe"
    exit 1
}

Write-Log "Spouštím $exe"
try {
    Start-Process -FilePath $exe -WorkingDirectory $Cil
} catch {
    Write-Log "ERROR: Start-Process selhal: $_"
    exit 1
}
Write-Log 'Hotovo'
exit 0
