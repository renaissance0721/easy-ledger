#Requires -Version 7.2
using namespace System.Security.Cryptography
using namespace System.Security.Cryptography.X509Certificates
using namespace System.IO
using namespace System.Text

function Get-SigningKey([securestring]$Password, [byte[]]$Salt) {
    $text = [Net.NetworkCredential]::new('', $Password).Password
    return ,([Rfc2898DeriveBytes]::Pbkdf2($text, $Salt, 600000, [HashAlgorithmName]::SHA256, 32))
}

function Test-AndroidIdentity([byte[]]$Store, [securestring]$Secret, [byte[]]$Certificate) {
    $cert = [X509Certificate2]::new($Store, $Secret, [X509KeyStorageFlags]::EphemeralKeySet)
    try {
        $hash = [Convert]::ToHexString([SHA256]::HashData($Certificate))
        if (!$cert.HasPrivateKey -or $cert.GetCertHashString([HashAlgorithmName]::SHA256) -ne $hash) {
            throw '私钥或 Android 证书不匹配。'
        }
        $rsa = [RSACertificateExtensions]::GetRSAPrivateKey($cert)
        $public = [RSACertificateExtensions]::GetRSAPublicKey($cert)
        try {
            $challenge = [RandomNumberGenerator]::GetBytes(32)
            $signature = $rsa.SignData($challenge, 'SHA256', [RSASignaturePadding]::Pkcs1)
            if (!$public.VerifyData($challenge, $signature, 'SHA256', [RSASignaturePadding]::Pkcs1)) {
                throw '签名验证失败。'
            }
        } finally {
            $rsa.Dispose()
            $public.Dispose()
        }
        return $hash
    } finally { $cert.Dispose() }
}

# Version 1: magic, salt (16), nonce (12), GCM tag (16), encrypted JSON.
function Export-AndroidIdentity([string]$Directory, [string]$Path, [securestring]$Password, [securestring]$Confirm) {
    if ($Password.Length -lt 16) { throw '备份密码至少需要 16 个字符。' }
    $salt = [RandomNumberGenerator]::GetBytes(16)
    $nonce = [RandomNumberGenerator]::GetBytes(12)
    $magic = [Encoding]::ASCII.GetBytes('ELSIGN01')
    $key = Get-SigningKey $Password $salt
    $check = Get-SigningKey $Confirm $salt
    try {
        if ([Convert]::ToHexString($key) -cne [Convert]::ToHexString($check)) { throw '两次输入的密码不一致。' }
        $store = [File]::ReadAllBytes("$Directory\android.p12")
        $cer = [File]::ReadAllBytes("$Directory\android.cer")
        $secret = [File]::ReadAllText("$Directory\android.dpapi").Trim() | ConvertTo-SecureString
        $hash = Test-AndroidIdentity $store $secret $cer
        $plain = [Encoding]::UTF8.GetBytes((@{
            store = [Convert]::ToBase64String($store)
            certificate = [Convert]::ToBase64String($cer)
            password = [Net.NetworkCredential]::new('', $secret).Password
        } | ConvertTo-Json -Compress))
        $cipher = [byte[]]::new($plain.Length)
        $tag = [byte[]]::new(16)
        $aes = [AesGcm]::new($key)
        $aes.Encrypt($nonce, $plain, $cipher, $tag, $magic)
        $file = [File]::Open($Path, [FileMode]::CreateNew, [FileAccess]::Write, [FileShare]::None)
        try {
            foreach ($part in ($magic, $salt, $nonce, $tag, $cipher)) { $file.Write($part, 0, $part.Length) }
        } finally { $file.Dispose() }
        return $hash
    } finally {
        if ($aes) { $aes.Dispose() }
        if ($secret) { $secret.Dispose() }
        if ($plain) { $plain.Clear() }
        $key.Clear()
        $check.Clear()
    }
}

function Import-AndroidIdentity([string]$Directory, [string]$Path, [securestring]$Password, [string]$ExpectedHash) {
    $info = [FileInfo]::new($Path)
    if (!$info.Exists -or $info.Length -le 52 -or $info.Length -gt 1MB) { throw '备份不存在或大小异常。' }
    $bytes = [File]::ReadAllBytes($Path)
    if ([Encoding]::ASCII.GetString($bytes, 0, 8) -cne 'ELSIGN01') { throw '不支持的备份格式。' }
    $key = Get-SigningKey $Password $bytes[8..23]
    $plain = [byte[]]::new($bytes.Length - 52)
    try {
        $aes = [AesGcm]::new($key)
        try {
            $aes.Decrypt($bytes[24..35], $bytes[52..($bytes.Length-1)], $bytes[36..51], $plain, $bytes[0..7])
        } catch { throw '密码错误或备份已损坏，未写入签名。' }
        $data = [Encoding]::UTF8.GetString($plain) | ConvertFrom-Json
        $store = [Convert]::FromBase64String($data.store)
        $cer = [Convert]::FromBase64String($data.certificate)
        $secret = ConvertTo-SecureString $data.password -AsPlainText -Force
        $hash = Test-AndroidIdentity $store $secret $cer
        if ($hash -ne $ExpectedHash) { throw '与原电脑证书指纹不符，已停止。' }
        $protected = $secret | ConvertFrom-SecureString
        $files = [ordered]@{
            'android.p12' = $store
            'android.cer' = $cer
            'android.dpapi' = [Encoding]::ASCII.GetBytes($protected)
        }
        foreach ($name in $files.Keys) {
            if (Test-Path -LiteralPath "$Directory\$name") { throw "已存在 $name，拒绝覆盖。" }
        }
        if (!(Test-Path -LiteralPath $Directory)) {
            [Directory]::CreateDirectory($Directory) | Out-Null
            $acl = Get-Acl -LiteralPath $Directory
            $acl.SetAccessRuleProtection($true, $false)
            $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
            $acl.SetAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
            Set-Acl -LiteralPath $Directory -AclObject $acl
        }
        $created = @()
        try {
            foreach ($name in $files.Keys) {
                $target = "$Directory\$name"
                $file = [File]::Open($target, [FileMode]::CreateNew, [FileAccess]::Write, [FileShare]::None)
                try {
                    $created += $target
                    $file.Write($files[$name], 0, $files[$name].Length)
                } finally { $file.Dispose() }
            }
            $saved = [File]::ReadAllText("$Directory\android.dpapi") | ConvertTo-SecureString
            return Test-AndroidIdentity ([File]::ReadAllBytes("$Directory\android.p12")) $saved ([File]::ReadAllBytes("$Directory\android.cer"))
        } catch {
            foreach ($target in $created) { [File]::Delete($target) }
            throw
        }
    } finally {
        if ($saved) { $saved.Dispose() }
        if ($secret) { $secret.Dispose() }
        if ($aes) { $aes.Dispose() }
        $plain.Clear()
        $key.Clear()
    }
}
