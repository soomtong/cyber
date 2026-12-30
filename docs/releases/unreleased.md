# 0.5.18 이후 변경 (미릴리스)

0.5.18(2026-12-30) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의
원본이다. 사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다. 전체
발견 이슈 표는 `docs/study/10-findings-register.md`에, 컴파일러 한계의 결정은
`docs/decisions/project_compiler_limits.md`에 있다.

## 설치

- Windows 설치 프로그램 `cyber-windows-x64-setup.exe`를 릴리스에 더한다. `C:\Program Files\cyberscript`에 설치하고 시스템 PATH에
  더한다(`docs/decisions/project_windows_installer.md`).
- Windows zip과 설치 프로그램에 언어 서버 `cyber-lsp.exe`를 넣는다.
