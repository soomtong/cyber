# `meta.load`의 읽기 범위와 `deny_ffi` (2026-12-11)

상태: 구현됨. findings `docs/study/10-findings-register.md` O-14(08장 E7). 관련 결정
`project_embedding_module_allowlist.md`, `project_deny_ffi.md`.

## 배경

`meta.load(path)`는 컴파일 타임에 메인 소스 폴더를 기준으로 파일을 읽어 문자열 상수로 준다(`src/builtins/meta.zig`
`load_`). 이때 경로를 거르지 않아 `meta.load('/etc/hosts')`와 `..`가 통했다. `deny_raw_ptrs` · `deny_spawn` ·
`deny_ffi`를 모두 켠 호스트에서도 읽혔다. deny 셋은 구문을 하나씩 막을 뿐이라 컴파일 타임 I/O라는 효과를 몰랐다. 메모리
안전이 아니라 권한의 구멍이다.

비교: Rust `include_str!`은 경로를 막지 않는다(빌드는 신뢰 경계 안). Zig `@embedFile`은 패키지 루트 밖을 거절한다.
Deno는 파일 읽기를 `--allow-read` 권한으로 묶는다.

## 결정

1. 경로는 메인 소스 폴더 아래여야 한다(Zig `@embedFile`과 같은 규칙). 절대 경로, 폴더 위로 올라가는 `..`, 폴더 밖을
   가리키는 심볼릭 링크는 컴파일 오류 '`meta.load` reads files under the directory of the main source. `/etc/hosts`
   leaves it. Copy the file next to the script, or pass its contents to the script.'다.
   - 경로를 글자로 먼저 보고(`pathStaysInside`), 그다음 두 real path를 비교한다. 루트가 구분자로 끝나면(`/`, `C:\`)
     접두사만 본다.
   - real path가 없는 플랫폼(wasi, `error.OperationUnsupported`)은 글자 검사만 한다. 그 밖의 real path 실패는 링크
     검사가 꺼지지 않게 컴파일 오류로 한다.
   - Windows의 `C:foo`는 글자 검사를 지나고 real path 비교가 막는다.
2. `deny_ffi`를 켜면 스크립트 chunk의 호출은 컴파일 오류 '`meta.load` is not allowed. The host disabled C FFI for this
   script (`deny_ffi`), ...'다. `deny_ffi`는 이미 "호스트 프로세스의 권한에 닿는 길"(extern, `use c`, `cy.VM`)을 막는
   설정이라 새 설정을 만들지 않았다. 내장 모듈의 호출은 막지 않는다(지금 쓰는 곳은 없다).
3. 파일이 없는 경우 등 읽기 실패는 Zig 오류 trace 대신 '`meta.load` cannot read `x`: FileNotFound.' 컴파일 오류다.
4. 가져온 모듈 안에서도 기준은 메인 소스 폴더다. uri가 절대 경로가 아니면(라이브러리 호스트의 `scripts/turn.cy`, URL,
   `main`) 'Cannot determine root path.'다. 전에는 `openDirAbsolute`의 단언이 Debug · ReleaseSafe 호스트를 멈췄다.

## 남은 것

- 경로를 제한해도 라이브러리 호스트에서는 uri 폴더(`/tmp/turn.cy`면 `/tmp`) 아래 파일을 읽을 수 있다. 신뢰하지 않는
  스크립트를 돌리는 호스트는 `deny_ffi`를 켠다(docs.md "Denying C FFI").
- 검사와 읽기가 경로를 따로 연다. 그 사이에 링크가 바뀌는 경쟁(TOCTOU)은 다루지 않는다. 컴파일하는 쪽의 파일 시스템은
  스크립트가 바꿀 수 없다.
- 하드 링크는 잡지 못한다.
