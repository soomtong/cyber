# 정적 타입 스크립트에서 범용 언어로: 필요한 것

작성일 2026-12-14. 상태: [검토] 검토만 했다. 사용자가 2026-12-14에 Cyber 같은 정적 타입 스크립트가 범용 언어로 가려면
무엇을 더해야 하는지 검토해 달라고 했고, 결론을 결정 문서로 남기기로 했다. 항목마다 착수는 따로 결정한다.

## 질문

정적 타입 스크립트 언어가 범용 언어로 발전하려면 무엇을 더해야 하는가.

## 결론

언어 기능보다, 여럿이 큰 프로그램을 오래 유지하게 해 주는 주변 장치가 먼저다. Cyber의 언어 쪽(타입, error set, 동시성,
borrow)과 std는 이미 범용에 가깝다. 비어 있는 것은 의존성 관리, 툴체인 명령, 큰 프로그램의 컴파일 캐시, 1.0 안정성
약속이다.

범용화 압력은 세 번째 용도(서버, `project_backend_server.md`)에서 오므로 그 일정에 맞춰 연다. 기준은 스크립트의
장점(빠른 시작, 빌드 단계 없음, shebang 한 줄)을 지키는 것이다.

## 선례

| 언어 | 갈림길 | 결과 |
| --- | --- | --- |
| Lua | 임베딩 언어로 남음, 패키지(LuaRocks)는 코어 밖 | 게임과 설정에는 최고, 범용 생태계는 갈라짐 |
| Python | 큰 표준 라이브러리, PyPI(2003) · pip(2008) | 생태계가 범용으로 끌어올림 |
| Go | `go fmt` · `go test` · `pprof` · 단일 바이너리, modules(1.11, 2018) | 도구로 빠르게 범용화 |
| Dart | 웹 스크립트(2011) → Flutter, VM · JIT · AOT, pub | 용도 하나가 생태계를 만듦 |
| Deno | URL import로 시작 → import map · lockfile · JSR · npm 호환 | URL import만으로는 버전 관리와 중복 제거가 안 됨 |
| AngelScript, Squirrel | 정적 · 반정적 임베딩 언어 | 패키지와 도구 없이 호스트 안에 머묾 |

Cyber와 가장 가까운 것은 Deno(URL import라는 같은 출발점)와 Go(툴체인)다.

## 축별 현재와 빈 곳 (2026-12-14, 0.5.11)

| 축 | 있는 것 | 빈 곳 |
| --- | --- | --- |
| 모듈 · 패키지 | `use 'path.cy'`, URL import와 캐시(`src/cli.zig`) | manifest, 버전, lockfile(내용 해시), 의존성 해석, 워크스페이스. `project_std_gap_js_numpy.md`는 "npm · 패키지 매니저: URL import만, 범위 밖인지 사용자 결정"으로 남김 |
| 배포 | `cyber` 하나에 std 내장, Linux · macOS · Windows 번들 | 스크립트 + VM 단일 실행 파일, 컴파일 캐시(`project_precompiled_bytecode.md` 후보 2 · 3) |
| 큰 프로그램 컴파일 | core · std 본문은 닿을 때만 검사 | 사용자 소스는 실행할 때마다 전부 검사. 모듈 단위 캐시 없음 |
| 안정성 | 결정 문서, 릴리스 노트, 매뉴얼 | 1.0 호환 약속, 폐기 절차(edition 꼴), std semver |
| 타입 시스템 | 템플릿 · infer 파라미터 · trait · 동적 디스패치 · error set · optional chaining · newtype · borrow | 템플릿 오류가 인스턴스화 시점에 나옴(정의 시점 trait 제약 검사), named parameters는 계획에서 뺐다(옵션 struct 관용구, 2026-12-31) |
| 메모리 · 동시성 | ARC, 스레드 끝 순환 탐지, fiber, `scope`, `spawn` | 장기 실행 중 순환 회수 없음(weak reference는 뺌), 스레드 간 공유 메모리 · 채널은 결정으로 뺌 |
| 도구 | LSP, `cyber fmt`, `cyber doc`, REPL, std `test`, 누수 = 테스트 실패 | CLI 명령은 `eval` · `compile` · `fmt` · `doc` · `help` · `version` · `repl`뿐(`src/main.zig` `Command`). `cyber test` 실행기, 디버거(DAP), 프로파일러, 커버리지 없음 |
| 표준 라이브러리 | os · io · json · regex · peg · http 클라이언트 · net · csv · toml · compress · hash · url · time · glob · binary 등 | HTTP 서버, DB(SQLite · PostgreSQL), 안전한 난수 토큰 · UUID 같은 서버 보조(SHA-256 · HMAC은 `hash`에 있음) |
| 상호 운용 | `#[extern]` FFI, `cbindgen.cy`, C API, `#[bind]` | WASM 타깃(`project_drop_wasm_freestanding.md`로 뺌) |
| 성능 | 레지스터 VM, 인라인 | JIT · AOT 없음(`project_jit_gate.md`) |

## 우선순위 제안

1. 의존성 관리 최소형(Go modules · Deno import map 꼴). 중앙 레지스트리를 두지 않고 git URL + 태그 + 내용 해시로
   의존성을 가리키며, `toml` manifest와 lockfile을 쓴다. manifest가 있는 디렉터리에서만 `use name`이 manifest를 거쳐
   해석된다. 파일 하나짜리 스크립트에는 manifest를 요구하지 않는다.
2. 툴체인 명령. 세 가지를 더한다.
   - `cyber test`: 테스트 찾기, 필터, 누수 검사를 한다.
   - `cyber bench`와 샘플링 프로파일러: pc 표본을 쓴다. JIT 관문의 측정 도구가 된다.
   - 디버거(DAP): 검사점과 pc → 줄 표를 재사용하고, LSP와 같은 편집기 통합을 쓴다.
3. 큰 프로그램의 시작 비용. 모듈 단위 컴파일 캐시(`.pyc` 자리)와 단일 실행 파일 번들을 만든다. 순서는
   `project_precompiled_bytecode.md`의 후보 순서와 같다. 캐시 단위는 중간 IR 계획(`project_mid_ir.md` 5단계)과 함께
   본다.
4. 1.0 안정성 정책. 패키지 생태계를 여는 순간 깨지는 변경의 비용이 남의 코드로 옮겨 간다. 그래서 1번을 시작할 때 언어
   버전 표기, 폐기 절차, std semver를 함께 정한다.
5. 서버에 걸리는 장기 실행 메모리. 다음 셋 중에서 고른다(`project_ref_cycles.md`, `project_backend_server.md`의 재시작
   안전망).
   - 실행 중에 순환을 수집한다(CPython 세대별 순환 GC 꼴).
   - weak reference를 다시 검토한다.
   - 지금처럼 "순환은 버그"로 두고 개발과 CI에서 잡는다.

## 관련

- `project_direction.md`(세 용도와 우선순위), `project_backend_server.md`
- `project_precompiled_bytecode.md`, `project_mid_ir.md`, `project_jit_gate.md`
- `project_planned_features.md`(남긴 계획 · 뺀 계획)
