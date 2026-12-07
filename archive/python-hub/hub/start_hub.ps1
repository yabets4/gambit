# Start the Gambit hub on this PC.
#   .\start_hub.ps1        only this PC can connect
#   .\start_hub.ps1 -Lan   paired phones/laptops can connect too
param([switch]$Lan)
Set-Location $PSScriptRoot
if ($Lan) { .\.venv\Scripts\python.exe run_hub.py --lan } else { .\.venv\Scripts\python.exe run_hub.py }
