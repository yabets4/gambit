# Start the chess trainer hub on this PC.
#   .\start_hub.ps1             phone/laptop can connect too (after pairing in the app)
#   .\start_hub.ps1 -LocalOnly  only this PC can connect
param([switch]$LocalOnly)
Set-Location $PSScriptRoot
if ($LocalOnly) { .\.venv\Scripts\python.exe run_hub.py } else { .\.venv\Scripts\python.exe run_hub.py --lan }
