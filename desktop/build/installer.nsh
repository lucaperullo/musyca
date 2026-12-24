; electron-builder asks PowerShell whether Musyca is still running, many times during one update. That takes
; seconds, and on Windows on ARM the answer sometimes never came. This asks Windows itself.
!macro customCheckAppRunning
  StrCpy $R1 0
  ${do}
    ${nsProcess::FindProcess} "${APP_EXECUTABLE_FILENAME}" $R0
    ${if} $R0 != 0
      ${exitdo}
    ${endif}
    ${if} $R1 == 0
    ${andifnot} ${isUpdated}
      ${if} ${Cmd} `MessageBox MB_OKCANCEL|MB_ICONEXCLAMATION "$(appRunning)" /SD IDOK IDCANCEL`
        Quit
      ${endif}
    ${endif}
    ; An update was started by Musyca itself, which is closing and gets the time for it.
    ${ifnot} ${isUpdated}
    ${orif} $R1 > 8
      ${nsProcess::KillProcess} "${APP_EXECUTABLE_FILENAME}" $R0
    ${endif}
    ; What is still there now belongs to somebody else who uses this computer, and is in nobody's way.
    ${if} $R1 > 16
      ${exitdo}
    ${endif}
    IntOp $R1 $R1 + 1
    Sleep 400
  ${loop}
  ; Its player ends with it, or now.
  ${nsProcess::KillProcess} "musyca-core.exe" $R0
  ${if} $R0 == 0
    Sleep 400
  ${endif}
  ${nsProcess::Unload}
!macroend
