#Requires -Version 7.2
# Create once per publisher. Never replace an existing identity on a build retry.
[CmdletBinding()]
param([ValidateSet('Windows','Android','Both')][string]$Platform='Both')
$ErrorActionPreference='Stop'
$homeDir=Join-Path $env:LOCALAPPDATA 'EasyLedger'
$privateDir=Join-Path $homeDir 'signing'
[IO.Directory]::CreateDirectory($privateDir) | Out-Null
$acl=Get-Acl -LiteralPath $privateDir
$acl.SetAccessRuleProtection($true,$false)
$sid=[Security.Principal.WindowsIdentity]::GetCurrent().User
$acl.SetAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
Set-Acl -LiteralPath $privateDir -AclObject $acl
function New-LedgerSecret {
    $text=[Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(36))
    ConvertTo-SecureString -String $text -AsPlainText -Force
}
function Save-LedgerSecret([Security.SecureString]$Secret,[string]$File) {
    $Secret | ConvertFrom-SecureString | Set-Content -LiteralPath $File -Encoding ascii -NoNewline
}
if($Platform -ne 'Windows') {
    $keytool="$homeDir\toolchains\jdk\bin\keytool.exe"
    if(!(Test-Path $keytool)){throw 'Install the project JDK first.'}
    $store="$privateDir\android.p12"
    $pass="$privateDir\android.dpapi"
    if((Test-Path $store) -or (Test-Path $pass)){throw 'Android signing files already exist. Do not regenerate.'}
    $secret=New-LedgerSecret
    Save-LedgerSecret $secret $pass
    try {
        $env:EL_STORE_PASS=[Net.NetworkCredential]::new('',$secret).Password
        & $keytool -genkeypair -alias easyledger -keyalg RSA -keysize 3072 -sigalg SHA256withRSA -validity 12000 -dname "CN=Easy Ledger Android Release" -storetype PKCS12 -keystore $store -storepass:env EL_STORE_PASS -noprompt
        if($LASTEXITCODE){throw 'Android key generation failed'}
        & $keytool -exportcert -alias easyledger -keystore $store -storepass:env EL_STORE_PASS -file "$privateDir\android.cer"
        if($LASTEXITCODE){throw 'Android certificate export failed'}
    } finally {
        $env:EL_STORE_PASS=$null
        $secret.Dispose()
    }
}
if($Platform -ne 'Android') {
    $store="$privateDir\windows.pfx"
    $pass="$privateDir\windows.dpapi"
    if((Test-Path $store) -or (Test-Path $pass) -or (Test-Path "$privateDir\windows.cer")){throw 'Windows signing files already exist. Do not regenerate.'}
    $cert=New-SelfSignedCertificate -Type CodeSigningCert -Subject 'CN=Easy Ledger Personal' -FriendlyName 'Easy Ledger Personal' -CertStoreLocation 'Cert:\CurrentUser\My' -KeyExportPolicy Exportable -KeyAlgorithm RSA -KeyLength 3072 -HashAlgorithm SHA256 -NotAfter (Get-Date).AddYears(10)
    $secret=New-LedgerSecret
    try {
        Save-LedgerSecret $secret $pass
        Export-PfxCertificate -Cert $cert -FilePath $store -Password $secret -CryptoAlgorithmOption AES256_SHA256 -NoClobber | Out-Null
        Export-Certificate -Cert $cert -FilePath "$privateDir\windows.cer" -NoClobber | Out-Null
    } finally { $secret.Dispose() }
}
Get-ChildItem -LiteralPath $privateDir -Filter '*.cer' | Get-FileHash -Algorithm SHA256 | Format-Table Hash,Path
