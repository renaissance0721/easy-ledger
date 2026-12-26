#Requires -Version 7.2
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
if (!$IsWindows) { throw '请使用 Windows PowerShell 7.2 或更高版本。' }
. "$PSScriptRoot/android-signing.ps1"
$root = "$env:LOCALAPPDATA\EasyLedger"
$backup = "$root\Android-$(Get-Date -Format yyyyMMdd-HHmmss).elsign"
Write-Host '请用密码管理器保存独立的随机长密码，至少 16 个字符。请勿将密码发到聊天中。'
$password = Read-Host '设置备份密码' -AsSecureString
try {
    $confirm = Read-Host '重复备份密码' -AsSecureString
    $hash = Export-AndroidIdentity "$root\signing" $backup $password $confirm
    Write-Host "备份完成 $backup"
    Write-Host "SHA-256 $hash"
} finally {
    $password.Dispose()
    if ($confirm) { $confirm.Dispose() }
}
