# Start the Gambit desktop app from a source checkout. The app starts its own hub (and stops it
# when it closes), so this only finds the built exe.
#   flutter build windows   (in app/) first, if the exe is missing.
$exe = Get-ChildItem -Path "$PSScriptRoot\app\build\windows" -Recurse -Filter chess_trainer.exe -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match '\\Release\\' } | Select-Object -First 1
if (-not $exe) {
    Write-Host "Gambit is not built yet. Run: cd app; flutter build windows"
    exit 1
}
$env:GAMBIT_HUB_DIR = "$PSScriptRoot\hub"
Start-Process $exe.FullName
