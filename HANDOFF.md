# HANDOFF (2026-12-20): MIR 1단계 마감 뒤 열린 결함 정리

진행 중인 일과 다음 할 일만 적는다. 끝난 항목의 원문은 `docs/history/handoff-archive-2026-12.md`(맨 끝 절이 2026-12-18에 옮긴
MIR 1단계 · 인라인 완료 절). 작업 방식 · 릴리스 · 테스트 요령 · 구현 함정은 `docs/dev-notes.md`, 결정은 `docs/decisions/INDEX.md`, 발견
이슈는 `docs/study/10-findings-register.md`(6절에 N-1 ~ N-119).

## 목표

Cyber fork를 Python · Perl · Shell 대체 스크립트 CLI로 다듬는다. 0.5.11을 냈다(2026-12-14). 다음 순서는 사용자
결정(2026-12-13): 새 예제 범주.

## 현재 브랜치

`master`, origin과 같음(push는 지시 때만). 0.5.12를 냈다(2026-12-19, 태그 `c6c4e671`, `build-599-c6c4e67`, Latest). 기록은
`project_fork_release_ci.md` 끝. 그 뒤 M5 · 열린 결함 정리 · PR #13 · N-109~N-119가 master에 있고 아직 릴리스 전
(`docs/releases/unreleased.md`).

## 현재 상태

- 최근 릴리스 0.5.12(2026-12-19, 태그 `c6c4e671`, `build-599-c6c4e67`, Latest). 기록은 `project_fork_release_ci.md` 끝.
- cyber.nvim `a55834d` push함, tars-agent `ad9fa43` push함. cyber.nvim `task test`의 health 검사 'an older cyber-lsp is a warning'
  하나가 이 변경 전에도 실패함(원인 미조사).

## 완료된 작업 (2026-12-18: MIR 기본 전환)

계획 8절 "남은 복사 줄이기" · "기본 전환", 결정 `project_mid_ir.md` "진행" 끝.

- [x] `efc4409b` 남은 복사 줄이기(파라미터 묶음의 단일 포인터 배치, 인라인 인자를 매개변수에 바로, 필드 하나 struct `init`)
- [x] 컴파일 시간 진단: 트리 대비 startup +9.4%(`use os` + `print(1)` 9.1 → 9.9 ms), `cyber compile` port_scanner +37%, fmt +26%.
  더 든 시간이 내리기 · 배정 · 합치기 · 방출에 고루 퍼져 5%는 미세 최적화로 닿지 않는다. 빈 `goto` 블록 정리는 블록 30% 감소에
  시간 ±1%라 버림
- [x] 사용자 결정: 1단계 예산을 startup +10% 이하로 조정, `-Dmir`를 기본으로(`build.zig`). 트리는 `-Dmir=false`. verify에 17단계
  (`-Dmir=false` ReleaseSafe 시험)를 더함. `functions/call_dest_address.cy`는 64비트에서만. 17단계 전 16단계 통과, wasm behavior
  1,509 통과. Fable 리뷰: 코드 결함 없음(할당 실패 퍼즈 crash 0 · leak 0 포함), 시험 공백과 낡은 문서를 반영

## 완료된 작업 (2026-12-18: wasm32 덮기, `36e4439c`)

- [x] `mir_lower.isWord`(8 또는 `ptr_bytes`)로 포인터 · 빌림 · 함수 포인터 · zero-union 판정을 넓힘, 위 절반 포인터 필드의 `p.*`
  (`mir_bc.locate`), 포인터 → 정수 `zext`. wasm 대체 675 → 0(코퍼스 전체에서 네이티브와 같은 2개)
- [x] 드러난 N-99(트리 · MIR 공통): 4바이트 포인터 비교 · `is_zero` · `UnwrapNZ`가 레지스터 위 절반까지 봄. `pushCmp` zext,
  `bc_emit.push_is_zero`, VM `(uintptr_t)`. `memory/move_scope.cy`가 wasm MIR에서만 실패해 찾음
