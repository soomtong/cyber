# tars-linux 내장 에이전트 요구사항 초안 검토 (Cyber 런타임 관점)

2026-11-01. 사용자가 tars-linux용으로 쓰던 "내장 에이전트 시스템 요구사항" 초안을 이 fork의 당시 상태(0.4.2 + 2026-11-01
master)와 대조한 검토 기록이다. 초안은 그 뒤 tars-agent(`/Users/dp/Repository/tars-agent`) 저장소의 명세와 ADR이 되었다.
런타임에 대한 현재 사실의 정본은 그 저장소의 `docs/spec/08-cyber-implementation.md`이고, 초안과의 대조는
`docs/spec/09-legacy-requirements.md`다. 아래는 당시 지적과 지금 상태를 함께 적는다.

## 결론

- 초안의 §1.3(Cyber 소개)은 0.3 시절 기준이었다. fiber 키워드, 점진적 타입, Zig 세대, 보간 문법이 모두 달랐다.
- 초안의 핵심 가정 "능력 호출 지점에서 실행이 멈추고 호스트가 나중에 재개한다"는 당시 런타임에 없었다. 지금은
  `CL_AWAIT`로 된다(0.4.8, `project_coroutines.md` 단계 1 구현 절). tars-agent는 승인 대기를 이 경로로 VM 밖에서
  한다(ADR 0011).
- 초안이 "첫 작업"으로 둔 Zig 0.17 업그레이드, 그리고 실행 중단과 연료 상한은 검토 당시 이미 끝나 있었다.
- 메모리 목표(인스턴스 유휴 5 MB)는 VM당 기준으로 충족된다. 근거는 아래 메모리 절의 측정이다.

## 초안의 배경(§1.3)과 실제

| 초안 | 실제 |
|---|---|
| 마지막 릴리스 0.3, 활동 느림 | upstream은 2025-12-21 `c853fcc2`에서 멈춤. 이 fork가 릴리스를 이어 간다(`docs/releases/`) |
| 파이버 `coinit` · `coyield` · `coresume` | 2025-11-21 `b751ca6c`에서 삭제. 지금은 `#[generator]`(stackless, `yield`), 스택형 `Fiber`(`suspend`, `scope` 블록, `src/builtins/core.cy`의 `type Fiber`), `spawn` Thread + `Future` |
| 점진적 타입 | `dyn` · `any` 삭제. 정적 타입 + 값 ownership(`move` · `&T` borrow · `^T` ARC) |
| 바이트코드 VM + JIT | 바이트코드 VM이 유일한 백엔드다. JIT · LLVM · C 백엔드 코드는 지웠다(`project_direction.md`) |
| Zig 0.12~0.13 세대일 것 | 0.15.2였고 fork가 2026-10-26~29에 0.17로 올렸다(`docs/specs/2026-10-25-zig-0.17-upgrade-design.md`) |
| `$()` 보간 | `%{}` 보간 |
| FFI · cbindgen은 샌드박스 구멍 | `-Dffi=false` 빌드 옵션이 있고 libcyber는 FFI 기본 꺼짐(`build.zig`의 `lib` 단계). FFI를 끄면 tcc가 링크되지 않는다. 컴파일 옵션 `deny_ffi`가 표준 모듈이 아닌 chunk의 `use c` · `#[extern]`을 막는다(`project_deny_ffi.md`) |
| `use`로 임의 모듈 로딩 | 라이브러리 기본 로더는 고정 표의 표준 모듈만 안다(`src/compiler.zig`의 `mods`: `core` `meta` `math` `cy` `c` `io` `test` `time` `json` `peg` `regex` `toon` `path` `random` `retry`, `retry`는 0.5.10부터). `os` · `libc` · `cli`는 CLI 전용. 호스트는 `cl_vm_set_loader`로 허용 목록을 건다 |
| Cyber 0.3 사이클 검출기 | safe mode에서 스레드 종료 시 탐지 · 에러 보고. 인스턴스 폐기 시 힙을 통째로 버리는 경로(`single_run` 스윕)가 있다 |

당시 남은 샌드박스 구멍으로 본 `c` 모듈은 로더에서 뺄 수 없다(`math`가 `c`를 쓴다). 대신 `deny_raw_ptrs`와 `deny_ffi`가
스크립트의 raw 포인터와 C FFI를 막는다(`cyber.h`의 `CLEvalConfig`).

