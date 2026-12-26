#Requires -Version 7.2
[CmdletBinding()]
param([ValidateSet('Android','Windows','Both')][string]$Platform = 'Both')
$ErrorActionPreference = 'Stop'
if (!$IsWindows) { throw '请使用 Windows 上的 PowerShell 7.2 或更高版本。' }
. "$PSScriptRoot/signing-backup.ps1"
$root = "$env:LOCALAPPDATA\EasyLedger"
$backup = "$root\$Platform-$(Get-Date -Format yyyyMMdd-HHmmss).elsign"
Write-Host "备份 $Platform 签名。请单独保存至少 16 个字符的随机密码，勿发到聊天中。"
$password = Read-Host '设置备份密码' -AsSecureString
try {
    $confirm = Read-Host '重复备份密码' -AsSecureString
    $hashes = Export-SigningBackup "$root\signing" $backup $password $confirm $Platform
    $saved = Read-SigningBackup $backup $password
    foreach ($label in (Get-SigningPlatforms $Platform)) {
        $data = $saved.$label
        $secret = ConvertTo-SecureString $data.password -AsPlainText -Force
        try {
            $hash = Test-SigningIdentity $label ([Convert]::FromBase64String($data.store)) $secret ([Convert]::FromBase64String($data.certificate))
            if ($hash -ne $hashes[$label]) { throw '备份回读指纹不符。' }
            Write-Host "$label SHA-256 $hash"
        } finally { $secret.Dispose() }
    }
    Write-Host "备份完成并已回读验证 $backup"
} finally {
    $password.Dispose()
    if ($confirm) { $confirm.Dispose() }
}