- [x] 시험: 네이티브 `task test`, 예제 67개 정규화 바이트코드 HEAD와 같음, wasm MIR · `-Dmir=false`의 behavior(1,510) · cli · lib ·
  trace 통과
- [x] Fable 리뷰: 새 결함 없음(오염 VM으로 위 절반 소비자 전수 확인). 반영: VM `ReleaseOpt`도 `uintptr_t`, `@unsafeCast(int, p)`가
  모든 포인터를 `zext`, `const_16` 서술 바로잡음(칸 전체를 씀, 부분 쓰기는 `const_32`와 호스트 반환)
- [x] `task verify` 17단계 통과(`dee91285`)

## 다음 할 일 (MIR)

계획 4절 "1단계 마감 마일스톤"(사용자 지시 2026-12-18: 마일스톤에 리팩토링을 넣어 진행). 기록은 계획 8절 끝.

- [x] M1 `ffc30e99` 드라이버 `codegen.zig`, 인라인 정책 `inline_policy.zig`
- [x] M2 `75ee2136` 트리 레지스터 할당 층을 `bc_emit.zig` → `bc_gen.zig`
- [x] M3 `6bb25865` MIR 주석이 트리 함수 대신 규칙을 적음
- [x] M1 ~ M3 `task verify` 17단계 통과, Fable 리뷰 반영(`Block`을 `bc_emit`로 되돌림, 주석 정확도). M5 때 지울 목록은 계획 8절 끝
- [x] M4 'large operand before a call' 대체 제거(`2f05d0ad` · `5aac719c` · 뒤 커밋). 코퍼스 대체 0(프레임 한도 대체 제외)
- [x] M4c `58d8e79c` · `4e0774df`: 호출을 가로지르는 지역도 분석, 인자 칸 예약(`PendingSlot`), 배정 정책 넷을 차례로 시도
  (`mir_bc.policies`). 알려진 꼴에서 'frame too large' 대체 0(트리도 거부하는 것만 남음). Fable 리뷰 반영(실행 차이 0, 예약 ·
  주소 지역 규칙의 회귀를 정책 시도로). 기록은 계획 8절 끝 "1단계 마감 M4c · M4b"
- [x] M4b B1 ~ B5 `acfa7f09`: never 식 · 크기 0 값은 MIR로, 몸체 없는 마지막 case · `else` 앞 case와 `cunion` · `[..N]T`의 `==`는
  sema 오류. 시험 6개. Fable 리뷰 반영(`^P{.., y=panic()}` crash 고침, 재시도 경로 시험 `call_frame_policy_1` · `_2`)
- [x] M4b 감사(2026-12-19): 112곳을 갈래마다 가름. 닿는 것(`func_ptr` 0 상수, `&[..N]T` → `Ptr[T]`, 호출 아닌 `never` 값,
  크기 0 값, trace 없는 빌드의 망라 `switch` 끝)은 덮고 시험 8개. Fable 리뷰 반영. 코퍼스 1,787개의 대체는 trace 있는 · 없는 빌드
  모두 n85 재현 둘(트리도 실패)과 트리도 거부하는 'frame too large'만. 기록은 계획 8절 끝 "M4b 감사"
- [x] n85 `0a58d3f7`(N-85): 람다가 잡은 `^T` · 빌림에 대입 · 그 변수 자체의 빌림을 sema 오류로(값 캡처와 같은 규칙), `setCaptured`
  IR 삭제. 시험 5개. Fable은 한도(12-20 15시 초기화)라 기본 모델 서브에이전트 리뷰 2회 반영(필드 기본값 람다의 전역 대입 회귀,
  `switch n:` · `&OpaqueFunc` 인자의 잡은 값은 사본으로 읽음). 원하면 한도 뒤 Fable 리뷰를 한 번 더
