# Start the hub (hidden, if not already running), then the Gambit desktop app.
$hubUp = $false
try { $hubUp = (Invoke-RestMethod http://127.0.0.1:8765/api/ping -TimeoutSec 2).app -eq 'gambit-hub' } catch {}
if (-not $hubUp) {
    Start-Process -FilePath "$PSScriptRoot\hub\.venv\Scripts\python.exe" -ArgumentList "run_hub.py --lan" `
        -WorkingDirectory "$PSScriptRoot\hub" -WindowStyle Hidden
    # Wait up to 60 s for the hub to answer; the app opens only after that.
    foreach ($i in 1..120) {
        Start-Sleep -Milliseconds 500
        try { if ((Invoke-RestMethod http://127.0.0.1:8765/api/ping -TimeoutSec 1).app -eq 'gambit-hub') { break } } catch {}
    }
}
Start-Process "$PSScriptRoot\app\build\windows\x64\runner\Release\chess_trainer.exe"
