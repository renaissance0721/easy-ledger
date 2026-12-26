#Requires -Version 5.1
param([Parameter(Mandatory)][string]$Stage,[Parameter(Mandatory)][string]$Output)
Add-Type -AssemblyName System.IO.Compression.FileSystem
$ErrorActionPreference='Stop'
$source=(Resolve-Path "$Stage\windows\EasyLedger").Path
$runner="$source\EasyLedger.exe"
$version=(Get-Item $runner).VersionInfo
$fullVersion="$($version.FileMajorPart).$($version.FileMinorPart).$($version.FileBuildPart).$($version.FilePrivatePart)"
$nsis="$env:LOCALAPPDATA\EasyLedger\toolchains\nsis-3.13\bin\makensis.exe"
$sign="$PSScriptRoot\sign-windows.ps1"
$listing="$Stage\uninstall-files.nsh"
$archive="$Output\EasyLedger-Portable.zip"
$setup="$Output\EasyLedger-Setup.exe"
[IO.Directory]::CreateDirectory($Output) | Out-Null
if ((Test-Path $archive) -or (Test-Path $setup)) {throw 'Use a new output directory'}
& $sign -File $runner
$lines=foreach ($item in (Get-ChildItem -LiteralPath $source -File -Recurse)) {
    $relative=$item.FullName.Substring($source.Length).TrimStart('\').Replace('$','$$')
    'Delete "$INSTDIR\'+$relative+'"'
}
$lines+=foreach($item in (Get-ChildItem -LiteralPath $source -Directory -Recurse | Sort-Object FullName -Descending)){
    $relative=$item.FullName.Substring($source.Length).TrimStart('\').Replace('$','$$')
    'RMDir "$INSTDIR\'+$relative+'"'
}
[IO.File]::WriteAllLines($listing, [string[]]$lines, [Text.UTF8Encoding]::new($true))
$pwshExe = if (Test-Path "$PSHOME\pwsh.exe") { "$PSHOME\pwsh.exe" } else { "$PSHOME\powershell.exe" }
& $nsis /V2 /INPUTCHARSET UTF8 "/DSOURCE=$source" "/DOUTPUT=$setup" "/DVERSION=$fullVersion" "/DUNINSTALL_FILES=$listing" "/DPWSH=$pwshExe" "/DSIGNER=$sign" "$PSScriptRoot\installer.nsi"
if($LASTEXITCODE){throw 'Installer compilation failed'}
& $sign -File $setup
[IO.Compression.ZipFile]::CreateFromDirectory($source,$archive,[IO.Compression.CompressionLevel]::Optimal,$true)
$test=[IO.Compression.ZipFile]::OpenRead($archive)
try {
    $entryNames = @($test.Entries | ForEach-Object { $_.FullName -replace '\\','/' })
    foreach($entry in 'EasyLedger.exe','flutter_windows.dll','sqlite3.dll','data/app.so','data/flutter_assets/NativeAssetsManifest.json'){
        if($entryNames -notcontains "EasyLedger/$entry"){throw "Missing Windows asset: $entry"}
    }
} finally { $test.Dispose() }
Copy-Item "$env:LOCALAPPDATA\EasyLedger\signing\windows.cer" "$Output\EasyLedger-Windows.cer"
