Unicode true
RequestExecutionLevel user
ManifestDPIAware true
SetCompressor /SOLID lzma
!include MUI2.nsh
!include x64.nsh
!define UNINSTALL_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\EasyLedger"
Name "Easy Ledger"
OutFile "${OUTPUT}"
InstallDir "$LOCALAPPDATA\Programs\EasyLedger"
VIProductVersion "${VERSION}"
VIAddVersionKey "ProductName" "Easy Ledger"
VIAddVersionKey "FileDescription" "Easy Ledger Setup"
VIAddVersionKey "LegalCopyright" "Easy Ledger"
VIAddVersionKey "FileVersion" "${VERSION}"
!define MUI_ABORTWARNING
!define MUI_WELCOMEPAGE_TEXT "将为当前用户安装 Easy Ledger。请先关闭正在运行的旧版本。$\r$\n$\r$\n首次运行会备份并升级旧账本。旧版程序无法直接打开升级后的账本。"
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "SimpChinese"
!uninstfinalize '"${PWSH}" -NoProfile -ExecutionPolicy Bypass -File "${SIGNER}" -File "%1"' = 0
Function .onInit
  ${IfNot} ${RunningX64}
    MessageBox MB_ICONSTOP "请使用 64 位 Windows。"
    Abort
  ${EndIf}
FunctionEnd
Section
  SetShellVarContext current
  SetOutPath "$INSTDIR"
  File /r "${SOURCE}\*"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateShortCut "$SMPROGRAMS\Easy Ledger.lnk" "$INSTDIR\EasyLedger.exe"
  CreateShortCut "$DESKTOP\Easy Ledger.lnk" "$INSTDIR\EasyLedger.exe"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayName" "Easy Ledger"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayIcon" "$INSTDIR\EasyLedger.exe"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoModify" 1
  WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoRepair" 1
SectionEnd
Section "Uninstall"
  SetShellVarContext current
  Delete "$SMPROGRAMS\Easy Ledger.lnk"
  Delete "$DESKTOP\Easy Ledger.lnk"
  DeleteRegKey HKCU "${UNINSTALL_KEY}"
  !include "${UNINSTALL_FILES}"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
SectionEnd
