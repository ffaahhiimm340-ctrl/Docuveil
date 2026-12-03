# Starts the Docuveil relay on this computer, for phones on the same Wi-Fi.
# The relay only stores keyed tags, never documents. Stop it with Ctrl+C.
#   powershell -ExecutionPolicy Bypass -File scripts\start-relay.ps1
$ErrorActionPreference = 'Stop'
$server = Join-Path (Split-Path $PSScriptRoot -Parent) 'server'
$python = Join-Path $server '.venv\Scripts\python.exe'
if (-not (Test-Path $python)) {
    Write-Host 'First run: setting up the relay (Python 3.12)...'
    py -3.12 -m venv (Join-Path $server '.venv')
    & $python -m pip install -q -r (Join-Path $server 'requirements.txt')
}
$env:DATABASE_URL = 'sqlite:///' + ((Join-Path $server 'relay.db') -replace '\\', '/')
$ips = Get-NetIPAddress -AddressFamily IPv4 |
    Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
    ForEach-Object IPAddress
Write-Host ''
Write-Host 'Docuveil relay starting. In the Windows app: Devices and sync > Use this computer as the relay.'
foreach ($ip in $ips) { Write-Host "  Relay address: http://${ip}:8765" }
Write-Host 'If Windows asks whether Python may use the network, allow it on private networks.'
Write-Host ''
Set-Location $server
& $python -m uvicorn app.main:app --host 0.0.0.0 --port 8765