- [x] M5 트리 삭제 `8086228f`(2026-12-20): `bc_gen.zig` · `-Dmir` · verify 17단계 · `test_config.mir` · `chunk.zig` 트리 상태를
  지움. `error.MirUnsupported`는 'Internal error: the code generator does not cover ...'(가장 안쪽 노드), 모든 정책이 넘치는
  프레임은 'too large' 컴파일 오류. 감사가 놓친 `.extern_` 몸체(`#[extern] fn`)를 MIR로. `task test` 통과, 코퍼스 1,800개
  Debug · ReleaseSafe 내부 오류 0. 기록은 계획 8절 끝 "M5"
  - [x] `task verify` 16단계 통과, 기본 모델 서브에이전트 리뷰 반영(템플릿 인스턴스의 'too large' 위치, 낡은 문서)
  - [x] 늦은 Fable 리뷰(2026-12-20): 아래 "늦은 Fable 리뷰" 절

## 완료된 작업 (2026-12-21: N-120, 예제 `tree_size.cy`)

- [x] N-120: `undef`로 선언한 관리 타입 지역은 첫 대입 전까지 값 없음(`aa460ec8`, push됨)
- [x] 예제 `tree_size.cy`(재귀 `s.spawn` 디렉터리 크기, `Scope.new()` + `timeout` + `join`), docs.md 관용구 두 개
- [x] N-122: 조상 취소 체인(`FutureSyncState.parent`), 먼저 취소된 future의 `await`는 취소를 기다림
- [x] N-123: `|&&d|` 캡처 추가 + 복사 캡처 필드 대입 오류(사용자 결정 2026-12-21). 파서 풀기(`desugarForExBorrow`), `Local.elem_copy`

## 완료된 작업 (2026-12-21: `s.spawn` 2단계, 협력 취소)

결정 `project_scope_spawn.md`("2단계 구현 기록", 미결정 1을 panic으로 정함). 오류 · 데드라인 · `abort`에서 scope가 스레드를
기다리는 자리에서 취소한다. 진입을 스레드 위 `Scope`의 fiber로 돌리고, 요청은 `cancel_after` 마감처럼 들어간다.

- [x] 런타임(`FutureSyncState.cancel` · `cancelled`, 상태 7, `ScopeQueue.cancel_src` · `thread_entry`, `@scope_cancel_threads` ·
  `@scope_link_cancel` · `@thread_cancelled` · `@offload_blocking`, `helpQueue`), `core.cy` 진입 래퍼
- [x] 시험 `scope_spawn_cancel.cy`(24개 동시 실행 통과) · `scope_spawn_cancel_panic.cy`, 1단계 시험 셋을 새 동작으로
- [x] Fable 리뷰 반영(돕기가 취소를 막음, `os.cmd` · `http`가 scope 밖으로 샘, 시험의 시간 가정, 오류 뒤 `s.spawn`)
- [x] Fable 재검토 반영(돕기를 끈 대기가 풀 포화 때 교착: `Pool.workersCanTake`, `fibers_wait`도 자리를 내줌, 중첩 fiber의
  명령은 문서에 한정)
- [x] 문서: docs.md, unreleased, agent-guide, api.json, tars-agent 스펙 · TODO
- [x] `task verify` 16단계 통과 뒤 커밋

## 완료된 작업 (2026-12-20: `s.spawn` 1단계)

결정 `project_scope_spawn.md`("1단계 구현 기록"). scope 블록 · `Scope`의 스레드, 엄격 합류, `E!T` 오류 전파, 합류 지점 panic,
빌림 거부.

- [x] 런타임(`FutureSyncState.ended` · `outcome` · `scope_seen`, `ScopeQueue.threads`, `pollScopeThreads`, `scope_wait` ·
  `Fiber.wait_ready` · `Fiber.waiting`), `core.cy` `Scope.spawn` · `run`, sema, 파서(`spawn`을 메서드 · `.` 뒤 이름으로)
- [x] 시험 `concurrency/scope_spawn*.cy` 5개, lib `limits.zig`(fuel로 멈춘 scope 스레드), tree-sitter corpus. `task test` · `task
  test:lib` 통과
