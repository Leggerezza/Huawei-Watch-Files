# Build a test HAP under the probe identity.
#
# The Huawei debug certificate for io.github.leggerezza.files expired on
# 2026-12-08, but the probe project's certificate is valid until 2026-12-16. This
# temporarily rewrites the bundle name and signing config so features can still be
# installed and checked on the watch, then restores both files.
#
# The result is a SEPARATE app (io.github.leggerezza.Files.probe): it does not
# touch the user's installed app or its data.
param(
    [string]$DevEcoHome = 'D:\Program Files\Huawei\DevEco Studio',
    [switch]$KeepPatched
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$appJson = Join-Path $root 'AppScope\app.json5'
$buildJson = Join-Path $root 'build-profile.json5'
$appBackup = "$appJson.bak"
$buildBackup = "$buildJson.bak"

Copy-Item $appJson $appBackup -Force
Copy-Item $buildJson $buildBackup -Force

try {
    $app = Get-Content $appJson -Raw
    $app = $app -replace '"bundleName"\s*:\s*"[^"]+"', '"bundleName": "io.github.leggerezza.Files.probe"'
    Set-Content $appJson -Value $app -Encoding UTF8

    $cfg = Get-Content (Join-Path 'C:\Users\Lenovo\DevEcoStudioProjects\Files_Probe' 'build-profile.json5') -Raw
    $m = [regex]::Match($cfg, '(?s)"signingConfigs"\s*:\s*(\[.*?\}\s*\])')
    $probeSign = $m.Groups[1].Value
    $mine = Get-Content $buildJson -Raw
    $mine = [regex]::Replace($mine, '(?s)"signingConfigs"\s*:\s*\[.*?\}\s*\]', "`"signingConfigs`": $probeSign", 1)
    $mine = $mine -replace '"versionCode"\s*:\s*\d+', '"versionCode": 2000000'
    Set-Content $buildJson -Value $mine -Encoding UTF8

    $env:DEVECO_SDK_HOME = Join-Path $DevEcoHome 'sdk'
    $env:JAVA_HOME = Join-Path $DevEcoHome 'jbr'
    $sdk = Join-Path $env:DEVECO_SDK_HOME 'default'
    $env:Path = "$DevEcoHome\tools\node;$DevEcoHome\tools\ohpm\bin;$sdk\hms\toolchains\lib;$env:JAVA_HOME\bin;$env:Path"
    Push-Location $root
    try {
        & "$DevEcoHome\tools\node\node.exe" "$DevEcoHome\tools\hvigor\bin\hvigorw.js" `
            --no-daemon --mode module -p product=default -p module=entry@default `
            -p buildMode=debug -p requiredDeviceType=wearable assembleHap
        if ($LASTEXITCODE -ne 0) { throw "hvigor exited $LASTEXITCODE" }
    } finally {
        Pop-Location
    }
    $hap = Get-ChildItem (Join-Path $root 'entry\build\default\outputs') -Recurse -Filter '*-signed.hap' |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    Write-Output "PROBE HAP: $($hap.FullName) ($([math]::Round($hap.Length/1KB,1)) KB)"
} finally {
    if (-not $KeepPatched) {
        Move-Item $appBackup $appJson -Force
        Move-Item $buildBackup $buildJson -Force
    }
}
