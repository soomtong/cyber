# MEMORY

한 줄 요지와 자세한 문서. 여기 없는 결정은 `docs/decisions/INDEX.md`, 발견 이슈는 `docs/study/10-findings-register.md`.

## 빌드 · 릴리스 · 방향

- [Zig 0.17 업그레이드](docs/decisions/project_zig_017_upgrade.md) — Io · env · args 규칙, `vm.h` padding, 미참조 코드는 분석 안 됨
- [`.zig-cache/o` 부분 정리 금지](docs/decisions/project_zig_cache_prune.md) — 산출물만 지우면 FileNotFound, `task clean`으로만
- 구현 리뷰 서브에이전트는 `model: "fable"`로 띄운다(2026-12-26 사용자 권고)
- [fork 릴리스와 CI](docs/decisions/project_fork_release_ci.md) — 태그 push 릴리스, 빌드 번호, 재태깅, 릴리스마다 기록, arm64 macOS job이 러너가 없어 취소되면 로컬 verify로 갈음
- [로컬 VM 시험](docs/decisions/project_local_vm_test.md) — VMPal 골든 VM 복제본에서 `task vm:test OS=ubuntu|fedora|windows`, VMPal은 메인 PC에만, 원격 CI 대체 아님
- [fork의 방향](docs/decisions/project_direction.md) — 스크립트 CLI · tars-agent 임베딩 · 백엔드 서버(개인 목표), 바이트코드 VM이 유일한 백엔드(C · LLVM · JIT 없음)
- [범용화 검토](docs/decisions/project_general_purpose.md) — 의존성 관리 · `cyber test` 등 툴체인 · 컴파일 캐시 · 1.0 약속이 먼저(검토만)
- [JIT 관문](docs/decisions/project_jit_gate.md) — 구현 전. 계획 `docs/specs/2026-12-24-jit-plan.md`의 1 ~ 3단계(VM 최적화)는 끝남(2026-12-25). 관문은 몫을 셈하는 법(컴파일 포함 여부)부터 정한다. 손으로 맞추는 두 번째 구현 금지
- [백엔드 서버](docs/decisions/project_backend_server.md) — Node.js · Bun 대체가 목표, nginx · Redis · 프로세스 다중화 뒤의 API 백엔드로 한정(2026-12-09), HTTP 서버 모듈부터. 2단계 Redis 클라이언트는 `redis` 모듈로 구현(2026-12-31, RESP3 기본, 연결 풀 · 자동 재연결, [결정](docs/decisions/project_redis.md)), 다음은 DB
- [네트워크 계획](docs/specs/2026-12-28-networking-plan.md) — 0~8단계 모두 구현됨(HTTP 서버, UDP, `cbor`, `coap` 클라이언트 · 서버 · Observe), 묶는 예제 `examples/sensor_gateway.cy`. CoAP는 내부망 NoSec으로 클라이언트 · 서버 모두, HTTP 서버는 `serve`(fiber, 공유 상태)와 `serve_parallel`(요청별 스레드, 병렬 · 격리) 두 모델. HTTP 먼저, CoAP도 같은 중요도. CoAP 때 `cbor` 모듈(RFC 8949)도 함께
- [0.3 → 0.4 재설계 역사](docs/history/cyber_0_3_to_0_4_overview.md) — 세 구간과 기준 커밋, 주제 문서는 `docs/history/`
- [tree-sitter와 cyber.nvim](docs/decisions/project_tree_sitter.md) — 문법은 `exts/tree-sitter`, 고치면 커밋 뒤 nvim 쪽 `task sync`
- [Planned 항목 정리](docs/decisions/project_planned_features.md) — 2026-11-24 사용자 결정, 남긴 계획 다섯

## 임베딩 · C API