- [x] Fable 리뷰 반영(취소되는 fiber의 scope 대기, `waiting()`, 끝난 스레드 카운트, fuel 정지, `-> error` 진입)
- [x] 문서: docs.md "Threads in a scope" · Overview 예제, unreleased, agent-guide, api.json, tars-agent `a52fa8c`
- [x] `task verify` 16단계 중 14단계 통과. 03 · 04는 기존 결함 N-121(peg interrupt lib 시험이 가끔 Bus error · 멈춤, HEAD에서도 재현) 하나로만 실패
- 함께 찾은 기존 결함 N-120(`var x T = undef` 뒤 관리 값 대입이 옛 값을 해제), 2026-12-21 닫힘
- [x] N-121 고침(2026-12-21): 버퍼 할당(`@new_buffer_undef`)이 길이를 함께 쓴다. 호스트 호출 직후의 정지가 길이 없는 버퍼를 sweep에 남겼다. lib 회귀 시험, Fable 리뷰 반영

## 완료된 작업 (2026-12-20: PR #13과 늦은 Fable 리뷰)

- [x] PR #13(예제 `monads.cy` · `parser_monad.cy` · `typed_errors.cy`) 병합 `a7f00158`, 번호를 N-109 · N-110으로
- [x] `9a457265` N-110(`Func` 직접 캡처가 `OpaqueFunc`), N-109(`^Func` 상자 누수: 상자 표시를 `types.boxMarkedByRef`로),
  `parser_monad.cy` 우회 제거. `f7fb74aa` docs.md `const` 파라미터 절에 상태 타입 · 타입 생성자 enum 예
- [x] `9866df28` Fable 리뷰 반영: `Object.downcast(^Func)` 회귀. N-111(`Func` 파라미터의 `generator fn` double free) 열림 등록
- [x] 늦은 Fable 리뷰 셋(M5 `8086228f`, N-85 `0a58d3f7` · `ae824b5a`, FFI `622de9d4` · `e76d3d18` · `8fd62b17`) 반영 `22dda5e3`:
  N-112 락 livelock, N-113 몸체 있는 extern 진입점은 컴파일 오류(깨지는 변경), N-114 큰 `spawn` 인자, N-115 · N-116 extern 몸체
  `?T` · `!T` C 코드, N-117 M5 회귀(호출 결과 필드 임시값), N-118 `breakpoint`, N-119 잡은 참조의 `&&p.x`. 그 리뷰 `5bce8b33`
- [x] N-77 · N-108(2026-12-20): C 콜백 안의 스택 성장 · panic · 중단. 호스트 호출 뒤 fp를 오프셋으로 다시 읽음(`vm.c`
  `CALL_HOST`, `thread.zig` 호스트 갈래 셋, `ffi_tramp.callSlot`, C 연결 코드 `cgen.genWriteRet`), `callFunc2` 프레임의 호출자는
  호스트 프레임(`FrameInfo.prev_context`, `ret_flag`), `host_call_func`는 `callFunc3(.., false)`: panic은 보고 뒤 종료 코드 1,
  중단은 fiber를 떠나 C에 0을 돌려주고 `CALL_HOST`가 돌아오자마자 멈춤. 시험 `ffi/ffi.cy` 끝, `cli.zig` 'A stop in a C
  callback ...'. Fable 리뷰 2회 반영. 남은 제약: C가 콜백을 가로질러 쥔 VM 지역 포인터(문서화), 함수 값 경로의 중단은 다음
  검사점에서
- [x] N-111(2026-12-20): `semaGeneratorPrologue`가 `isRefPointer()`만 retain하던 것을 `isObjectLike()`로(제너레이터는 끝에서
  객체 같은 파라미터를 모두 푼다). 시험 `concurrency/generator_func_param.cy`. Fable 리뷰 결함 없음(주석만). 남은 제약:
  제너레이터 안 `Func` · `^T` 파라미터의 `move` · 재대입은 일반 함수 문구의 컴파일 오류(이제 소유하므로 허용할 수 있음)

## 완료된 작업 (2026-12-20: 열린 결함 정리)

- [x] `622de9d4` N-104 · N-105: 몸체 있는 `#[extern]` 함수의 직접 호출은 `call`로 VM 몸체를(`bc_emit.pushCall`, 정적
  재배치는 `finishAll`), void 몸체의 C 연결 코드(`cgen.genExternToVmFunc`). 리뷰: 새 결함 없음
