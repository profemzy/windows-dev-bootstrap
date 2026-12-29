; The app was called WinDev Bootstrap up to 2.0.x. Its installer used that name for the folder and the uninstall
; entry, so without help the new app would be installed next to the old one.
!define OLD_NAME "WinDev Bootstrap"
!define OLD_BINARY "windev-bootstrap.exe"

Var OldKey
Var OldIndex
Var OldFolder
Var OldCommand
Var OldExitCode

; Stops the installation. Nothing of the new version has been copied yet, and reports, backups and settings are not in
; the program folder.
!macro OldAppStays
  ${If} ${Silent}
    !insertmacro WriteErrorToConsole "${OLD_NAME} could not be removed (code $OldExitCode). Uninstall it in Settings > Apps, then run this installer again.$\n"
    Abort
  ${EndIf}
  Abort "${OLD_NAME} could not be removed (code $OldExitCode). Uninstall it in Settings > Apps, then run this installer again."
!macroend

; An installation by the .exe.
!macro RemoveOldExe
  ReadRegStr $OldCommand HKLM "${WINDOWSUNINSTKEY}\${OLD_NAME}" "UninstallString"
  ${If} $OldCommand != ""
    ; "C:\...\uninstall.exe", with the quotes
    StrCpy $OldFolder $OldCommand -1 1
    ${GetParent} $OldFolder $OldFolder
    ${If} ${FileExists} "$OldFolder\uninstall.exe"
      ; The old uninstaller closes the app without asking when it is silent, so ask here.
      !insertmacro CheckIfAppIsRunning "$OldFolder\${OLD_BINARY}" "${OLD_NAME}"
      DetailPrint "Removing ${OLD_NAME}"
      ClearErrors
      ; With _?= it runs in place and we can wait for it. It then cannot delete itself.
      ExecWait '"$OldFolder\uninstall.exe" /S _?=$OldFolder' $OldExitCode
      ${If} ${Errors}
        StrCpy $OldExitCode "none"
      ${EndIf}
      ${If} $OldExitCode != 0
      ${OrIf} ${FileExists} "$OldFolder\${OLD_BINARY}"
        !insertmacro OldAppStays
      ${EndIf}
      Delete "$OldFolder\uninstall.exe"
      RMDir "$OldFolder"
    ${EndIf}
    ; Without its files, only the entry is left.
    DeleteRegKey HKLM "${WINDOWSUNINSTKEY}\${OLD_NAME}"
  ${EndIf}
!macroend

; An installation by the .msi. Its uninstall entry has a product code for a name.
!macro RemoveOldMsi
  StrCpy $OldIndex 0
  ${Do}
    EnumRegKey $OldKey HKLM "${WINDOWSUNINSTKEY}" $OldIndex
    ${If} $OldKey == ""
      ${ExitDo}
    ${EndIf}
    IntOp $OldIndex $OldIndex + 1
    ReadRegStr $OldCommand HKLM "${WINDOWSUNINSTKEY}\$OldKey" "DisplayName"
    ${If} $OldCommand == "${OLD_NAME}"
      ReadRegStr $OldCommand HKLM "${WINDOWSUNINSTKEY}\$OldKey" "Publisher"
      ReadRegDWORD $OldExitCode HKLM "${WINDOWSUNINSTKEY}\$OldKey" "WindowsInstaller"
      ${If} $OldCommand == "${MANUFACTURER}"
      ${AndIf} $OldExitCode = 1
        ReadRegStr $OldFolder HKLM "${WINDOWSUNINSTKEY}\$OldKey" "InstallLocation"
        ; Windows Installer ends a folder with a backslash.
        ${If} $OldFolder != ""
          !insertmacro CheckIfAppIsRunning "$OldFolder${OLD_BINARY}" "${OLD_NAME}"
        ${EndIf}
        DetailPrint "Removing ${OLD_NAME}"
        ClearErrors
        ExecWait '"$SYSDIR\msiexec.exe" /x $OldKey /qn /norestart' $OldExitCode
        ${If} ${Errors}
          StrCpy $OldExitCode "none"
        ${EndIf}
        ; 3010: done, and a restart is needed for a file that was in use.
        ${If} $OldExitCode != 0
        ${AndIf} $OldExitCode != 3010
          !insertmacro OldAppStays
        ${EndIf}
        ${ExitDo}
      ${EndIf}
    ${EndIf}
  ${Loop}
!macroend

!macro NSIS_HOOK_PREINSTALL
  !insertmacro RemoveOldExe
  !insertmacro RemoveOldMsi
  DeleteRegKey HKLM "Software\${MANUFACTURER}\${OLD_NAME}"
  ; The old app may have been in the folder that was chosen for the new one.
  SetOutPath $INSTDIR

  ; An upgrade copies files over the old ones, so scripts that are gone from the new version would stay, and
  ; setup would still deploy them. Only the scripts that ship with the app are here; nothing of the user's is.
  ; Asks first, as the installer does next: cancelling there must not leave the old version without scripts.
  !insertmacro CheckIfAppIsRunning "$INSTDIR\${MAINBINARYNAME}.exe" "${PRODUCTNAME}"
  RMDir /r "$INSTDIR\resources\bootstrap"
!macroend
