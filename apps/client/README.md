# Easy Ledger 双端客户端

本项目采用 Flutter 3.50.3。通过相对路径导入 `../../packages/dart_sdk`，请保留完整仓库结构。

## 检查与构建

~~~powershell
flutter pub get
flutter analyze --no-pub
flutter test --no-pub -r expanded
flutter build windows --release
flutter build apk --release
~~~

最后两条命令按目标平台选用。Windows 标准构建需要 Visual Studio 的 C++ 桌面组件和插件符号链接支持。Android 需要 JDK、Android SDK、适配的 NDK 和签名配置。现有模板使用调试签名，正式分发前应另配私有发布密钥，不得提交到仓库。

## Windows 便携预览包

v0.1.0 另有 [PowerShell 7 构建脚本](../../scripts/windows-portable.ps1)。参数 `-FlutterRoot` 指向 Flutter 3.50.3 的 SDK 根目录，`-LlvmBin` 指向 LLVM-MinGW 20261215 UCRT x64 的 bin 目录。依赖解析后从新进程运行。脚本在 build 下复制一份 flutter_tools，允许预编译 SQLite 资产在无 Visual Studio 时使用，再以 LLVM-MinGW 编译桌面启动器。系统安装的 SDK 不会被改写。这条构建路径只验证过当前依赖组合。