- [x] `e76d3d18` N-100: `growStackPrecise`가 base 없는 fiber 뿌리 프레임(오프셋 0)의 base를 셈. 시험
  `concurrency/fiber_entry_stack_grow.cy`. 리뷰: 결함 없음(Debug · ReleaseSafe 재현 9개)
- [x] `8fd62b17` N-106(extern 함수를 `spawn` · `fiber` 진입점으로 쓰면 C 디스패치가 안 묶임, `core.call`) · N-107(`await`가
  spawn 작업을 기다리는 OS 스레드에서 돌린 뒤 `vmc.cur_thread`가 남아 C 콜백 segfault, `exec_auto`가 되돌림)
  - [x] `task verify` 16단계 통과, 서브에이전트 리뷰 결함 없음. 동작 변화: eval이 끝나면 `cur_thread`가 비어, C가 eval 밖에서
    몸체 있는 extern을 부르면 'expected existing thread.'(docs.md FFI 절에 제약으로 적음)
  - [x] 늦은 Fable 리뷰(2026-12-20): 아래 "늦은 Fable 리뷰" 절
- 주의: `task test FILTER=ffi/`는 0개를 돈다(FFI 케이스는 `test "FFI."` 안). `zig-out/bin/cyber src/test/ffi/ffi.cy`로 직접 돌린다

후보(미재현, N-100 리뷰): `callFunc`가 `ensureTotalStackCapacity` → `growStackPrecise`를 부르면 pc가 `CHK_STK` · `GEN_*`가 아니라
`unreachable`에 닿을 수 있음.

그 밖의 2단계 잔여(마일스톤 밖, 작음):

1. 남은 복사: 인라인된 몸체 안 호출의 인자 칸 배치(선형 스캔이 프레임 시작을 너무 일찍 정함, `copy_str` 뒤 `mov_3`). 트리도 같은
   자리에서 옮겨 이득이 작다
2. 컴파일 시간을 더 줄일 곳(예산 안이지만 여유 0.6%p): 호출 지점 포인터 배치(`setSiteLayout` · `mark_stack_ptr_regs`가 트리의 3배),
   `Type.size` 반복 호출, 합치기. 기준은 `8086228f^`(트리가 남은 마지막 커밋)의 `-Dmir=false` 빌드와 같은 실행의 hyperfine,
   프로파일은 `src/tools/profile/record.sh`
3. 3단계(데이터 흐름 틀, 이동 · drop 정리)는 계획 4절. 시작 전에 열린 질문 7절 2 · 3을 사용자에게 묻는다
4. `bc_emit.zig`에 남은 트리 시절 구조: `GenValue` · `genConstInt`, `Proc`당 `Block`(`pushBlock` · `popBlock`), `bc_local_map`(이제
   파라미터 칸만). MIR에 맞게 줄일 수 있다

## 0.5.11 리뷰가 남긴 것 (다음 패치 후보)

- 큰 리스트 · 맵 리터럴을 조각 벡터로 나눠 낮추기(지금은 65535바이트 한도 오류)
- N-59 panic한 spawn 스레드의 `os.Trap`이 남음, N-60 종료 시 `trapWait`의 해제된 state 읽기, N-61 범위 슬라이스 버퍼 공유 UAF
- 과부하에서 `http.get`이 가끔 `error.Unknown`(재현 불안정, `waitConnected`의 errno 매핑 의심)
- Linux `connectIp`의 `SOCK_CLOEXEC` 원자성, 사용자 `@send` 도중 panic 시 스레드 객체 누수
- O-21 `memsetz`가 작은 구조체 생성을 ~40% 느리게(빈칸만 지우기), cte의 `=> return`이 'Unsupported'
- N-62 `fallthrough` 바로 뒤 `else`의 Debug panic, N-63 지역을 선언하는 갈래 뒤 범위 갈래의 'Expected next IR local'
- 왼쪽 결합 체인(`+` 257항 등)이 중첩 한도 256에 걸림: 반복으로 풀기
- 인덱스 루프 N-46 오탐을 sema 기록(주인에 대한 `&&` · 대입 · 이동)으로 판정하는 방식

