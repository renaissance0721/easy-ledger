#Requires -Version 5.1
param([Parameter(Mandatory)][string]$Stage)
$ErrorActionPreference='Stop'
$root = (Resolve-Path "$PSScriptRoot\..").Path
if (Test-Path -LiteralPath $Stage) { throw "Build folder exists: $Stage" }
New-Item -ItemType Directory -Path $Stage | Out-Null
# Copy only application inputs, including current uncommitted changes. No signing secrets.
$inputs = git -C $root -c core.quotepath=false ls-files -co --exclude-standard -- apps/client packages/dart_sdk
if ($LASTEXITCODE) { throw 'Cannot list project inputs' }
function Copy-LedgerInputs($paths) {
foreach ($path in $paths) {
    if ($path -match '(\.pfx|\.jks|\.p12|\.key|\.dpapi|\.keystore|key\.properties)$') { throw "Unexpected private file: $path" }
    $source = Join-Path $root $path
    if (!(Test-Path -LiteralPath $source -PathType Leaf)) {continue}
    $dest = Join-Path $Stage $path
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest)) | Out-Null
    Copy-Item -LiteralPath $source -Destination $dest
}
}
# Resolve Android plugins first. The portable Windows runner doesn't need symlinks.
Copy-LedgerInputs ($inputs | Where-Object { $_ -notlike 'apps/client/windows/*' })
Push-Location "$Stage\apps\client"
try {
    flutter pub get --offline --enforce-lockfile --no-example
    if ($LASTEXITCODE) { throw 'Flutter dependency preparation failed' }
} finally {Pop-Location}
Copy-LedgerInputs ($inputs | Where-Object { $_ -like 'apps/client/windows/*' })
if (Test-Path "$env:FLUTTER_ROOT\..\..\gradle-9.5.0-bin.zip") {
    $zip = (Resolve-Path "$env:FLUTTER_ROOT\..\..\gradle-9.5.0-bin.zip").Path
    $properties = "$Stage\apps\client\android\gradle\wrapper\gradle-wrapper.properties"
    $props = [IO.File]::ReadAllText($properties)
    if ($props.Contains('distributionSha256Sum='+(Get-FileHash $zip).Hash.ToLowerInvariant())) {
        [IO.File]::WriteAllText($properties,($props -replace '(?m)^distributionUrl=.*',('distributionUrl='+([uri]$zip).AbsoluteUri)))
    }
}
