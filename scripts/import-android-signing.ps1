#Requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Backup,
    [Parameter(Mandatory)][ValidatePattern('^[a-fA-F0-9]{64}$')][string]$Fingerprint
)
$ErrorActionPreference = 'Stop'
if (!$IsWindows) { throw '请使用 Windows PowerShell 7.2 或更高版本。' }
. "$PSScriptRoot/android-signing.ps1"
$path = (Resolve-Path -LiteralPath $Backup).ProviderPath
$password = Read-Host '输入备份密码' -AsSecureString
try {
    $hash = Import-AndroidIdentity "$env:LOCALAPPDATA\EasyLedger\signing" $path $password $Fingerprint
    Write-Host "已导入并验证 Android 签名，SHA-256 $hash"
} finally { $password.Dispose() }