## 시도했으나 실패한 / 피할 접근

- `deepRef`에 IR 꼴(`.field`, `.unwrap_nz`, `o.?`)을 하나씩 더하는 방식: 리뷰가 같은 계통 구멍 13개를 더 찾았다(N-42). 지역
  흐름이 너무 많아(갈래 값, `?else` 기본값, 빌림의 빌림, `?&T(x)` 변환, 다중 대입, 벡터 원소) 꼴 대조로는 닫히지 않는다.
- trait 호출 대상을 실행 시간에 표시: 대상 타입 · 크기를 정적으로 몰라 `rangeArgs`(`sema_alias.zig` 앞부분)가 못 만든다.
  VM 쪽 크기 조회가 필요해 미뤘다(지금은 보관 시 컴파일 오류).
- `for d.items() |x|`(trait span 순회)를 컴파일 오류로 막는 것: 흔한 유효 코드를 거부해 하지 않았다(N-43에 남김).
- 시험 함수 안 지역 이름을 main 지역과 같게(`r`) 쓰면 N-44 오탐이 main 시험을 깨뜨린다. 새 시험에서는 이름을 달리 쓴다.
- `use`는 예약어다(시험 함수 이름으로 못 씀).

## 빌림 다음 할 일

마감 계획은 끝났고 N-58도 닫았다. 남은 빌림 항목은 등록부 N-56(`[]T` 사본 버퍼 공유, 1.0 전 설계) · N-57(참조 목록 빌림 순회 뒤
다른 참조로 변경), N-54의 `getRef()[0] = v`, 조건 인자 안쪽 갈래 오탐.

## 핵심 파일

- 실행 시간 표시: `src/sema_alias.zig` `anchorOf` · `findAnchor` · `cloneAnchor`(참조 수신자 원소), `keptPlaces`(갈래 값 되돌아가기,
  `readsGoneLocal`), `holdPending`(`_multi` 되짚기), `markLoopBranches`, `noteBranchValue`(`alias_global_created`), `holdsMark`
- 빌림 검사기: `src/sema_borrow.zig` `checkLoopOwners` · `checkLoopOwner` · `loopKeepsHeldBorrow` · `followedByBreak`,
  `addFieldBorrowLoan`(주인 없는 빌림, `out.p = &G` 오류), `placeThroughShared`(호출 결과 span)
- 쓰기 검사: `src/sema_assign.zig` `semaAssignToIndexStmt`의 `@set_index` 갈래, lambda 캡처: `src/sema_local.zig` `captureParentLocal`
- 문서: `docs/decisions/project_alias_exclusivity.md` "마감 판정" 절과 세션 3 항목, `project_borrow_model.md` N-46 절,
  `docs/study/10-findings-register.md` 6절 N-52 ~ N-58

## 다음 에이전트에게

빌림 마감은 끝났다. 시험 케이스 기대값은 `/private/tmp/claude-501/n53/gen.py <case>...`로 만들었다(없으면 `cyber`의 stderr를
`--cytest: panic|error` 꼴로 옮긴다). 전수 비교는 `git worktree add`로 기준 커밋을 따로 빌드하고 `xargs -P 6`으로
`cyber compile`을 돌린다. 구현마다 Fable 리뷰, 문서 반영, 커밋. Fable 리뷰는 `git archive <커밋>`으로 따로 빌드하게 해야
작업 트리 수정과 섞이지 않는다.

## 지금 하던 일: 중간 IR(MIR) 도입

사용자가 2026-12-14에 시작을 지시했다. 결정 `docs/decisions/project_mid_ir.md`, 계획과 단계별 기록
`docs/specs/2026-12-14-mid-ir-plan.md`(8절). 코드 이름 `mir`(사용자 결정).

- [x] 0단계: 기준선(`src/tools/bench_baseline.sh`), `bc_gen.zig` → 트리 순회 + `bc_emit.zig`(방출기) 분리(67개 예제의
  정규화 바이트코드 같음), 정규화 덤프 `src/tools/bc_norm.py`, `src/mir.zig`(모델 · 출력기 · 검증기) + `lib_test/mir.zig`
