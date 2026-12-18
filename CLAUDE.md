# CLAUDE.md

Cyber 언어 fork(soomtong/cyber). 목표는 Python · Perl · Shell 스크립트를 대신하는 스크립트 CLI이고, 백엔드는 바이트코드
VM 하나다(C · LLVM · JIT 없음, `docs/decisions/project_direction.md`). Zig 0.17.1 + C(`src/vm.c`).

이 파일은 지도다. 상세는 적지 않고 어디를 읽을지만 가리킨다. 큰 문서는 통째로 읽지 말고 `rg`로 절을 찾아 읽는다.

## 세션 시작

1. `HANDOFF.md`: 진행 중인 일과 다음 할 일(짧게 유지, 끝난 항목은 `docs/history/`로)
2. `MEMORY.md`: 주제별 핵심 결정 한 줄 요약
3. 필요한 결정만 `docs/decisions/INDEX.md`에서 찾아 본문을 연다

## 빌드 · 테스트

`task`로 목록을 본다. 자주 쓰는 것:

- `task build` / `task build:release`: `zig-out/bin/cyber` (Debug / ReleaseSafe)
- `task test`: 전체 테스트. `task test FILTER=control_flow/`처럼 거른다
  - behavior 케이스 이름은 `src/test` 아래 경로(`control_flow/switch_range_open_error.cy`), 예제는 `examples/happy.cy`
  - 맞는 이름이 없으면 0개를 돌리고 통과한다. 필터 오타에 주의
  - 통과해도 Zig 0.17.1은 `failed command: ...`를 찍는다. 판단은 종료 코드와 `Tests passed: n/m`로
  - 누수는 테스트 실패다(`leaked N blocks in <path>`)
- `task test:lib`: C API(`src/include/cyber.h`) 테스트
- `task verify` (`src/tools/verify.sh`): src를 바꾼 커밋 전 17단계, 약 1시간. 도는 동안 src를 고치지 않는다
- `docs/api.json`은 커밋되는 생성물이다. API를 바꾸면 `zig-out/bin/cyber docs/gen-api-json.cy`로 다시 만든다
- `.zig-cache/o`를 부분 삭제하지 않는다. 정리는 `task clean`으로만

## 소스 지도 (`src/`)

| 단계 | 파일 |
| --- | --- |
| 진입 | `main.zig`(CLI), `cli.zig`, `lib.zig` · `capi.zig`(C API), `lsp_main.zig` · `lsp/` |
| 앞단 | `tokenizer.zig`, `parser.zig`, `ast.zig` |
| 심볼 · 타입 | `sym.zig`, `types.zig`, `module.zig`, `template.zig` |
| 의미 분석 | `sema.zig` + `sema_*.zig` 13개(빌림 `sema_borrow`, 이동 `sema_move`, 별칭 `sema_alias` 등) |
| 컴파일 타임 | `cte.zig`, `ct_inline.zig` |
| IR · 코드 생성 | `ir.zig`(트리 IR), `codegen.zig`(드라이버), `mir.zig` · `mir_*.zig`(중간 IR, 기본 경로), `inline_policy.zig`, `bc_emit.zig`(공용 방출기), `bc_gen.zig`(트리 순회와 그 레지스터 할당, `-Dmir=false`일 때와 함수 단위 대체, 삭제 예정), `bytecode.zig`, `chunk.zig`, `compiler.zig` |
| VM | `vm.zig`, `vm.c` · `vm.h`, `heap.zig`, `value.zig`, `thread.zig`, `worker.zig`, `mem_account.zig` |
| 내장 모듈 | `builtins/`(`core` · `cy` · `meta` · `c`), 각 `.cy` 선언 + `.zig` 구현 |
| 표준 모듈 | `std/`(`os` · `io` · `json` · `regex` · `peg` · `time` · `random` · `path` · `net` · `http` · `retry` ...) |
| 포매터 | `format.zig`, `format_cli.zig` |
| 테스트 | `test/`(behavior `.cy` 케이스), `behavior_test.zig`, `lib_test/`, `trace_test.zig` |
| 도구 | `tools/`(퍼저 · 생성기 · `verify.sh`) |

`sema.zig`는 분할됐다. 옛 함수 이름은 `rg -n "fn name" src`로 찾는다.

## 문서 지도 (`docs/`)

- `docs.md`: 언어 매뉴얼(9천 줄 이상). `rg -n '^#' docs/docs.md`로 절을 찾는다
- `dev-notes.md`: 작업 방식 · 릴리스 절차 · 테스트 요령 · 구현 함정. 해당 작업 전에 그 절을 읽는다
- `agent-guide.md`: 코딩 에이전트용 Cyber 작성 안내(`cyber doc`에 내장)
- `decisions/`: 설계 결정 153개. 색인은 `decisions/INDEX.md`
- `study/`: 내부 구조 학습 가이드. 발견 이슈 F-번호는 `study/10-findings-register.md`
- `specs/`: 큰 설계(Zig 0.17, 제너레이터 · fiber, LSP)
- `releases/`: 버전별 노트, 미릴리스 변경은 `releases/unreleased.md`
- `history/`: 지난 HANDOFF 원문(`handoff-archive-*.md`), 재설계 역사

## 작업 규칙

- 사용자에게 보이는 수정 · 언어 제약은 `docs/releases/unreleased.md`와 `docs/docs.md`에 남긴다
- 새 결정은 `docs/decisions/project_<주제>.md`로 쓰고 `decisions/INDEX.md`에 한 줄을 더한다
- 1.0 전이라 깨지는 변경을 허용한다. 구멍은 경고 단계 없이 바로 오류로
- 예제에서 마찰이 나면 우회하지 말고 spec · std를 고친다
- 새 표준 모듈은 Rust · Zig · Nim · Python을 비교한 뒤 구현한다
- 구현 하나마다 서브에이전트 코드 리뷰를 받고 반영한다
- 사용자 영향 변경은 tars-agent 프롬프트 · 스펙 문서와 cyber.nvim(tree-sitter 문법은 `exts/tree-sitter`)에도 반영한다
- 문서의 오류 · panic 문구는 '...'로 감싼다
- 의미 있는 diff는 묻지 않고 커밋한다. push는 지시가 있을 때만
- 넓은 코드 탐색은 Explore 서브에이전트에 맡기고 결론만 받는다