- [임베딩 검토](docs/decisions/project_embedding_agent_loop.md) — 라이브러리 모듈, `persist_main` 이월, 첫 컴파일 실패 뒤 reset
- [`cl_vm_validate`](docs/decisions/project_vm_validate.md) — 세션 리셋 없이 컴파일만(F-05)
- [tars 요구사항 검토](docs/decisions/project_tars_agent_runtime_review.md) — 동기 호스트 함수 + VM당 OS 스레드 권고
- [VM 실행 중단](docs/decisions/project_vm_interrupt.md) — `cl_vm_interrupt` · `cl_vm_set_fuel`, 오버헤드 1~2%
- [VM 스택 상한](docs/decisions/project_stack_limit.md) — 기본 128 MiB, 'Stack overflow.' panic(F-40)
- [VM 메모리 한도](docs/decisions/project_memory_limit.md) — `MemAccount`, VM 전체 바이트 기준(F-41), eval마다 남는 메모리
- [C 호스트 메모리 함수](docs/decisions/project_c_mem_funcs.md) — `cl_vm_init_mem`, 상한은 `NULL` 대신 메모리 한도로
- [컴파일 단계 할당 실패](docs/decisions/project_compile_alloc_failure.md) — abort · 누수 없이 끝남, 퍼즈 `src/tools/alloc_fuzz/`
- [C API 할당 실패](docs/decisions/project_capi_alloc_failure.md) — VM 생성 `NULL`, 값 생성 'panic: OutOfMemory'
- [컴파일 오류 요약과 위치](docs/decisions/project_compile_error_report.md) — 요약에 이스케이프 없음, 리포트는 늘 1개
- [C API 헤더 동기화](docs/decisions/project_capi_header_sync.md) — lib 테스트가 `cyber.h` 함수를 링크로 검사
- [raw 포인터 차단](docs/decisions/project_deny_raw_ptrs.md) — `deny_raw_ptrs`(F-06)
- [C FFI 차단](docs/decisions/project_deny_ffi.md) — `deny_ffi`, 남은 것은 호스트 계약

## 런타임 · 동시성

- [코루틴](docs/decisions/project_coroutines.md) — 제너레이터, fiber, `CL_AWAIT`, 취소 · `scope`, `Future.wait_any`, Scope 준비 큐
- [spawn 스레드의 await](docs/decisions/project_spawn_nested_await.md) — 기다리는 그 작업만 직접 돌리고 나머지는 CPU 자리를 내주고 워커에게 맡김(F-07, N-178)
- [spawn 결과 소유권](docs/decisions/project_spawn_result_ownership.md) — `@sendable` 규칙, 버린 future는 끝까지 돈다
- [박스 전송](docs/decisions/project_box_send.md) — `^T`는 받는 힙에 복사, 전송을 돌리는 스레드의 memo로 공유 유지, 사용자 `@send`는 `dst.send(&f)`
- [spawn과 전역](docs/decisions/project_spawn_globals.md) — 힙 값을 담은 전역은 main 것, spawn 스레드가 쓰면 panic(`global_addr`)
- [scope의 스레드](docs/decisions/project_scope_spawn.md) — `s.spawn` 1단계(2026-12-20) 엄격 합류 · 빌림 거부, 2단계(2026-12-21) 협력 취소: 진입을 스레드 위 fiber로, 취소된 future의 `await`는 panic, 취소에 반응할 대기는 큐를 돕지 않음
- [meta.load 범위](docs/decisions/project_meta_load_root.md) — 메인 소스 폴더 아래만, `deny_ffi`가 막음(O-14)
- [프로그램 끝 정리 순서](docs/decisions/project_program_deinit_order.md) — main 지역 역순 → `@program_deinit`(F-29)
- [스택 이동 포인터 패치](docs/decisions/project_stack_ptr_patch.md) — main 프레임 · 간접 호출 지점(F-10)
- [`main`의 오류](docs/decisions/project_main_error.md) — `fn main() -> !T`의 오류는 panic, 종료 코드 1
- [`^T` 순환 탐지](docs/decisions/project_ref_cycles.md) — 프로그램 · spawn 스레드 끝에 남은 객체를 세어 panic, persist_main · retain 호스트 제외(F-43)

## 언어 · 컴파일러

