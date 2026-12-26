#Requires -Version 7.2
param([switch]$IncludeWindows)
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
    if ($IncludeWindows) {
        $env:LOCALAPPDATA = $root
        $id = [guid]::NewGuid().ToString()
        $tempCert = New-SelfSignedCertificate -Type CodeSigningCert -Subject "CN=Test-$id" -CertStoreLocation 'Cert:\CurrentUser\My' -KeyExportPolicy Exportable -KeyAlgorithm RSA -NotAfter (Get-Date).AddDays(2)
        $certPath = "Cert:\CurrentUser\My\$($tempCert.Thumbprint)"
        try {
            Export-PfxCertificate -Cert $tempCert -FilePath "$src\windows.pfx" -Password $wrong -CryptoAlgorithmOption AES256_SHA256 | Out-Null
            Export-Certificate -Cert $tempCert -FilePath "$src\windows.cer" | Out-Null
            $wrong | ConvertFrom-SecureString | Set-Content "$src\windows.dpapi" -NoNewline
            $winHash = (Get-FileHash "$src\windows.cer").Hash
            & "$PSScriptRoot/export-signing.ps1" -Platform Both
            $both = (Get-ChildItem "$root\EasyLedger\Both-*.elsign").FullName
            & "$PSScriptRoot/export-signing.ps1" -Platform Windows
            $win = (Get-ChildItem "$root\EasyLedger\Windows-*.elsign").FullName
            $env:LOCALAPPDATA = "$root\third"
            $argsBoth = @{ Backup=$both; AndroidFingerprint=$hash; WindowsFingerprint=$winHash }
            Assert-Rejected { & "$PSScriptRoot/import-signing.ps1" @argsBoth } '拒绝覆盖'
            Remove-Item -LiteralPath $certPath -DeleteKey
            Assert-Rejected { & "$PSScriptRoot/import-signing.ps1" -Backup $both -AndroidFingerprint $hash -WindowsFingerprint ('0'*64) } '指纹不符'
            if (Test-Path "$root\third\EasyLedger\signing") { throw 'Unexpected partial import' }
            & "$PSScriptRoot/import-signing.ps1" @argsBoth
            if ((Get-FileHash "$root\third\EasyLedger\signing\windows.pfx").Hash -ne (Get-FileHash "$src\windows.pfx").Hash) { throw 'PFX changed' }
            $testFile = "$root\sample.ps1"
            Set-Content $testFile 'Write-Output "Test signing"'
            $signed = Set-AuthenticodeSignature -FilePath $testFile -Certificate (Get-Item -LiteralPath $certPath) -HashAlgorithm SHA256
            if ((Get-AuthenticodeSignature $testFile).SignerCertificate.Thumbprint -ne $tempCert.Thumbprint) { throw 'Authenticode test failed' }
            Remove-Item -LiteralPath $certPath -DeleteKey
            $env:LOCALAPPDATA = "$root\second"
            & "$PSScriptRoot/import-signing.ps1" -Backup $both -Platform Windows -WindowsFingerprint $winHash
            Remove-Item -LiteralPath $certPath -DeleteKey
            Assert-Rejected { & "$PSScriptRoot/import-signing.ps1" -Backup $win -Platform Windows -WindowsFingerprint $winHash } '拒绝覆盖'
            $env:LOCALAPPDATA = "$root\fourth"
            & "$PSScriptRoot/import-signing.ps1" -Backup $win -Platform Windows -WindowsFingerprint $winHash
            Write-Host 'Windows and combined signing migration tests passed'
        } finally {
            if (Test-Path -LiteralPath $certPath) { Remove-Item -LiteralPath $certPath -DeleteKey }
            $tempCert.Dispose()
        }
    }
} finally {
    $env:LOCALAPPDATA = $originalLocal
    $env:EL_TEST_STORE_PASS = $null
    $password.Dispose()
    $wrong.Dispose()
    if ((Split-Path $root -Parent) -eq [IO.Path]::GetTempPath().TrimEnd('\') -and (Test-Path -LiteralPath $root)) {
        Remove-Item -LiteralPath $root -Recurse -Force
    }
}
