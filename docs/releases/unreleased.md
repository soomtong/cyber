# 0.5.18 이후 변경 (미릴리스)

0.5.18(2026-12-30) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의
원본이다. 사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다. 전체
발견 이슈 표는 `docs/study/10-findings-register.md`에, 컴파일러 한계의 결정은
`docs/decisions/project_compiler_limits.md`에 있다.

## 설치

- Windows 설치 프로그램 `cyber-windows-x64-setup.exe`를 릴리스에 더한다. `C:\Program Files\cyberscript`에 설치하고 시스템 PATH에
  더한다(`docs/decisions/project_windows_installer.md`).
- Windows zip과 설치 프로그램에 언어 서버 `cyber-lsp.exe`를 넣는다.

## 언어

- `use { cos, pi } from 'math'`로 모듈의 이름을 바로 가져온다. 함수는 오버로드 전체가 오고 상수 · 전역 · 타입 · 템플릿도
  된다. 그 모듈이 선언한 이름만 가져온다. `from`은 이 자리에서만 키워드다. 서로 가져오는 모듈도 된다.
- `use` 문의 잘못된 첫 토큰 문구가 'Expected a name, `{` or `*` after `use`.'로 바뀌었다. `from ... import` 안내 문구도
  새 문법을 알려 준다.

## 수정

- 세션(REPL)에서 실패한 입력의 `use` 별칭이 다음 입력에 남지 않는다(N-289). 전에는 그 이름을 읽으면 'switch on corrupt
  value' panic이나 'Internal error'가 났다.
