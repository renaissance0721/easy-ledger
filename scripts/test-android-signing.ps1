#Requires -Version 7.2
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/android-signing.ps1"
function Assert-Rejected([scriptblock]$Action, [string]$Message) {
    try { & $Action } catch {
        if ($_.Exception.Message.Contains($Message)) { return }
        throw
    }
    throw "Expected failure: $Message"
}
$root = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
$src = "$root\EasyLedger\signing"
$originalLocal = $env:LOCALAPPDATA
$dst = "$root\destination"
$file = "$root\test.elsign"
$password = ConvertTo-SecureString ([guid]::NewGuid().ToString()) -AsPlainText -Force
$wrong = ConvertTo-SecureString ([guid]::NewGuid().ToString()) -AsPlainText -Force
$jdk = "$env:LOCALAPPDATA\EasyLedger\toolchains\jdk\bin\keytool.exe"
if (!(Test-Path -LiteralPath $jdk)) { $jdk = (Get-Command keytool.exe).Source }
try {
    [IO.Directory]::CreateDirectory($src) | Out-Null
    $env:EL_TEST_STORE_PASS = [guid]::NewGuid().ToString()
    $options = @('-alias','easyledger','-storetype','PKCS12','-keystore',"$src\android.p12",'-storepass:env','EL_TEST_STORE_PASS')
    & $jdk -genkeypair @options -keyalg RSA -keysize 2048 -validity 2 -dname 'CN=Temporary test' -noprompt
    if ($LASTEXITCODE) { throw 'Test key generation failed' }
    & $jdk -exportcert @options -file "$src\android.cer"
    if ($LASTEXITCODE) { throw 'Test certificate export failed' }
    $env:EL_TEST_STORE_PASS | ConvertTo-SecureString -AsPlainText -Force | ConvertFrom-SecureString | Set-Content "$src\android.dpapi" -NoNewline
    $env:EL_TEST_STORE_PASS = $null
    # Exercise both interactive entry points with isolated directories and a temporary password.
    $mockPassword = [guid]::NewGuid().ToString()
    function Read-Host([string]$Prompt, [switch]$AsSecureString) {
        ConvertTo-SecureString $mockPassword -AsPlainText -Force
    }
    $env:LOCALAPPDATA = $root
    & "$PSScriptRoot/export-android-signing.ps1"
    $backup = (Get-ChildItem "$root\EasyLedger\*.elsign").FullName
    $env:LOCALAPPDATA = "$root\second"
    & "$PSScriptRoot/import-android-signing.ps1" -Backup $backup -Fingerprint (Get-FileHash "$src\android.cer").Hash
    Assert-Rejected { Export-AndroidIdentity $src $file $password $wrong } '不一致'
    $hash = Export-AndroidIdentity $src $file $password $password
    Assert-Rejected { Import-AndroidIdentity $dst $file $wrong $hash } '密码错误'
    Assert-Rejected { Import-AndroidIdentity $dst $file $password ('0'*64) } '指纹不符'
    $bytes = [IO.File]::ReadAllBytes($file)
    $bytes[-1] = $bytes[-1] -bxor 1
    [IO.File]::WriteAllBytes("$file.bad", $bytes)
    Assert-Rejected { Import-AndroidIdentity $dst "$file.bad" $password $hash } '损坏'
    if (Test-Path -LiteralPath $dst) { throw 'Unexpected files' }
    if ((Import-AndroidIdentity $dst $file $password $hash) -ne $hash) { throw 'Fingerprint mismatch' }
    Assert-Rejected { Import-AndroidIdentity $dst $file $password $hash } '拒绝覆盖'
    if ((Get-FileHash "$src\android.p12").Hash -ne (Get-FileHash "$dst\android.p12").Hash) { throw 'Store changed' }
    Write-Host 'Android signing migration tests passed'
} finally {
    $env:LOCALAPPDATA = $originalLocal
    $env:EL_TEST_STORE_PASS = $null
    $password.Dispose()
    $wrong.Dispose()
    if ((Split-Path $root -Parent) -eq [IO.Path]::GetTempPath().TrimEnd('\') -and (Test-Path -LiteralPath $root)) {
        Remove-Item -LiteralPath $root -Recurse -Force
    }
}