- [x] 1 · 2단계(인라인 · 복사 전파): `src/mir_lower.zig` · `src/mir_bc.zig` · `src/mir_coalesce.zig` · `src/mir_opt.zig`.
  2026-12-18부터 기본, 2026-12-20 트리 경로를 지워 유일한 경로(M5).

- 확인 명령
  - 빌드: 인라인 없이는 `-Dno-inline`. 트리 경로와 비교하려면 `8086228f^`를 worktree로 빌드(`-Dmir=false`).
  - 덮은 범위: 못 내리는 꼴은 'Internal error: the code generator does not cover <사유>' 컴파일 오류.
  - 생성 코드 비교: 같은 최적화 모드로 두 바이너리의 `cyber compile examples/X.cy` 뒤 `python3 src/tools/bc_norm.py diff A B`.
  - 시험: `task test`, `zig build test -Dno-inline`. 시간: `src/tools/bench_baseline.sh <ReleaseSafe cyber> <out>`, 기준선은 계획 8절 표.
  - trace 빌드는 내린 몸체마다 `mir.verify`가 돌고, 어긋나면 MIR 덤프와 함께 panic한다.
- 포인터 배치는 `mir_bc.setSiteLayout`이 지점의 may-live 지역 타입으로 만든다(`bc_emit.zig`의 `mark_stack_ptr_regs` ·
  `push_site_ptr_layout`).
- 같은 날 검토만 한 것: `project_jit_gate.md`(JIT는 관문만), `project_general_purpose.md`(범용화 우선순위)

## 지난 일: karan Networking 범주

결정 `docs/decisions/project_net.md`(끝의 "예제가 드러낸 빈 곳"). 계획한 넷(whois · port_scanner · site_checker ·
ip_country) 모두 끝.

- site_checker가 더한 것: `Response.url` · `redirects`(`Redirect.location`), reason 제어 문자 → `BadResponse`, `spawn`의
  overload 인자 수 선택, `Map`과 `Map` 필드 레코드 보내기(`HashMap.@send`, `@alloc_in`), `Future.await`의 `NoCopy` 이동.
  남은 것: 같은 인자 수 overload의 `spawn`은 오류, `HashMap.@send` · `Slice.@send` 중간 실패 시 dst 힙 누수 가능(미검증),
  `switch` 식 갈래에 블록 없음.
- `core.cy`를 고치면 `python3 src/tools/remap_core_lines.py`를 한 번(두 번 돌리면 두 번 밀림).
- ip_country가 더한 것: `net.parse_ip` · `IpAddr` · `parse_prefix` · `Prefix`, `os.cache_dir`, `switch` 식 갈래의
  `=> continue` · `break` · `return`(값 갈래 안 `?else continue`의 double free, 문 `switch`의 블록 뒤 `=> expr` panic도 고침).
  남은 것: `const`에서 `parse_prefix`(cte가 식 안 `?else return` 미지원), `FileInfo`의 `time.Time` mtime, `resolve`가 `[]str`.
- 예제마다: 오프라인 데모(가짜 서버 `net.listen('127.0.0.1', 0)` + `spawn`), docs.md 절, compileCase, README 줄, unreleased 절,
  Fable 리뷰. 마찰은 언어 · std에서 고친다(`docs/dev-notes.md` "예제 작업 규칙").

- `net`은 builtin 모듈이 아니라 `@` 내장을 못 부른다
- 남은 한계(`project_net.md`): `connect`가 숫자 주소에도 `getaddrinfo`, 
  `f(?T)` · `f(T)` 겹쳐 싣기에 상수는 모호, send 도중 panic 누수, 세 레코드 넘는 상호 재귀 send, Listener RST 경쟁,
  fiber와 소켓 연동(이벤트 루프) 없음, `if` 식의 옵션 캡처 없음

## 성능 점검 남은 것

결정 `docs/decisions/project_startup_compile_cost.md`. `use os` + `print(1)` 17.8 → 8.6 ms까지 왔다.

