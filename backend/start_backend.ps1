# Start English Day Backend locally on Windows (without Docker)
# Starts PostgreSQL 17, FastAPI API (0.0.0.0:8000), and AI Worker.
$ErrorActionPreference = "Stop"
$runtimeDir = "$env:LOCALAPPDATA\english_day_runtime"
$pgBin = "$runtimeDir\pgsql\bin"
$pgData = "$runtimeDir\pgdata"
$pgLog = "$runtimeDir\pg.log"
$backendDir = $PSScriptRoot

$env:Path = "$env:USERPROFILE\.local\bin;$runtimeDir\bin;$pgBin;$env:Path"

# 1. Start PostgreSQL if not already accepting connections
& "$pgBin\pg_isready.exe" -h 127.0.0.1 -p 5432 | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Host "Starting PostgreSQL 17..."
    & "$pgBin\pg_ctl.exe" -D $pgData -l $pgLog -o "-h 127.0.0.1 -p 5432" start
} else {
    Write-Host "PostgreSQL 17 is already running."
}

# 2. Run pending migrations & seed
Push-Location $backendDir
uv run alembic upgrade head
uv run python -m app.modules.catalog.seed
Pop-Location

# 3. Start AI Worker in a new window and FastAPI in current window
Write-Host "Starting AI Worker in a separate window..."
Start-Process powershell -ArgumentList "-NoExit", "-Command", "`$env:Path='$env:Path'; cd '$backendDir'; uv run python -m app.worker"

Write-Host "Starting FastAPI API on http://0.0.0.0:8000 (Swagger: http://localhost:8000/docs)..."
Push-Location $backendDir
uv run python scripts/run_api.py
Pop-Location
