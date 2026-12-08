# Runs the logic tests that do not need a device.
#
# PlaybackQueue and LrcParse import nothing from @kit, so the exact source files
# the watch compiles can run under Node's type stripping (Node 22+; DevEco ships
# Node 24). The .ets files are copied verbatim to out/logic/*.ts because Node
# resolves extensions by name.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$node = 'D:\Program Files\Huawei\DevEco Studio\tools\node\node.exe'
if (-not (Test-Path $node)) {
    $node = 'node'
}
$out = Join-Path $root 'out\logic'
New-Item -ItemType Directory -Force -Path $out | Out-Null
Copy-Item (Join-Path $root 'entry\src\main\ets\services\PlaybackQueue.ets') (Join-Path $out 'PlaybackQueue.ts') -Force
Copy-Item (Join-Path $root 'entry\src\main\ets\services\LrcParse.ets') (Join-Path $out 'LrcParse.ts') -Force
Copy-Item (Join-Path $root 'entry\src\main\ets\services\Metadata.ets') (Join-Path $out 'Metadata.ts') -Force
Copy-Item (Join-Path $root 'entry\src\main\ets\services\Paginator.ets') (Join-Path $out 'Paginator.ts') -Force
Copy-Item (Join-Path $root 'entry\src\main\ets\services\Format.ets') (Join-Path $out 'Format.ts') -Force
Copy-Item (Join-Path $root 'entry\src\main\ets\services\VfsPath.ets') (Join-Path $out 'VfsPath.ts') -Force
Copy-Item (Join-Path $root 'entry\src\main\ets\services\Escape.ets') (Join-Path $out 'Escape.ts') -Force
Copy-Item (Join-Path $root 'entry\src\main\ets\services\Elide.ets') (Join-Path $out 'Elide.ts') -Force
Copy-Item (Join-Path $root 'entry\src\main\ets\services\FileSort.ets') (Join-Path $out 'FileSort.ts') -Force
Copy-Item (Join-Path $root 'entry\src\main\ets\services\FileDataSource.ets') (Join-Path $out 'FileDataSource.ts') -Force
Copy-Item (Join-Path $root 'entry\src\main\ets\services\EpubText.ets') (Join-Path $out 'EpubText.ts') -Force
Copy-Item (Join-Path $root 'entry\src\main\ets\services\EpubOpf.ets') (Join-Path $out 'EpubOpf.ts') -Force
Copy-Item (Join-Path $root 'entry\src\main\ets\services\PageHistory.ets') (Join-Path $out 'PageHistory.ts') -Force
Copy-Item (Join-Path $root 'entry\src\main\ets\services\Id3Cover.ets') (Join-Path $out 'Id3Cover.ts') -Force
Copy-Item (Join-Path $root 'entry\src\main\ets\services\Mp4Cover.ets') (Join-Path $out 'Mp4Cover.ts') -Force
Copy-Item (Join-Path $root 'entry\src\main\ets\services\FlacCover.ets') (Join-Path $out 'FlacCover.ts') -Force
Copy-Item (Join-Path $root 'entry\src\main\ets\services\ClassifierRules.ets') (Join-Path $out 'ClassifierRules.ts') -Force
Copy-Item (Join-Path $root 'entry\src\main\ets\services\UploadName.ets') (Join-Path $out 'UploadName.ts') -Force

# Node resolves by file name, and these modules import each other without an
# extension. Rewrite the specifiers after copying so the same sources run here.
Get-ChildItem (Join-Path $out '*.ts') | ForEach-Object {
    $text = Get-Content $_.FullName -Raw
    $fixed = $text -replace "from '\./([A-Za-z0-9_]+)'", "from './`$1.ts'"
    if ($fixed -ne $text) { Set-Content $_.FullName -Value $fixed -Encoding UTF8 }
}
$failed = 0
foreach ($test in @('tools\queue.test.ts', 'tools\lrc.test.ts', 'tools\metadata.test.ts', 'tools\paginator.test.ts', 'tools\format.test.ts', 'tools\vfspath.test.ts', 'tools\escape.test.ts', 'tools\elide.test.ts', 'tools\datasource.test.ts', 'tools\epubtext.test.ts', 'tools\epubopf.test.ts', 'tools\pagehistory.test.ts', 'tools\id3cover.test.ts', 'tools\mp4cover.test.ts', 'tools\flaccover.test.ts', 'tools\classifier.test.ts', 'tools\uploadname.test.ts')) {
    Write-Output "---- $test"
    & $node --experimental-transform-types (Join-Path $root $test)
    if ($LASTEXITCODE -ne 0) { $failed += 1 }
}
if ($failed -gt 0) {
    Write-Output "LOGIC TESTS FAILED: $failed suite(s)"
    exit 1
}
Write-Output 'LOGIC TESTS: all suites passed'















