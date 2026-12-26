#Requires -Version 7.2
param([Parameter(Mandatory)][string]$Stage,[Parameter(Mandatory)][string]$Output)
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
    $relative=[IO.Path]::GetRelativePath($source,$item.FullName).Replace('$','$$')
    'Delete "$INSTDIR\'+$relative+'"'
}
$lines+=foreach($item in (Get-ChildItem -LiteralPath $source -Directory -Recurse | Sort-Object FullName -Descending)){
    $relative=[IO.Path]::GetRelativePath($source,$item.FullName).Replace('$','$$')
    'RMDir "$INSTDIR\'+$relative+'"'
}
$lines | Set-Content -LiteralPath $listing -Encoding utf8BOM
& $nsis /V2 /INPUTCHARSET UTF8 "/DSOURCE=$source" "/DOUTPUT=$setup" "/DVERSION=$fullVersion" "/DUNINSTALL_FILES=$listing" "/DPWSH=$PSHOME\pwsh.exe" "/DSIGNER=$sign" "$PSScriptRoot\installer.nsi"
if($LASTEXITCODE){throw 'Installer compilation failed'}
& $sign -File $setup
[IO.Compression.ZipFile]::CreateFromDirectory($source,$archive,[IO.Compression.CompressionLevel]::Optimal,$true)
$test=[IO.Compression.ZipFile]::OpenRead($archive)
try {
    foreach($entry in 'EasyLedger.exe','flutter_windows.dll','sqlite3.dll','data/app.so','data/flutter_assets/NativeAssetsManifest.json'){
        if(!$test.GetEntry("EasyLedger/$entry")){throw "Missing Windows asset: $entry"}
    }
} finally { $test.Dispose() }
Copy-Item "$env:LOCALAPPDATA\EasyLedger\signing\windows.cer" "$Output\EasyLedger-Windows.cer"
