#Requires -Version 7.2
using namespace System.Security.Cryptography
using namespace System.Security.Cryptography.X509Certificates
using namespace System.IO
using namespace System.Text

function Get-SigningKey([securestring]$Password, [byte[]]$Salt) {
    $text = [Net.NetworkCredential]::new('', $Password).Password
    return ,([Rfc2898DeriveBytes]::Pbkdf2($text, $Salt, 600000, [HashAlgorithmName]::SHA256, 32))
}


function Test-SigningCertificate($Cert, [string]$Platform, [string]$ExpectedHash) {
    if (!$Cert.HasPrivateKey -or $Cert.GetCertHashString([HashAlgorithmName]::SHA256) -ne $ExpectedHash) {
        throw "$Platform 私钥或证书不匹配。"
    }
    if ($Platform -eq 'Windows') {
        $eku = $Cert.Extensions['2.5.29.37']
        if ($eku.EnhancedKeyUsages.Value -notcontains '1.3.6.1.5.5.7.3.3' -or
            $Cert.NotAfter -lt (Get-Date) -or $Cert.NotBefore -gt (Get-Date)) {
            throw 'Windows 证书不在有效期内或缺少代码签名用途。'
        }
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
}

function Test-SigningIdentity($Platform, [byte[]]$Store, [securestring]$Secret, [byte[]]$Certificate) {
    $certs = [X509Certificate2Collection]::new()
    try {
        $certs.Import($Store, [Net.NetworkCredential]::new("", $Secret).Password, [X509KeyStorageFlags]::EphemeralKeySet)
        if ($certs.Count -ne 1) { throw '只支持单证书密钥库。' }
        $hash = [Convert]::ToHexString([SHA256]::HashData($Certificate))
        Test-SigningCertificate $certs[0] $Platform $hash
        return $hash
    } finally { foreach ($item in $certs) { $item.Dispose() } }
}

function Get-SigningPlatforms($Platform) {
    if ($Platform -eq 'Both') { return 'Android','Windows' }
    if ($Platform -notin 'Android','Windows') { throw '平台无效。' }
    return $Platform
}

function Read-SigningIdentity($Directory, $Platform) {
    $name = $Platform.ToLowerInvariant()
    $ext = if ($name -eq 'windows') { 'pfx' } else { 'p12' }
    $store = [File]::ReadAllBytes("$Directory\$name.$ext")
    $cer = [File]::ReadAllBytes("$Directory\$name.cer")
    $secret = [File]::ReadAllText("$Directory\$name.dpapi").Trim() | ConvertTo-SecureString
    try {
        $hash = Test-SigningIdentity $Platform $store $secret $cer
        return @{
            Hash = $hash
            Data = @{
                store = [Convert]::ToBase64String($store)
                certificate = [Convert]::ToBase64String($cer)
                password = [Net.NetworkCredential]::new('', $secret).Password
            }
        }
    } finally { $secret.Dispose() }
}

# V1 stores one Android identity. V2 maps platform names to identities.
function Export-SigningBackup($Directory, $Path, [securestring]$Password, [securestring]$Confirm, $Platform) {
    if ($Password.Length -lt 16) { throw '备份密码至少需要 16 个字符。' }
    $salt = [RandomNumberGenerator]::GetBytes(16)
    $nonce = [RandomNumberGenerator]::GetBytes(12)
    $magic = [Encoding]::ASCII.GetBytes($(if ($Platform -eq 'Android') { 'ELSIGN01' } else { 'ELSIGN02' }))
    $key = Get-SigningKey $Password $salt
    $check = Get-SigningKey $Confirm $salt
    try {
        if ([Convert]::ToHexString($key) -cne [Convert]::ToHexString($check)) { throw '两次输入的密码不一致。' }
        $payload = @{}
        $hashes = @{}
        foreach ($label in (Get-SigningPlatforms $Platform)) {
            $identity = Read-SigningIdentity $Directory $label
            $payload[$label] = $identity.Data
            $hashes[$label] = $identity.Hash
        }
        if ($Platform -eq 'Android') { $payload = $payload.Android }
        $plain = [Encoding]::UTF8.GetBytes(($payload | ConvertTo-Json -Depth 4 -Compress))
        $cipher = [byte[]]::new($plain.Length)
        $tag = [byte[]]::new(16)
        $aes = [AesGcm]::new($key)
        $aes.Encrypt($nonce, $plain, $cipher, $tag, $magic)
        $file = [File]::Open($Path, [FileMode]::CreateNew, [FileAccess]::Write, [FileShare]::None)
        try {
            foreach ($part in ($magic, $salt, $nonce, $tag, $cipher)) { $file.Write($part, 0, $part.Length) }
        } finally { $file.Dispose() }
        return $hashes
    } finally {
        if ($aes) { $aes.Dispose() }
        if ($plain) { $plain.Clear() }
        $key.Clear()
        $check.Clear()
    }
}

function Read-SigningBackup($Path, [securestring]$Password) {
    $info = [FileInfo]::new($Path)
    if (!$info.Exists -or $info.Length -le 52 -or $info.Length -gt 1MB) { throw '备份不存在或大小异常。' }
    $bytes = [File]::ReadAllBytes($Path)
    $version = [Encoding]::ASCII.GetString($bytes, 0, 8)
    if ($version -cnotin 'ELSIGN01','ELSIGN02') { throw '不支持的备份格式。' }
    $key = Get-SigningKey $Password $bytes[8..23]
    $plain = [byte[]]::new($bytes.Length - 52)
    try {
        $aes = [AesGcm]::new($key)
        try {
            $aes.Decrypt($bytes[24..35], $bytes[52..($bytes.Length-1)], $bytes[36..51], $plain, $bytes[0..7])
        } catch { throw '密码错误或备份已损坏，未写入签名。' }
        $data = [Encoding]::UTF8.GetString($plain) | ConvertFrom-Json
        if ($version -eq 'ELSIGN01') { return @{ Android = $data } }
        return $data
    } finally {
        if ($aes) { $aes.Dispose() }
        $plain.Clear()
        $key.Clear()
    }
}

function Import-SigningBackup($Directory, $Path, [securestring]$Password, $Platform, [hashtable]$Expected) {
    $payload = Read-SigningBackup $Path $Password
    $files = [ordered]@{}
    $labels = Get-SigningPlatforms $Platform
    $windowsPath = $null
    $installed = $false
    $created = @()
    try {
        foreach ($label in $labels) {
            $data = $payload.$label
            if (!$data) { throw "备份中没有 $label 签名。" }
            $store = [Convert]::FromBase64String($data.store)
            $cer = [Convert]::FromBase64String($data.certificate)
            $secret = ConvertTo-SecureString $data.password -AsPlainText -Force
            try {
                $hash = Test-SigningIdentity $label $store $secret $cer
                if ($hash -ne $Expected[$label]) { throw "$label 与原电脑证书指纹不符，已停止。" }
                $protected = $secret | ConvertFrom-SecureString
            } finally { $secret.Dispose() }
            $name = $label.ToLowerInvariant()
            $files["$name.cer"] = $cer
            $files["$name.dpapi"] = [Encoding]::ASCII.GetBytes($protected)
            if ($label -eq 'Windows') {
                $files['windows.pfx'] = $store
                $pin = [X509Certificate2]::new($cer)
                $windowsPath = "Cert:\CurrentUser\My\$($pin.Thumbprint)"
                $pin.Dispose()
                if (Test-Path -LiteralPath $windowsPath) { throw '个人证书库中已有该证书，拒绝覆盖。' }
            } else { $files['android.p12'] = $store }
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
        foreach ($name in $files.Keys) {
            $target = "$Directory\$name"
            $file = [File]::Open($target, [FileMode]::CreateNew, [FileAccess]::Write, [FileShare]::None)
            try {
                $created += $target
                $file.Write($files[$name], 0, $files[$name].Length)
            } finally { $file.Dispose() }
        }
        foreach ($label in $labels) {
            $saved = Read-SigningIdentity $Directory $label
            if ($saved.Hash -ne $Expected[$label]) { throw "$label 回读验证失败。" }
        }
        if ($windowsPath) {
            $pass = [File]::ReadAllText("$Directory\windows.dpapi") | ConvertTo-SecureString
            try {
                if (Test-Path -LiteralPath $windowsPath) { throw '个人证书库中已有该证书，拒绝覆盖。' }
                Import-PfxCertificate -FilePath "$Directory\windows.pfx" -Password $pass -CertStoreLocation 'Cert:\CurrentUser\My' -ErrorAction Stop | Out-Null
                $installed = $true
                $cert = Get-Item -LiteralPath $windowsPath
                Test-SigningCertificate $cert Windows $Expected.Windows
            } finally { $pass.Dispose() }
        }
    } catch {
        if ($installed) { Remove-Item -LiteralPath $windowsPath -DeleteKey -ErrorAction Continue }
        foreach ($target in $created) { [File]::Delete($target) }
        throw
    }
}