## 핵심 가정: 호스트 경계에서 멈추고 재개하기 (§1.2 · §3.2 · §4.2)

당시에는 호스트 함수 안에서 실행을 멈추고 임의 시간 뒤 재개하는 수단이 없었다. 지금의 사실은 다음과 같다.

1. generator는 stackless다. `yield`는 `#[generator]` 함수 본문에서만 쓸 수 있다.
2. `Fiber`는 호스트 함수를 건너 멈출 수 없다('Cannot suspend across a host call.'). 루트 맥락의 `suspend`는 no-op이다.
3. 호스트가 돌려준 미완료 `Future`를 main 스레드가 `await`하면 eval이 `CL_AWAIT`로 돌아온다. 스택, 지역 변수, 연료가
   그대로 남는다. 호스트는 `cl_future_complete` 뒤 `cl_vm_resume`으로 잇거나 `cl_vm_abandon`으로
   버린다(`src/include/cyber.h`, `src/vm.zig`의 `zAwait`). fiber 안의 await는 그 fiber만 멈추고, 여럿이 기다리면
   `cl_vm_pending_futures`가 전부 준다.
4. spawn 스레드의 `Future.await()`는 main과 같이 블록한다(F-07, 2026-11-08). spawn 스레드 안에서 호스트가 완료할
   Future를 await하면 panic이다('Cannot wait in a spawned thread for a future that the host or another context
   completes.', `src/vm.zig`).

당시 길은 셋이었다.

- A: 동기 호스트 함수 + VM당 OS 스레드
- B: 스크립트 전체를 generator로
- C: 런타임에 재개 경로 구현

이 가운데 A를 먼저 증명하라고 권했다. 결과는 C다. 런타임에 `CL_AWAIT`를 넣었고, tars-agent는 A를 버렸다(ADR 0011: 제어
방향과 취소 문제가 남는다). 동시 승인은 하나씩 묻는다(ADR 0016). 승인 대기 중 다른 세션이 도는 것은 세션당 프로세스
하나로 지킨다(ADR 0004).

## 자원 상한과 실패 복구 (§4.2)

- 실행 중단은 `cl_vm_interrupt`(다른 스레드에서 호출 가능), 연료는 `cl_vm_set_fuel`(체크포인트 수)로 한다. 중단된 eval은
  패닉처럼 되감고 `CL_ERROR_INTERRUPT`를 돌려주며 VM은 재사용 가능하다. 시간 기준 타임아웃은 호스트 타이머가 interrupt를
  부르는 식으로 한다.
- 메모리 상한은 `cl_vm_set_memory_limit` · `cl_vm_memory_used`, 스택 상한은
  `cl_vm_set_stack_limit`이다(`project_memory_limit.md`, `project_stack_limit.md`). 넘으면 'OutOfMemory' panic, 'Stack
  overflow. The stack limit is N bytes.' panic이고 VM은 계속 쓸 수 있다.
- 출력 크기 상한: printer 콜백을 호스트가 받으므로 호스트에서 자를 수 있다.
- spawn된 스레드가 패닉 · 중단 · 연료 소진으로 끝나면 main의 `await`가 깨어나 'Spawned thread did not finish.' 등의
  panic이 된다(`zAwait`).
- 패닉이 나면 `cl_vm_eval`이 `CL_ERROR_PANIC`을 돌려주고 VM은 살아 있다(`examples/libcyber/host_tool.c`). Zig 쪽
  `@panic("TODO")`는 프로세스를 죽인다. 비-main await에 있던 것은 없어졌고 `src/module.zig` · `src/thread.zig` ·
  `src/builtins/core.zig`에 남은 것이 있다.

## 메모리 (§2.1 목표 4)

검토 당시 `zig-out/lib/libcyber.a`(2026-11-01 빌드, 최적화 모드 미확인)에 C 호스트를 링크해 macOS에서 RSS를 잰 값이다.
스크립트는 1,000회 루프 하나다.

| 시점 | RSS |
|---|---|
| 프로세스 시작 | 1.7 MB |
| VM 1개 init | 2.5 MB |
| 첫 eval 뒤 | 8.4 MB |
| VM 10개 init + eval | 24.7 MB |
| VM 20개 init + eval | 42.7 MB |
| 모두 deinit | 49.8 MB |

- VM 하나당 증가분은 약 1.8 ~ 2.0 MB다. 첫 VM만 내장 모듈 컴파일로 약 6.7 MB다. tars-agent의 M0 스파이크 1(ReleaseFast,
  FFI 끔)은 VM 하나가 쥔 메모리를 약 2.6 MiB로 쟀다(spec 08). 초안의 "유휴 5 MB 이하"는 VM당 기준으로 충족한다.
- deinit 뒤 RSS가 줄지 않았다. allocator가 페이지를 보유하는 것으로 보이며, 인스턴스를 자주 만들고 버리는 풀에서는
  재사용이 낫다.

## 언어 표면과 표준 라이브러리 (§4.3 · §4.4)

- 에러 모델은 `!T` Result와 `error.Name` 값이다. 초안의 "실패는 예외가 아니라 값" 요구와 맞는다. 호스트 함수는
  `cl_thread_ret_panic`으로 패닉도 낼 수 있다.
- 당시 없던 순수 라이브러리(JSON, 정규식, 날짜)는 표준 모듈 `json` · `regex` · `time`으로
  들어갔다(`project_std_json_toon.md`, `project_std_regex.md`, `project_std_time.md`). tars-agent는 이들과 `toon` ·
  `peg` · `path`를 연다(ADR 0024 · 0025 · 0027).
- 모델 적합성: 정적 타입과 ownership은 Python류보다 모델이 틀리기 쉽다. 스크립트 수준에서 `:=`와 복사 가능한 타입(`int`
  · `str` · `[]T`)만 쓰면 `move` · `&`를 거의 만나지 않는다. 그래서 모델에게는 "복사 가능한 타입만 쓰는 부분집합"을
  가르친다(tars-agent `prompt/cyber-subset.md`).
- Attributes(`#[bind]` 등)는 `docs/docs.md`의 Attributes 절과 `#[bind]` hooks 절에 있다.

## 구조 결정에 대한 의견 (§1.3 · §5)

- 포크를 또 만들지 않는다. 런타임은 이 저장소 하나에서 하고 필요한 것은 여기에 만든다(tars-agent ADR 0010). 샌드박스는
  빌드 옵션(`-Dffi=false`), 컴파일 옵션(`deny_raw_ptrs` · `deny_ffi` · `deny_spawn`), 로더 구성(허용 모듈 표)으로
  나눈다.
- Zig→Zig 링크: 공개 API는 `export fn cl_*`(C ABI) 모양이다. tars-agent는 Zig 호스트가 `build.zig.zon` 의존의 정적
  라이브러리를 받고 `cyber.h`를 손으로 쓴 extern이나 translate-c로 부른다(spec 08 "M0에서 확인한 것").
- 라이선스는 Cyber MIT, mimalloc MIT, linenoise BSD다. tcc는 LGPL이지만 `-Dffi=false`면 링크되지 않는다. BSD 호환 조건은
  FFI를 끈 빌드에서만 성립하고, tars-agent의 `docs/deps.md`와 `README.md`에 적혀 있다.

## 초안 §7 열린 질문에 대한 답

- 호스트 함수 안에서 coyield가 가능한가: 불가능하다. fiber도 호스트 함수를 건너 멈출 수 없다. 호스트 쪽 멈춤은
  `CL_AWAIT`로 한다.
- 인스턴스 격리 시 공유되는 전역 변수: VM은 컴파일러 + 힙 + 내장 타입 표를 각자 가진다(`cl_vm_init`마다). 내장 타입 id는
  VM별이다(`a27cc8ae`). 정적 전역 변수가 완전히 없는지는 이 검토에서 확인하지 않았다. 열린 질문으로 남긴다.
- 사이클 검출기 필요성: 인스턴스 폐기 시 힙을 통째로 버리는 쪽으로 충분하다. `single_run` 스윕이 그 경로이고, 단지
  소멸자를 건너뛴다.
- 나머지(MCP 인증, 승인 UI 위치, 하위 에이전트)는 런타임과 무관하다.
