# Optional local Windows x64 build for Flutter 3.50.3 and LLVM-MinGW 20261215.
# Only for this release's plugin set. The native SQLite asset is prebuilt.
param(
    [Parameter(Mandatory)][string]$FlutterRoot,
    [Parameter(Mandatory)][string]$LlvmBin,
    [Parameter(Mandatory)][string]$ClientRoot,
    [Parameter(Mandatory)][string]$OutputDir
)
$ErrorActionPreference = 'Stop'
$env:FLUTTER_ROOT = (Resolve-Path -LiteralPath $FlutterRoot).Path
$llvm = (Resolve-Path -LiteralPath $LlvmBin).Path
$env:Path="$llvm;$env:FLUTTER_ROOT\bin;$env:Path"
Push-Location $ClientRoot
try {
$versionLine = Select-String -Path pubspec.yaml -Pattern '^version: (\d+)\.(\d+)\.(\d+)\+(\d+)$'
if(!$versionLine){ throw 'Expected semantic version and build in pubspec.yaml' }
$major,$minor,$patch,$number=$versionLine.Matches[0].Groups[1..4].Value
$version="$major.$minor.$patch"
$engine="$env:FLUTTER_ROOT\bin\cache\artifacts\engine"
$wrap="$engine\windows-x64\cpp_client_wrapper"
$release="$engine\windows-x64-release"
$runner=Join-Path $PWD 'windows\runner'
$out=Join-Path $PWD ('build\portable-'+[guid]::NewGuid().ToString('N'))
$folder=$OutputDir
if(Test-Path -LiteralPath $folder){throw 'Output directory must be new'}
New-Item -ItemType Directory -Path $out | Out-Null
New-Item -ItemType Directory -Path $folder -Force | Out-Null
if (!(Test-Path '.dart_tool/package_config.json')) { throw 'Resolve app dependencies first (flutter pub get).' }
# Use a disposable flutter_tools copy so prebuilt native assets work without MSVC.
$source="$env:FLUTTER_ROOT\packages\flutter_tools"
$copy=Join-Path $out 'tools'
if(!(Test-Path "$copy\lib")){New-Item -ItemType Directory -Force $copy | Out-Null; Copy-Item -LiteralPath "$source\lib" -Destination $copy -Recurse}
$targets="$copy\lib\src\isolated\native_assets\targets.dart"
$code=[IO.File]::ReadAllText("$source\lib\src\isolated\native_assets\targets.dart")
$patched=$code.Replace('cCompilerConfigWindows(throwIfNotFound: mustMatchAppBuild)','cCompilerConfigWindows(throwIfNotFound: false)')
if($code -eq $patched){throw 'Flutter native asset configuration changed'}
[IO.File]::WriteAllText($targets,$patched)
$cfg=Get-Content "$source\.dart_tool\package_config.json" -Raw|ConvertFrom-Json
foreach($p in $cfg.packages){
 if($p.name -eq "flutter_tools"){$p.rootUri=([uri]"$copy\").AbsoluteUri}
 elseif($p.rootUri.StartsWith('../')){$p.rootUri=([uri]([IO.Path]::GetFullPath((Join-Path "$source\.dart_tool" $p.rootUri))+'\')).AbsoluteUri}
}
[IO.File]::WriteAllText("$copy\package_config.json", ($cfg | ConvertTo-Json -Depth 10), [Text.UTF8Encoding]::new($false))
$dartDefinesValue = @(
  [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("APP_VERSION=$version")),
  [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("APP_BUILD=$number"))
) -join ','
$encodedDartDefines = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("DartDefines=$dartDefinesValue"))
& "$env:FLUTTER_ROOT\bin\cache\dart-sdk\bin\dart.exe" "--packages=$copy\package_config.json" "$source\bin\flutter_tools.dart" assemble --no-version-check --output=build '-dTargetPlatform=windows-x64' '-dBuildMode=release' '-dTargetFile=lib/main.dart' '-dTrackWidgetCreation=false' '-dTreeShakeIcons=false' '-dDartObfuscation=false' "-dBuildName=$version" "-dBuildNumber=$number" "--dart-define=$encodedDartDefines" release_bundle_windows-x64_assets
if($LASTEXITCODE){throw 'Flutter assemble failed'}
$rc=(Get-Content "$runner\Runner.rc" -Raw).Replace('#include "winres.h"','#include <windows.h>').Replace('"easy_ledger_client"','"Easy Ledger"').Replace('"easy_ledger_client.exe"','"EasyLedger.exe"')
$rc='#define FLUTTER_VERSION "'+$version+'"'+[Environment]::NewLine+$rc+[Environment]::NewLine+'1 24 "runner.exe.manifest"'
[IO.File]::WriteAllText("$out\runner.rc", $rc, [Text.UTF8Encoding]::new($false))
Push-Location $runner
try {
& "$llvm\windres.exe" "-DFLUTTER_VERSION_MAJOR=$major" "-DFLUTTER_VERSION_MINOR=$minor" "-DFLUTTER_VERSION_PATCH=$patch" "-DFLUTTER_VERSION_BUILD=$number" "-I$runner" '-O' coff "$out\runner.rc" "$out\runner.o"
if($LASTEXITCODE){throw "Resource compilation failed"}
} finally {Pop-Location}
$inputs=@("$wrap\core_implementations.cc","$wrap\standard_codec.cc","$wrap\flutter_engine.cc","$wrap\flutter_view_controller.cc","$runner\flutter_window.cpp","$runner\main.cpp","$runner\utils.cpp","$runner\win32_window.cpp",'windows\flutter\generated_plugin_registrant.cc')
& "$llvm\clang++.exe" -std=c++17 -include iterator -O2 -DNOMINMAX -DUNICODE -D_UNICODE -DNDEBUG -static -municode -mwindows "-I$release" "-I$wrap\include" '-Iwindows' @inputs "$out\runner.o" "$release\flutter_windows.dll.lib" -ldwmapi -lole32 -lshell32 -ladvapi32 -lcrypt32 -lcomdlg32 -luuid -o "$folder\EasyLedger.exe"
if($LASTEXITCODE){throw "Runner compilation failed"}
$data=Join-Path $folder 'data'
New-Item -ItemType Directory -Force $data | Out-Null
Copy-Item -LiteralPath "$engine\windows-x64\icudtl.dat","build\windows\app.so" -Destination $data -Force
Copy-Item -LiteralPath "build\flutter_assets" -Destination $data -Recurse -Force
Copy-Item -LiteralPath "$release\flutter_windows.dll","$release\license.windows_flutter.md","build\native_assets\windows\sqlite3.dll" -Destination $folder -Force
Copy-Item "$env:FLUTTER_ROOT\LICENSE" -Destination "$folder\FLUTTER_LICENSE.txt" -Force
if(!(Test-Path "$data\flutter_assets\NativeAssetsManifest.json")){throw "Missing asset manifest"}
Copy-Item -LiteralPath (Join-Path (Split-Path $llvm) 'LICENSE.TXT') -Destination "$folder\LLVM-MINGW-LICENSE.txt" -Force
$skyLicense=Join-Path $env:FLUTTER_ROOT 'bin\cache\pkg\sky_engine\LICENSE'
if (Test-Path $skyLicense) { Copy-Item $skyLicense -Destination "$folder\ENGINE-LICENSE.txt" -Force }
Get-Item "$folder\EasyLedger.exe" | Format-Table Name,Length

} finally { Pop-Location }