- [빌림 모델](docs/decisions/project_borrow_model.md) — 비어휘적 수명, 쓰는 자리 검사, R6, 갈래가 주는 빌림, 남은 구멍
- [빌림의 쓰기 권한](docs/decisions/project_borrow_mutability.md) — `&T`도 관리되지 않는 값은 쓴다, 불변 주인의 span만 `[&const]T`(N-3), `&const T`는 미룸
- [제너레이터 빌림 매개변수](docs/decisions/project_generator_borrow_params.md) — 빌림 매개변수는 오류, `?T`가 `borrow_only` 상속
- [부분 이동](docs/decisions/project_partial_move.md) — 필드 상태, 옮긴 멤버에 대입하면 되살림(F-27 · F-79)
- [`&&T`를 거친 필드 주소](docs/decisions/project_ex_borrow_field_addr.md) — F-73, `isRefLike()`
- [`[&]T{...}` 리터럴 지역](docs/decisions/project_span_literal_local.md) — `persist_main` 맨 위 빌림 지역은 오류
- [컴파일러 · VM 고정 한계](docs/decisions/project_compiler_limits.md) — 지역 256 · 점프 거리 · 리터럴 길이를 컴파일 오류로
- [컴파일 타임 루프 결과](docs/decisions/project_ct_eval_loop_result.md) — 0회 루프 쓰레기 · 루프 안 return 수정
- [컴파일 타임 복합 대입](docs/decisions/project_cte_op_assign.md) — `t += 5`가 `t = 5`였던 F-20
- [오버로드 정확 일치](docs/decisions/project_overload_exact_match.md) — exact 먼저(F-21), 모호한 호출은 오류
- [`-` 가시성](docs/decisions/project_symbol_visibility.md) — 접근 노드와 선언 청크 비교(F-30 · F-116)
- [`try` 블록](docs/decisions/project_try_block.md) — 블록 · break로 낮춤, `else |err|:`(F-32)
- [`const` 템플릿 매개변수](docs/decisions/project_template_const_params.md) — `template.is_const_param_type`(F-28)
- [`type X const:`의 멤버](docs/decisions/project_type_const_members.md) — 조회는 alias처럼, 메서드는 생성 타입만, 템플릿은 오류(F-272)
- [`#` · `@` 표기](docs/decisions/project_sigils.md) — `symbol.usd`, hook 13개, intrinsic은 표준 모듈 이름으로
- [열린 범위](docs/decisions/project_open_ranges.md) — `a[..n]`, 슬라이스 인덱스 전용
- [평가 순서](docs/decisions/project_eval_order.md) — 왼쪽에서 오른쪽(F-98), `seqFlush`. 뒤 인자가 바꿀 참조는 미리 쥔다(`seqHoldNow`, N-211)
- [수 피연산자 대칭 변환](docs/decisions/project_number_operands.md) — `i * f` = `f * i`, 컴파일 타임 수 연산(F-206 · F-207)
- [중간 IR(MIR)](docs/decisions/project_mid_ir.md) — MLIR 아님, 소유권을 아는 place 기반 CFG IR 한 층. 계획 `docs/specs/2026-12-14-mid-ir-plan.md`(2026-12-18 기본 경로, startup 예산 +10%로 조정. 2026-12-20 트리 경로 삭제(M5), 못 내리는 꼴은 내부 컴파일 오류)
- [`sema.zig` 분할](docs/decisions/project_sema_split.md) — 13개 파일, 옛 이름은 `rg -n "fn name" src`
- [세션의 뒤늦은 메서드](docs/decisions/project_session_methods.md) — F-199 · F-202, 규칙 3 · 5는 사용자 확인 전

## 성능

- [문자열 탐색 SIMD](docs/decisions/project_string_index_simd.md) — 두 단계 벡터 루프
- [배열 인덱스 내부 호출](docs/decisions/project_array_index_calls.md) — 핫 경로를 식으로, 상수 접기, `add_mul_i16`
- [Map[str] 키 해시](docs/decisions/project_map_str_hash.md) — Zig Wyhash, `copy_str` opcode
- [문자열 보간](docs/decisions/project_string_interpolation.md) — 네이티브 `str.interpolate`
- [바이트코드 인라인](docs/decisions/project_bc_inline.md) — 1 ~ 5단계, `inline_sites` 트레이스, `bc_hot`
- [레지스터 레코드 필드](docs/decisions/project_bc_register_fields.md) — 필드를 레지스터로, `and_64` opcode
- [MIR 최적화 패스](docs/decisions/project_mir_opt.md) — 값 전달 · 다시 읽기 · 분기 잇기. fuel과 panic 순서를 지킨다
- [VM 빠른 길](docs/decisions/project_vm_fast_calls.md) — trait · 함수 값 호출, 참조 계수, 빌림 표시를 명령으로
- [다음 성능 계획](docs/specs/2026-12-25-perf-next-plan.md) — JIT 전에 std 기본 연산 → 참조 계수 쌍 지우기 → 컴파일 비용. 느린 벤치는 84 ~ 98%가 std 바이트코드. 1단계 끝(2026-12-25, 네 벤치 0.61배): 네이티브 str 비교 · int.parse · split · join, 슬라이스 grow는 바이트 이동. 2단계 1번 끝: `len()` · `s[i]` · `str_order`가 VM 명령(`gen_intrinsic`), scalar 아닌 인자(`^str`)는 호스트로, panic하는 명령은 `pushFCode`. 2단계 2번 끝(2026-12-26): `mir_pair.elideStrCopies`가 `copy_str` · `dtor_str` 짝을 읽기 · 옮기기 · 힙 읽기 세 규칙으로 지움(네 벤치 명령 0.44배), 남은 쌍은 5번(매개변수 borrow)의 몫. 2단계 3번 끝(2026-12-26): 값 캡처 루프가 버퍼를 표시하므로 `mir_elem.elideElemRetains`가 원소 사본의 `retain` · `drop`을 지움(closure · shapes −12%), 순서 바꾸기는 일부만 덮는 표시가 있으면 panic(`@borrow_check_reorder`)
- [미리 컴파일한 바이트코드](docs/decisions/project_precompiled_bytecode.md) — [검토] 시작 시간만 이득, 1순위는 core · std 스냅숏

