#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('Both','Windows','Android')][string]$Target='Both',
    [string]$WorkRoot='D:\'
)
$ErrorActionPreference='Stop'
$toolsDir="$env:LOCALAPPDATA\EasyLedger\toolchains"
$keys="$env:LOCALAPPDATA\EasyLedger\signing"
$env:FLUTTER_ROOT="$toolsDir\flutter-3.50.3\flutter"
$env:ANDROID_HOME="$toolsDir\android-sdk"
$env:ANDROID_SDK_ROOT=$env:ANDROID_HOME
$env:JAVA_HOME="$toolsDir\jdk"
$env:Path="$env:JAVA_HOME\bin;$env:FLUTTER_ROOT\bin;$env:Path"
$env:FLUTTER_SUPPRESS_ANALYTICS='true'
$env:DART_SUPPRESS_ANALYTICS='true'
$llvm="$toolsDir\llvm-mingw-20261215-ucrt-x86_64\bin"
$root=(Resolve-Path "$PSScriptRoot\..").Path
$version=(Select-String -Path "$root\apps\client\pubspec.yaml" -Pattern '^version: (\d+\.\d+\.\d+\+\d+)$').Matches.Groups[1].Value
if (!$version) {throw 'Invalid app version'}
$verParts = $version -split '\+'
$appVer = $verParts[0]
$appBuild = $verParts[1]
$stage=Join-Path $WorkRoot ('EasyLedger-build-'+[guid]::NewGuid().ToString('N'))
$out=Join-Path $root "release\v$appVer"
if(Test-Path $out){throw "Release folder already exists: $out (bump version in apps/client/pubspec.yaml first)"}
if($Target -ne 'Windows' -and !(Test-Path "$keys\android.p12")){throw 'Restore your Android release keystore first.'}
if($Target -ne 'Android' -and !(Test-Path "$keys\windows.cer")){throw 'Restore your Windows code-signing identity first.'}
Write-Host "Build workspace: $stage"
Write-Host "Local release: $out"
& "$PSScriptRoot\prepare-release.ps1" -Stage $stage
$client="$stage\apps\client"
if ($Target -ne 'Android') {
    & "$PSScriptRoot\windows-portable.ps1" -FlutterRoot $env:FLUTTER_ROOT -LlvmBin $llvm -ClientRoot $client -OutputDir "$stage\windows\EasyLedger"
    & "$PSScriptRoot\package-windows.ps1" -Stage $stage -Output $out
}
if ($Target -ne 'Windows') {
    Push-Location $client
    try {
        flutter build apk --release --no-pub --no-tree-shake-icons "--dart-define=APP_VERSION=$appVer" "--dart-define=APP_BUILD=$appBuild"
        if($LASTEXITCODE){throw 'Android release build failed'}
    } finally {Pop-Location}
    & "$PSScriptRoot\package-android.ps1" -Stage $stage -Output $out
}
& "$PSScriptRoot\checksums.ps1" -Output $out
Write-Host "Release files ready: $out"
