# 迁移 Android 发布签名

如需同时迁移 Windows 签名或只补装 Windows 证书，请使用[双端迁移工具](SIGNING.md)。

适用于两台 Windows 电脑和 PowerShell 7.2 以上版本。在仓库根目录执行命令。请使用以后负责打包的 Windows 账户。迁移只涉及 Android，不会更换 Windows 签名。

## 原电脑

运行导出脚本，按提示输入两次独立的备份密码。建议用密码管理器生成并保存至少 20 位随机密码。

~~~powershell
pwsh -NoProfile -File .\scripts\export-android-signing.ps1
~~~

脚本会核对私钥和证书，在 `%LOCALAPPDATA%\EasyLedger` 下创建带时间戳的 `.elsign` 文件。记录窗口中显示的 SHA-256 证书指纹。也可以在原电脑重新查询指纹。

~~~powershell
(Get-FileHash "$env:LOCALAPPDATA\EasyLedger\signing\android.cer").Hash
~~~

用可信的 U 盘将备份带到新电脑，另行核对指纹。请勿把备份或密码放入 Git、聊天记录或命令行参数。保留原机签名和一份安全的离线备份。忘记备份密码时，可在仍能打包的原电脑上重新导出。

## 新电脑

先更新代码。将示例路径改为实际文件路径，按提示粘贴从原电脑获得的 64 位证书指纹，再输入备份密码。

~~~powershell
git pull --ff-only
$fingerprint = Read-Host '原电脑证书 SHA-256'
pwsh -NoProfile -File .\scripts\import-android-signing.ps1 -Backup 'E:\Android-年月日-时分秒.elsign' -Fingerprint $fingerprint
~~~

导入脚本先验证备份、私钥和指纹，再将原始 `android.p12` 和 `android.cer` 写入 `%LOCALAPPDATA%\EasyLedger\signing`。它用当前 Windows 账户的 DPAPI 重新生成 `android.dpapi`，读回文件并执行签名和验签。若已有同名文件，脚本会拒绝覆盖。请先核实已有签名，切勿直接删除或重新生成。

看到“已导入并验证 Android 签名”后，核对指纹。配置好项目所需的 Flutter、JDK 和 Android SDK 后，可单独打包 Android。若没有 D 盘，请通过 `-WorkRoot` 指定可用的工作目录。

~~~powershell
pwsh -NoProfile -File .\scripts\release.ps1 -Target Android
~~~

## 维护

备份格式版本 1 使用 PBKDF2-HMAC-SHA256（600000 次迭代、16 字节随机盐）派生 256 位密钥，使用 AES-GCM 加密并校验。备份包含原始密钥库、证书和原密钥库密码。迁移无需传输原机的 DPAPI 文件。

在有 JDK 的 Windows 环境运行 `pwsh -NoProfile -File .\scripts\test-android-signing.ps1` 可用临时密钥测试导出、恢复、密码错误、指纹错误、备份损坏及防覆盖行为。