- [ ] core · std 파싱 캐시, `semaCancelPad` · `ct_inline.evalStmts`
- [ ] 벤치에 시작 비용과 새 기능(`Map` · `json` · `regex` · `spawn`) 추가

## 사용자 결정 대기

- [ ] Networking 다음 예제 범주(Networking 끝). 다음 할 일. 제안은 Text 또는 Data(CSV · JSON 변환, 로그 집계)
- [ ] 백엔드 서버(세 번째 용도, `project_backend_server.md`): 시작 시점, `http` 서버 모듈 위치, netpoller 시기, DB 순서
- [ ] `project_os_files.md` 끝 "예제가 드러낸 다음 후보"의 남은 것: 바이트 크기 포매터, `main` 오류 trace 위치, wasi의 `os`
  (지원 대상에서 빼고 컴파일 오류로 막는 안을 제안함), `Result.is_ok()` · `is_error()`
- [ ] numpy 같은 배열 모듈(0.6 후보): `project_std_ndarray_todo.md`의 "정할 것"을 먼저 묻는다. `random`의 가중치 선택 · 비복원 추출도 그때
- [ ] tars-agent: 능력 결과를 닫힌 error set으로 할지(그쪽 `docs/TODO.md` 60행)
- [ ] effect 시스템 R 채널: 지금은 서비스 trait + `Env` struct 관용구(A안). 암시적 context 파라미터(B안)는 설계 문서 없음

## 열린 구멍 · 작은 할 일

- 빌림: 제네릭 함수의 빌림(`project_borrow_model.md`). 지역에 담은 빌림의 실행 시간 표시는 N-1로 끝.
- 관리 원소 `[..N]T`의 복사(`q := pv`, `[..3]str`)가 실행 시간 'Unsupported: [..3]str'(core `@copy`에 `partial_vector` 갈래 없음).
  컴파일 오류로 막거나 원소 복사를 더할 것.
- `Span`의 빌림 순회(`for v[..] |&e|`)가 없다. 지금은 `&v[i]`.
- F-225: infer 자리만 다른 제네릭 오버로드가 같은 시그니처 오류, `AsSpan[%T]` 추론 없음. 고치면 `random.choice` · `shuffle`에
  `Array` · `[N]T` 판.
- 컴파일 타임 `#for` 순회는 `switch` 안에서만.
- error set 남은 한계: `project_error_sets.md`.
- `Dir.walk`: F-258(aarch64 linux `O_DIRECTORY`), 정렬 · 깊이 제한 · `skip_dir` 없음, Windows 미실행.
- 매뉴얼 목차(`docs/docs.md` 앞 표)에 빠진 절이 스물 남짓(동작 영향 없음).
- agent-guide.md의 정렬 예(최상위 `c := &counts`)는 세션에서 거부된다. 세션 겸용으로 바꿀지 볼 만하다.
- `cyber compile src/test/meta/type.cy`가 바이트코드 덤프에서 'integer overflow'(`bytecode.zig` `write_inst`의 `base - ret_size`).
  실행은 된다. 덤프만의 결함.
- `parse_args`: `-min 3`(띄어 쓴 값)은 `min`이 빈 값, 사용법(usage) 생성 없음, 종료 코드 2 경로는 behavior 시험 밖.
- 작은 것: `xs == {}` 오류 문구, `Slice == Span` 섞기 불가, 내려가는 범위의 `step_by`는 `for` 머리에서만, `?.` 뒤 LSP 완성
  미확인, `Duration.truncate` 없음.
- 그 밖에: `deny_ffi`의 호스트 계약(`project_deny_ffi.md`), 키 단위 raw 입력(`project_std_stdin.md` 결정 11), wasm의
  `File.write`, `os.cmd`의 Windows 실행 확인.
- 다시 걸리면 볼 마찰(결정 대기 아님): 제너레이터 안 `for` 너머 `yield`, 제너레이터를 슬라이스로 모으기, 슬라이스 `map`,
  튜플 분해, 두 갈래가 이어지는 `!T` 처리(`project_result_if_unwrap.md`).
