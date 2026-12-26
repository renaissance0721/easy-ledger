#Requires -Version 7.2
param([Parameter(Mandatory)][string]$Output)
$ErrorActionPreference='Stop'
$files=Get-ChildItem -LiteralPath $Output -File | Where-Object Name -In 'EasyLedger-Portable.zip','EasyLedger-Setup.exe','EasyLedger.apk','EasyLedger-Windows.cer' | Sort-Object Name
if (!$files) {throw 'No packaged artifacts'}
$files | ForEach-Object {
    $hash=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    "$hash  $($_.Name)"
} | Set-Content -LiteralPath "$Output\SHA256SUMS.txt" -Encoding ascii
Get-Content -LiteralPath "$Output\SHA256SUMS.txt"
