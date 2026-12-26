#Requires -Version 5.1
param([Parameter(Mandatory)][string]$Stage,[Parameter(Mandatory)][string]$Output)
Add-Type -AssemblyName System.IO.Compression.FileSystem
$ErrorActionPreference='Stop'
$keys="$env:LOCALAPPDATA\EasyLedger\signing"
$bin="$env:ANDROID_HOME\build-tools\36.0.0"
$src="$Stage\apps\client\build\app\outputs\apk\release"
$unsigned=Get-ChildItem -LiteralPath $src -Filter '*.apk' -File
if($unsigned.Count -ne 1){throw 'Expected exactly one universal APK in the release output'}
$aligned="$Stage\aligned.apk"
$apk="$Output\EasyLedger.apk"
[IO.Directory]::CreateDirectory($Output) | Out-Null
if(Test-Path -LiteralPath $apk){throw 'Use a new output folder'}
& "$bin\zipalign.exe" -f -P 16 4 $unsigned.FullName $aligned
if($LASTEXITCODE){throw 'APK alignment failed'}
$secret=Get-Content "$keys\android.dpapi" -Raw | ConvertTo-SecureString
try {
    $env:EL_STORE_PASS=[Net.NetworkCredential]::new('',$secret).Password
    & "$bin\apksigner.bat" sign --ks "$keys\android.p12" --ks-type PKCS12 --ks-key-alias easyledger --ks-pass env:EL_STORE_PASS --v4-signing-enabled false --out "$Stage\signed.apk" $aligned
    if ($LASTEXITCODE){throw 'APK signing failed'}
} finally {
    $env:EL_STORE_PASS=$null
    $secret.Dispose()
}
& "$bin\zipalign.exe" -c -P 16 4 "$Stage\signed.apk"
if ($LASTEXITCODE){throw 'Signed APK alignment verification failed'}
$report = & "$bin\apksigner.bat" verify --verbose --print-certs "$Stage\signed.apk"
if ($LASTEXITCODE){throw 'APK signature verification failed'}
$expected=(Get-FileHash "$keys\android.cer").Hash
if(!($report -match "certificate SHA-256 digest: $expected") -or !($report -match 'Verified using v2 scheme .*: true')) {throw 'Android signer or signing scheme mismatch'}
$report | Select-Object -First 10 | Write-Host
$manifest = & "$bin\aapt.exe" dump badging "$Stage\signed.apk"
if ($LASTEXITCODE -or !($manifest -match "^package: name='com.easyledger.easy_ledger_client'") -or ($manifest -match 'application-debuggable')) { throw 'Invalid Android app identity or release mode' }
$manifest | Select-String "^package:|^native-code:|^sdkVersion:|^targetSdkVersion:" | ForEach-Object { Write-Host $_.Line }
$zip=[IO.Compression.ZipFile]::OpenRead("$Stage\signed.apk")
try {
    foreach($abi in 'armeabi-v7a','arm64-v8a','x86_64'){
        foreach($lib in 'libflutter.so','libapp.so','libsqlite3.so'){
            if(!$zip.GetEntry("lib/$abi/$lib")) { throw "Missing Android library for $abi - $lib" }
        }
    }
} finally { $zip.Dispose() }
Copy-Item -LiteralPath "$Stage\signed.apk" -Destination $apk