## 컬렉션 · 문자열 · 출력 · REPL

- [Slice.append 버퍼 공유](docs/decisions/project_slice_append_aliasing.md) — 제자리 API(결정 3), `[]T` 복사의 Go 꼴 공유(결정 4)
- [Array.append 이동](docs/decisions/project_array_append_move.md) — 매개변수를 옮김(F-26)
- [Array의 NoCopy 원소](docs/decisions/project_array_nocopy_elem.md) — 순회는 `for a |&r|`(F-91)
- [`@deinit`만 있으면 NoCopy](docs/decisions/project_deinit_nocopy.md) — `@copy` 없는 타입은 옮겨짐, core만 예외(N-260)
- [REPL 결과 출력](docs/decisions/project_repl_result.md) — `_main_res`, 입력 묶기, 결과 포매터
- [복합 값 표시](docs/decisions/project_print_string.md) — `to_print_string`, `dump`
- [`str.from_utf8`](docs/decisions/project_str_from_utf8.md) — `str(bytes)`는 검증 안 함
- [REPL 조회 명령](docs/decisions/project_repl_commands.md) — `.help` · `.doc` · `.which` · `.bc`
- [REPL 모듈](docs/decisions/project_repl_modules.md) — `cli.new_vm()`(F-200), 세션 extern(F-203)

## 도구 · 표준 모듈

- [`cyber fmt`](docs/decisions/project_fmt.md) — `src/format.zig`, 줄 재배치 없음
- [`cyber doc`](docs/decisions/project_cli_doc.md) — 매뉴얼 · 에이전트 안내 내장
- [LSP 설계](docs/specs/2026-11-12-lsp-design.md) — `cyber-lsp`, 단계와 절별 기록, 서버 작업 뒤 접두사 퍼징 다시
- [누수는 테스트 실패](docs/decisions/project_test_leak_checks.md) — 케이스마다 `SafeAllocator`(F-153)
- [테스트 할당자 스택 0프레임](docs/decisions/project_test_alloc_stack_traces.md) — 누수 위치는 `CYBER_TEST_STACK_FRAMES=7`로, lib · cli · lsp는 `unit_test_runner.zig`
- [`regex`](docs/decisions/project_std_regex.md) — Rust `regex` 기준, Pike VM, ripgrep 차분 퍼징
- [`peg`](docs/decisions/project_std_peg.md) — LPeg `re` 부분집합, LPeg 차분 퍼징
- [`time`](docs/decisions/project_std_time.md) — 타입 넷, 시스템 zoneinfo, Python 차분 시험
- [`os.cmd`](docs/decisions/project_os_cmd.md) — 복사되는 `Cmd`, pipefail, 스트리밍 · `detach`
- [`random`](docs/decisions/project_std_random.md) — 0.5.1, 같은 시드 같은 수열은 매뉴얼의 약속(F-225)
- [배열 모듈 `numeric`](docs/specs/2026-12-29-nd-array-design.md) — 데이터 처리용 · rank 1과 2 · 순수 Zig 커널. 범위 인덱스는 뷰, `==`는 마스크(2단계), `std`는 표본. `int` · `f32` 원소와 `take` 포함, 0.5.18로 나감, `nd`에서 개명(2026-12-30)
- [`str.lower` · `upper` 유니코드](docs/decisions/project_unicode_case.md) — Python · Rust식 전체 매핑과 Final_Sigma, UCD 18.0.0 표, Python 차분
- [`os.Dir.walk`](docs/decisions/project_os_walk.md) — Zig식 깊이 우선 `Walker`, 정렬 없음, 링크 따라가지 않음
- [컬렉션 식 기각](docs/decisions/project_collection_expr.md) — comprehension · `map` · `filter` 대신 `for`, 옛 study 11장 3.7에서 옮김
- 문서 사이트: 첫 화면 · 매뉴얼 · API · playground · tour. 매뉴얼 예제는 기준선 검사(`task docs:check`), tour 수업은 wasm 검사(`task tour:check`). tour 예제는 도메인 모델링 · 함수형 방식(`docs/decisions/project_docs_site.md`)
