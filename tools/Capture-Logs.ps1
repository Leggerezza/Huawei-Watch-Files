# Capture-Logs.ps1 - stream the watch's log to a file, waiting for the device.
#
# The watch reconnects on a new hdc port every time Wi-Fi comes back, so this
# keeps trying and starts recording as soon as one answers.
#
#   powershell -ExecutionPolicy Bypass -File .\tools\Capture-Logs.ps1 -Target 192.168.137.95:42121
param(
    [Parameter(Mandatory = $true)][string]$Target,
    [string]$Out = "$PSScriptRoot\..\out\watch-log.txt"
)

$hdc = 'D:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe'
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Out) | Out-Null

while ($true) {
    $state = (& $hdc list targets -v 2>&1 | Select-String ([regex]::Escape($Target)))
    if (-not ($state -match 'Connected')) {
        & $hdc tconn $Target 2>&1 | Out-Null
        Start-Sleep -Seconds 10
        continue
    }
    "=== capture started $(Get-Date -Format 'HH:mm:ss') on $Target ===" | Add-Content -LiteralPath $Out
    # hilog streams until the device drops; the loop reconnects and resumes.
    & $hdc -t $Target shell "hilog" 2>&1 |
        ForEach-Object { $_ } |
        Add-Content -LiteralPath $Out
    "=== device dropped $(Get-Date -Format 'HH:mm:ss') ===" | Add-Content -LiteralPath $Out
    Start-Sleep -Seconds 5
}
