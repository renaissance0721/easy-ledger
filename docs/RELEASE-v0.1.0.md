## Easy Ledger v0.1.0 预览版

第一版支持本地记账、钱包、预付充值、手续费、部分退款、回收站、模板和日周月年统计。交易详情可直接查看每笔退款和到账金额，分类报表保留自定义图标、颜色与归档状态。

### Windows x64

1. 下载 `EasyLedger-v0.1.0-windows-x64.zip`，可用 `SHA256SUMS.txt` 核对下载文件。
2. 解压整个文件夹，运行 `EasyLedger.exe`。请保留 data 文件夹与 DLL。
3. 账本保存在 `%APPDATA%\com.easyledger\Easy Ledger\ledger.sqlite`。首次体验可使用应用内的演示账本。演示数据只保留在内存中，真实记录请在本机文件模式下保存。

本次为未签名的 Windows 便携预览包。Windows 版本以 Flutter 3.50.3 的 release 引擎和 LLVM-MinGW 构建。已从解压目录启动并核对 SQLite 加载。SDK 24 项测试、Flutter 5 项测试通过。

### 当前范围

- 仅支持人民币和日常账本。数据库是未加密的本地文件。请勿公开分享真实账本，重要数据请在关闭应用后另行备份。
- Android 提供源码，构建机缺少 Android SDK，尚未产出 APK 或完成真机强杀重启验证。
- 多币种、独立账本、高级筛选、分类合并、模板使用频次排序、定时任务、云端同步和 AI 属于后续版本。
