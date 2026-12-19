$ErrorActionPreference = 'Stop'
$tool = Get-Command dart -ErrorAction SilentlyContinue
if ($null -ne $tool) {
    $dart = $tool.Source
} else {
    $dart = Join-Path $env:LOCALAPPDATA 'EasyLedger\toolchains\dart-3.14.4\dart-sdk\bin\dart.exe'
}
if (-not (Test-Path -LiteralPath $dart -PathType Leaf)) {
    throw 'Dart not found. Add the Dart or Flutter bin directory to PATH.'
}
function Invoke-LedgerDart {
    & $dart @args
    if ($LASTEXITCODE -ne 0) { throw "Dart failed: $args" }
}
Push-Location (Join-Path $PSScriptRoot '../packages/dart_sdk')
try {
    Invoke-LedgerDart pub get --enforce-lockfile
    Invoke-LedgerDart format --output=none --set-exit-if-changed lib test example tool
    Invoke-LedgerDart analyze
    Invoke-LedgerDart test -r expanded
    Invoke-LedgerDart run tool/export_fixtures.dart --check
} finally {
    Pop-Location
}
