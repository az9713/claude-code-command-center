# AI Command Center — Local Development Server
# Run this to serve the microapps at http://localhost:8080
# Usage: .\start.ps1
# Usage with custom port: .\start.ps1 -Port 3000

param([int]$Port = 8080)

$dir = $PSScriptRoot

Write-Host ""
Write-Host "  ╔═══════════════════════════════════════════╗" -ForegroundColor DarkCyan
Write-Host "  ║       AI Command Center                   ║" -ForegroundColor Cyan
Write-Host "  ║       http://localhost:$Port                 ║" -ForegroundColor Cyan
Write-Host "  ╚═══════════════════════════════════════════╝" -ForegroundColor DarkCyan
Write-Host ""
Write-Host "  Press Ctrl+C to stop the server" -ForegroundColor Gray
Write-Host ""

# Try Python 3 first
$python = $null
foreach ($cmd in @("python", "python3", "py")) {
    try {
        $ver = & $cmd --version 2>&1
        if ($ver -match "Python 3") {
            $python = $cmd
            break
        }
    } catch {}
}

if ($null -ne $python) {
    Write-Host "  Using $python" -ForegroundColor Green
    Push-Location $dir
    & $python -m http.server $Port
    Pop-Location
} else {
    Write-Host "  Python 3 not found. Trying npx serve..." -ForegroundColor Yellow
    try {
        npx serve -l $Port $dir
    } catch {
        Write-Host ""
        Write-Host "  ERROR: Could not start server." -ForegroundColor Red
        Write-Host "  Please install Python 3 (python.org) or Node.js (nodejs.org)" -ForegroundColor Red
        Write-Host ""
        exit 1
    }
}
