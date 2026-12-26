#Requires -Version 5.1
param([Parameter(Mandatory)][string]$File,[switch]$VerifyOnly)
$ErrorActionPreference='Stop'
$path=(Resolve-Path -LiteralPath $File).Path
$public="$env:LOCALAPPDATA\EasyLedger\signing\windows.cer"
$pin=[Security.Cryptography.X509Certificates.X509Certificate2]::new($public)
if (!$VerifyOnly) {
    $cert=Get-Item -LiteralPath "Cert:\CurrentUser\My\$($pin.Thumbprint)"
    if (!$cert.HasPrivateKey -or $cert.NotAfter -lt (Get-Date)) {throw 'Missing or expired Windows key'}
    Set-AuthenticodeSignature -FilePath $path -Certificate $cert -HashAlgorithm SHA256 -IncludeChain Signer | Out-Null
}
$signature=Get-AuthenticodeSignature -LiteralPath $path
if($signature.SignerCertificate.Thumbprint -ne $pin.Thumbprint -or $signature.Status -notin 'Valid','UnknownError','NotTrusted') {
    throw "Unexpected signature: $($signature.Status) $($signature.StatusMessage)"
}
# Validate the PE digest and signature against this project's public certificate only.
# Leave the Windows trusted roots untouched.
$tools="$env:LOCALAPPDATA\EasyLedger\toolchains"
$verifier="$tools\osslsigncode\osslsigncode-2.16-windows-amd64\osslsigncode.exe"
$publicPem="$tools\easyledger-public.pem"
$pem = "-----BEGIN CERTIFICATE-----`r`n" + [Convert]::ToBase64String($pin.RawData, [Base64FormattingOptions]::InsertLineBreaks) + "`r`n-----END CERTIFICATE-----"
$pem | Set-Content -LiteralPath $publicPem -Encoding ascii
$report=& $verifier verify -CAfile $publicPem -in $path
if ($LASTEXITCODE -or !($report -match '^Signature verification: ok')) {
    throw "Authenticode verification failed for $path"
}
Write-Host "$([IO.Path]::GetFileName($path)) - signed by $($pin.Subject), system status: $($signature.Status)"
