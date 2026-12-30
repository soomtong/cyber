# Windows 설치 프로그램

상태: 구현(2026-12-30). 스크립트는 `packaging/windows/cyber.iss`.

- Inno Setup 6으로 만든다. 스크립트 한 파일이고 GitHub의 `windows-2022` 러너에서 바로 쓴다(없으면 choco로 설치). MSI(WiX)는
  배포 관리 도구가 필요하다는 요청이 생기면 본다.
- `C:\Program Files\cyberscript`에 `cyber.exe`, `cyber-lsp.exe`, `LICENSE`를 넣고 그 폴더를 시스템 PATH에 더한다. 관리자 권한이 필요하다(사용자
  지시). 설치 폴더는 고르지 못한다. PATH에 오르는 폴더라 관리자만 쓸 수 있어야 하고, 공용 폴더를 고르면 제거할 때 원래 있던
  PATH 항목까지 빠진다.
- PATH는 `REG_EXPAND_SZ`로 다시 쓰고 다른 항목은 그대로 둔다. 읽지 못하면 쓰지 않는다. 제거하면 설치 폴더 항목만 뺀다.
- `cyber-lsp`는 Windows 실행을 확인한 뒤(2026-12-30) 넣었다. 서버는 `cyber`와 같은 버전이어야 해서 함께 설치한다.
- 코드 서명은 하지 않는다. Windows가 알 수 없는 게시자라고 경고할 수 있다.
- zip 자산(`cyber-windows-x64.zip`)도 두 실행 파일을 담아 낸다.
- 관리자 권한 없이 시험할 때는 `/DPrivileges=lowest /DEnvRoot=HKCU /DEnvKey=...`로 컴파일해 가짜 PATH 값을 고치게 한다.
