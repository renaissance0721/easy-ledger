# 迁移 Android 和 Windows 发布签名

在两台 Windows 电脑上使用 PowerShell 7.2 或更高版本，在仓库根目录操作。使用实际打包的 Windows 账户。迁移签名不会安装 Flutter、JDK、Android SDK、NSIS 或 osslsigncode。

## 原电脑导出

~~~powershell
pwsh -NoProfile -File .\scripts\export-signing.ps1 -Platform Both
~~~

按提示输入两次独立的长密码（至少 16 个字符）。看到“备份完成并已回读验证”后，从 `%LOCALAPPDATA%\EasyLedger` 复制生成的 `Both-*.elsign` 到可信 U 盘。保留一份离线备份，密码单独保管。不要上传私钥、备份或密码。

从原电脑另行记录两个证书的 SHA-256 指纹，供新电脑核对。指纹可在导出窗口查看，也可重新查询。

~~~powershell
Get-FileHash "$env:LOCALAPPDATA\EasyLedger\signing\*.cer" | Format-List Path,Hash
~~~

## 新电脑导入

先更新代码，将下方示例路径替换为实际文件。按提示输入原电脑的证书指纹和备份密码。

~~~powershell
git pull --ff-only
pwsh -NoProfile -File .\scripts\import-signing.ps1 -Backup 'E:\Both-年月日-时分秒.elsign' -Platform Both
~~~

| 新电脑情况 | 导入参数 | 可用备份 |
|---|---|---|
| 两套签名都没有 | `-Platform Both` | Both |
| 已有 Android，只需 Windows | `-Platform Windows` | Both 或 Windows |
| 只需 Android | `-Platform Android` | Both 或 Android，含旧版 |

导出也可使用相同的三个平台参数。两个脚本都默认选择 Both。若已存在目标文件或同一 Windows 个人证书，导入会停止。请先核实已有签名，不要删除原文件或重新运行初始化脚本。

导入会校验指纹、私钥签名和证书验签，在 `%LOCALAPPDATA%\EasyLedger\signing` 恢复选中的密钥库和证书，并用本机 DPAPI 重新保护密钥库密码。Windows 证书和私钥会导入 `Cert:\CurrentUser\My`，不会修改受信任根证书。自签名证书仍可能触发系统信任提示。

## 验证和维护

导入后在新电脑重新查询证书指纹，与原电脑逐项核对。打包环境就绪后可运行 `pwsh -NoProfile -File .\scripts\release.ps1 -Target Both`。仅打包一个平台时用 Android 或 Windows。保留原电脑签名，直到新电脑打包成功并完成备份。

Android 单端备份沿用 ELSIGN01，Windows 和双端使用 ELSIGN02。两版均使用 PBKDF2-HMAC-SHA256（600000 次迭代）和 AES-256-GCM。旧的 [Android 脚本](ANDROID_SIGNING.md) 仍可使用。

运行 `pwsh -NoProfile -File .\scripts\test-android-signing.ps1 -IncludeWindows` 可在有 JDK 的 Windows 环境测试迁移。测试在当前用户个人证书库创建临时代码签名证书，验证 Authenticode 签名后清理测试证书和密钥。
