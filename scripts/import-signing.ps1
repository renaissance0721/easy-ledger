#Requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Backup,
    [ValidateSet('Android','Windows','Both')][string]$Platform = 'Both',
    [string]$AndroidFingerprint,
    [string]$WindowsFingerprint
)
$ErrorActionPreference = 'Stop'
if (!$IsWindows) { throw '请使用 Windows 上的 PowerShell 7.2 或更高版本。' }
. "$PSScriptRoot/signing-backup.ps1"
$path = (Resolve-Path -LiteralPath $Backup).ProviderPath
$expected = @{ Android = $AndroidFingerprint; Windows = $WindowsFingerprint }
foreach ($label in (Get-SigningPlatforms $Platform)) {
    if (!$expected[$label]) { $expected[$label] = Read-Host "原电脑 $label 证书 SHA-256" }
    if ($expected[$label] -notmatch '^[a-fA-F0-9]{64}$') { throw "$label 指纹应为 64 位十六进制。" }
}
$password = Read-Host '输入备份密码' -AsSecureString
try {
    Import-SigningBackup "$env:LOCALAPPDATA\EasyLedger\signing" $path $password $Platform $expected
    Write-Host "已导入并验证 $Platform 签名。"
} finally { $password.Dispose() }
