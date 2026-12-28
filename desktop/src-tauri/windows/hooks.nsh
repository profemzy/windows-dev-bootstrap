; An upgrade copies files over the old ones, so scripts that are gone from the new version would stay, and
; setup would still deploy them. Only the scripts that ship with the app are here; nothing of the user's is.
!macro NSIS_HOOK_PREINSTALL
  ; Asks first, as the installer does next: cancelling there must not leave the old version without scripts.
  !insertmacro CheckIfAppIsRunning "$INSTDIR\${MAINBINARYNAME}.exe" "${PRODUCTNAME}"
  RMDir /r "$INSTDIR\resources\bootstrap"
!macroend
