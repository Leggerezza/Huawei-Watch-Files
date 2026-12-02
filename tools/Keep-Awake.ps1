# Keep-Awake.ps1 - keep the watch out of standby while we work on it.
#
# The watch is not the one that can prevent its own sleep: changing the system
# screen-off timeout needs ohos.permission.MANAGE_SETTINGS, which only system
# apps get, and window.setWindowKeepScreenOn only holds while our window is
# visible. So the timeout is re-applied from the host over hdc instead.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File .\Keep-Awake.ps1 -Target 192.168.137.95:38059
#   powershell ... -Once          # single pass, no loop
param(
    [Parameter(Mandatory = $true)][string]$Target,
    [int]$Minutes = 20,
    [int]$EverySeconds = 900,
    [switch]$Once
)

$hdc = 'D:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe'
$timeoutMs = $Minutes * 60 * 1000

function Invoke-KeepAwake {
    $connected = (& $hdc list targets -v 2>&1) -match [regex]::Escape($Target) -and
                 ((& $hdc list targets -v 2>&1) -match 'Connected')
    if (-not $connected) {
        & $hdc tconn $Target 2>&1 | Out-Null
        Start-Sleep -Seconds 2
    }
    & $hdc -t $Target shell "power-shell wakeup" 2>&1 | Out-Null
    & $hdc -t $Target shell "power-shell timeout -o $timeoutMs" 2>&1 | Out-Null
    $state = (& $hdc -t $Target shell "power-shell timeout -o $timeoutMs" 2>&1) -join ' '
    "$(Get-Date -Format 'HH:mm:ss')  $Target  -> $state"
}

if ($Once) {
    Invoke-KeepAwake
    return
}

while ($true) {
    Invoke-KeepAwake
    Start-Sleep -Seconds $EverySeconds
}
