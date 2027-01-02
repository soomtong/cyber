# 결정 문서 색인

`docs/decisions/`의 결정 202개를 주제별로 한 줄씩 모았다. 제목만 보고 고른 뒤 본문을 연다. 본문 첫 줄 아래의
`상태:` 줄이 구현 여부와 사용자 결정을 적는다.

- 표시: [기각] 하지 않기로 함, [미착수] 조사만 함, [검토] 결정 전 검토. 표시가 없으면 결정 · 구현된 것
- 발견 이슈 F-번호는 `docs/study/10-findings-register.md`
- 새 결정 문서를 쓰면 맞는 절에 한 줄을 더한다. 형식은 `- [이름](파일) — 제목`

## 빌드 · 릴리스 · 방향

- [direction](project_direction.md) — 이 fork의 용도와 방향
- [fork_release_ci](project_fork_release_ci.md) — fork(soomtong/cyber) 릴리스와 CI에서 정한 것
- [zig_017_upgrade](project_zig_017_upgrade.md) — Zig 0.17 업그레이드에서 정한 것
- [zig_cache_prune](project_zig_cache_prune.md) — `.zig-cache/o` 부분 정리는 안전하지 않다
- [drop_wasm_freestanding](project_drop_wasm_freestanding.md) — wasm32-freestanding 빌드를 지원하지 않는다
- [planned_features](project_planned_features.md) — 매뉴얼의 Planned 항목 정리
- [tree_sitter](project_tree_sitter.md) — tree-sitter 문법 (`exts/tree-sitter`)
- [test_leak_checks](project_test_leak_checks.md) — 메모리 누수는 테스트 실패다
- [local_vm_test](project_local_vm_test.md) — VMPal 골든 VM의 복제본에서 Linux · Windows의 CI 단계를 로컬로 돌린다(메인 PC만, 원격 CI는 그대로)
- [windows_installer](project_windows_installer.md) — Windows 설치 프로그램(Inno Setup): `Program Files\cyberscript`와 시스템 PATH
- [test_alloc_stack_traces](project_test_alloc_stack_traces.md) — 테스트 할당자는 할당 위치 스택을 잡지 않는다(`CYBER_TEST_STACK_FRAMES`로 켬): verify 53분 → 9분, CI Debug job 영향
- [general_purpose](project_general_purpose.md) [검토] — 정적 타입 스크립트에서 범용 언어로: 의존성 관리 · 툴체인 명령 · 컴파일 캐시 · 1.0 약속

## 빌림 · 이동 · 메모리 모델

- [borrow_model](project_borrow_model.md) — 빌림 모델: 지역에 저장된 빌림을 세고, 그 지역의 마지막 사용 뒤에 풀린다
- [borrow_mutability](project_borrow_mutability.md) — `&T`는 읽기 전용이 아니다: `&`/`&&`는 무효화로 갈린다, 불변 주인(`str`)의 span은 `[&const]T`, `&const T`는 미룸
- [alias_exclusivity](project_alias_exclusivity.md) — 전역 · `^` 뒤 자리의 빌림을 실행 시간에 검사한다
- [scope_return_summary](project_scope_return_summary.md) — `scope` 함수의 반환 요약(`Func.scope_inner`)과 본문 검사 뒤 판정으로, 안쪽 리스트로 빌리는 호출 결과를 잡는 곳을 오류로(N-325)
- [branch_marks](project_branch_marks.md) — 가지 식이 준 빌림의 표시를 갈래 안에서 정한다(갈래 태그 먼저, 범위는 나중, N-220 · N-234 · N-336 · N-338 · N-340)
- [last_use](project_last_use.md) — 마지막 사용: 암시적 이동 · 갈래 안 이동 · 버퍼 재사용
- [partial_move](project_partial_move.md) — 부분 이동의 상태 모델과 관리 멤버 지원
- [ex_borrow_field_addr](project_ex_borrow_field_addr.md) — `&&T`를 거친 필드의 주소
- [generator_borrow_params](project_generator_borrow_params.md) — 제너레이터는 빌림 매개변수를 받지 않는다, `?&T`는 빌림 컨테이너다
- [span_literal_local](project_span_literal_local.md) — `[&]T{...}` 리터럴을 지역에 넣을 때의 IR 순서
- [span_arg](project_span_arg.md) — 인자 자리의 `[]T` · `Array[T]` · `[N]T` → `[&]T`
- [array_append_move](project_array_append_move.md) — `Array.append`는 값을 옮긴다, 성장은 복사 대신 이동한다
- [array_nocopy_elem](project_array_nocopy_elem.md) — `Array`는 복사할 수 없는 원소를 담는다: 옮겨 넣고, 빌려 읽고, 빌려 순회한다
- [deinit_nocopy](project_deinit_nocopy.md) — `@copy` 없이 `@deinit`만 있는 타입은 `NoCopy`다(core 타입만 예외)
- [slice_append_aliasing](project_slice_append_aliasing.md) — Slice.append의 버퍼 공유와 누수
- [closure_copy_capture](project_closure_copy_capture.md) — 람다의 값 캡처
- [ref_cycles](project_ref_cycles.md) — `^T` 순환을 프로그램 끝에서 찾아 panic한다
- [print_view](project_print_view.md) — 출력은 빌리고, `for`의 커서는 `&&`, `?%T`는 값도 받는다

## 타입 · 심볼

- [branded_types](project_branded_types.md) — branded type(newtype) 지원 검토
- [error_sets](project_error_sets.md) — error set 타입
- [effect_native_notes](project_effect_native_notes.md) — [미착수] effect를 내장한 언어(Blood · Telos) 메모: R 채널 설계의 입력
- [template_const_params](project_template_const_params.md) — `const` 템플릿 매개변수의 값 종류
- [type_const_members](project_type_const_members.md) — `type X const:`의 멤버: 조회는 alias처럼, 메서드는 생성 타입만
- [symbol_visibility](project_symbol_visibility.md) — `-` 가시성 강제
- [overload_exact_match](project_overload_exact_match.md) — 오버로드 선택: 정확한 타입 일치 우선
- [ct_overload_static_types](project_ct_overload_static_types.md) — [검토] 컴파일 시간 오버로드: 타입으로 고르고 인자는 한 번 계산
- [operator_lookup](project_operator_lookup.md) — 모듈 수준 연산자 함수: 양쪽 피연산자 조회
- [display_trait](project_display_trait.md) — `Display` trait: 사용자 타입의 글꼴
- [enum_traits](project_enum_traits.md) — enum · choice의 `with Trait`
- [enum_cases](project_enum_cases.md) — `E.cases()`: enum의 모든 case
- [enum_from_name](project_enum_from_name.md) — `E.from_name`, 키워드 case, 시간 타입의 `Display`
- [sigils](project_sigils.md) — `#` · `@` 표기의 경계
- [number_operands](project_number_operands.md) — 수 피연산자의 대칭 변환, 리터럴 식은 대상 타입, `const`는 런타임과 같은 값
- [int_overflow](project_int_overflow.md) — 정수 넘침: 부호 있는 산술은 panic

## 문법 · 제어 흐름

- [colon_literals](project_colon_literals.md) — 맵과 구조체 리터럴의 짝을 `key: value`로(2026-12-25)
- [chain_continuation](project_chain_continuation.md) — 다음 줄의 `.name`이 체인을 잇는다
- [bang_else_spacing](project_bang_else_spacing.md) — `!else`는 붙여 쓴다
- [else_capture](project_else_capture.md) — `else opt |x|:`
- [none_default](project_none_default.md) — `x !else none`과 `if (c) x else none`의 `?T`
- [optional_chaining](project_optional_chaining.md) — 옵셔널 체이닝 `?.`
- [try_block](project_try_block.md) — `try` 블록
- [multi_assign](project_multi_assign.md) — 다중 대입과 한 줄 `?else return`
- [dot_case_call](project_dot_case_call.md) — 점 줄임 꼴 호출 `.case(payload)`
- [const_local](project_const_local.md) — 함수 본문의 `const`
- [const_aggregates](project_const_aggregates.md) — 문자열을 가진 const 구조체 · 고정 배열
- [index_multi](project_index_multi.md) — 여러 인덱스 `m[r, c]`, 사용자 타입의 섞인 범위 `g[0..2, 1]`은 `Range` 값(열린 끝 `int.max`, `Range.within`)
- [open_ranges](project_open_ranges.md) — 시작 · 끝이 없는 범위
- [range_step](project_range_step.md) — 건너뛰는 범위 `(a..b).step_by(k)`
- [for_fallible_iter](project_for_fallible_iter.md) — `for`: 실패할 수 있는 반복자
- [result_if_unwrap](project_result_if_unwrap.md) [기각] — `!T`의 `if` 언랩은 넣지 않는다
- [collection_expr](project_collection_expr.md) [기각] — 컬렉션 식(comprehension)은 넣지 않는다
- [eval_order](project_eval_order.md) — 피연산자의 평가 순서. 뒤 피연산자의 구문 트리를 미리 보고 바뀔 값을 쥔다(N-211 ~ N-213)
- [main_error](project_main_error.md) — `main`이 돌려준 오류

## 컴파일러 · 컴파일 타임

- [sema_split](project_sema_split.md) — `sema.zig` 분할
- [compiler_limits](project_compiler_limits.md) — 컴파일러 · VM의 고정 한계와 그 처리
- [ct_eval_loop_result](project_ct_eval_loop_result.md) — 컴파일 타임 본문의 루프 · switch 결과
- [cte_op_assign](project_cte_op_assign.md) — 컴파일 타임 평가의 복합 대입
- [global_init_order](project_global_init_order.md) — 전역 초기화 순서와 초기화식 검사
- [compile_error_report](project_compile_error_report.md) — 컴파일 오류 요약의 ANSI 색 · 구조화된 위치 · eval 결과 주석
- [compile_alloc_failure](project_compile_alloc_failure.md) — 컴파일 단계의 할당 실패 처리
- [mid_ir](project_mid_ir.md) [진행] — 중간 IR(MIR) 한 층: MLIR이 아니라 소유권을 아는 CFG IR. 계획 `docs/specs/2026-12-14-mid-ir-plan.md`. 2026-12-18 기본 경로, 2026-12-20 트리 경로 삭제(M5)
- [mir_opt](project_mir_opt.md) — MIR 최적화 패스: 집합체 나누기 · 복사와 상수 전달 · 경계 검사 제거 · 분기 잇기, 지켜야 할 것(fuel · panic 순서 · `undef`), 하지 않는 일
- [vm_fast_calls](project_vm_fast_calls.md) — trait · 함수 값 호출, 풀 할당, 참조 계수, 빌림 표시를 VM 명령으로. 옵션의 `str` · `^Dyn[T]`는 캡처로 옮긴다(`^T`는 아직 아님)

## 런타임 · 동시성

- [coroutines](project_coroutines.md) — 코루틴: 옛 fiber API의 제거 경위와 현재 상태
- [generator_take](project_generator_take.md) — 제너레이터의 `take`
- [spawn_nested_await](project_spawn_nested_await.md) — spawn 스레드 안의 `await`(기다리는 작업만 직접 돌리고 나머지는 워커에게, N-178)와 스레드 panic 메시지 전달
- [spawn_result_ownership](project_spawn_result_ownership.md) — spawn 결과의 전달과 Future 소유권
- [box_send](project_box_send.md) — 박스 `^T`를 spawn으로 보내기: 받는 힙에 복사, 한 번의 전송 안에서는 memo 표로 공유 유지, 해제 훅으로 주소 재사용 차단
- [spawn_globals](project_spawn_globals.md) — 힙 값을 담은 전역은 main 스레드의 것, spawn 스레드가 쓰면 panic(`global_addr`)
- [scope_spawn](project_scope_spawn.md) [1단계 구현] — `scope` 블록의 스레드 `s.spawn`: 엄격 합류(스레드가 블록 밖으로 새지 않음), 취소는 2단계
- [meta_load_root](project_meta_load_root.md) — `meta.load`는 메인 소스 폴더 아래만, `deny_ffi`가 막음(O-14)
- [program_deinit_order](project_program_deinit_order.md) — 프로그램 끝의 정리 순서: main 지역 다음 전역(선언 역순), 소멸한 전역을 쓰면 panic, 세션 전역은 세션 끝까지
- [stack_ptr_patch](project_stack_ptr_patch.md) — 스택 이동 때의 스택 포인터 패치 구멍
- [stack_limit](project_stack_limit.md) — VM 스택 상한과 'Stack overflow.' panic
- [memory_limit](project_memory_limit.md) — VM 메모리 한도와 `OutOfMemory` panic
- [vm_interrupt](project_vm_interrupt.md) — VM 실행 중단: interrupt와 fuel

## 임베딩 · C API · 보안

- [embedding_agent_loop](project_embedding_agent_loop.md) — libcyber 임베딩 검토 (에이전트 루프용)
- [embedding_module_allowlist](project_embedding_module_allowlist.md) — 임베딩: 스크립트가 쓸 수 있는 모듈의 허용 표
- [tars_agent_runtime_review](project_tars_agent_runtime_review.md) — tars-linux 내장 에이전트 요구사항 초안 검토 (Cyber 런타임 관점)
- [vm_validate](project_vm_validate.md) — `cl_vm_validate`는 세션을 리셋하지 않는다
- [c_mem_funcs](project_c_mem_funcs.md) — C 호스트용 메모리 함수 훅 `cl_vm_init_mem`
- [capi_alloc_failure](project_capi_alloc_failure.md) — C API의 할당 실패: VM 생성과 값 생성
- [capi_header_sync](project_capi_header_sync.md) — C API 헤더와 export 동기화 · print 콜백의 스레드 인자
- [deny_raw_ptrs](project_deny_raw_ptrs.md) — 신뢰하지 않는 스크립트의 raw 포인터 차단 `deny_raw_ptrs`
- [deny_ffi](project_deny_ffi.md) — 신뢰하지 않는 스크립트의 C FFI 차단 `deny_ffi`
- [session_methods](project_session_methods.md) — 세션의 뒤 입력이 앞 입력의 타입에 메서드를 선언한다

## 성능

- [startup_compile_cost](project_startup_compile_cost.md) — 시작 · 컴파일 비용 점검 (0.4.3 → 0.5.9 뒤)
- [compile_long_functions](project_compile_long_functions.md) [검토] — 긴 함수의 컴파일이 제곱 이상으로 는다(호출마다 따로 붙는 취소 패드, 고치는 방향은 패드 사슬). table_convert 시작 시간의 단계별 몫(Windows). 의미 분석 회귀는 `docs/specs/2026-12-25-perf-next-plan.md`
- [lazy_hook_bodies](project_lazy_hook_bodies.md) — `@` 함수 본문도 닿을 때만 검사하고 생성하기(성능 계획 3단계): `needsBody`의 `@` 규칙을 지우고 IR 없이 찾는 것만 따로 지킨다. trait 구현은 trait 객체를 만들 때 닿게 한다
- [lazy_codegen](project_lazy_codegen.md) — [미착수] 함수 코드를 첫 호출 때 만들기: 인라인을 줄이면 실행이 더 잃어 접고, 형식마다 갈리는 파서처럼 실행이 쓰지 않는 함수의 코드 생성을 미루는 안. 바이트코드 절대 주소와 스레드가 걸림돌
- [lazy_body_parse](project_lazy_body_parse.md) — 내장 모듈 함수 본문의 파싱도 닿을 때로 미루기: 토큰화는 전부, 들여쓴 본문은 범위만 남기고 닿으면 그 범위만 다시 토큰화해 파싱한다. 오류 복구는 전부 파싱
- [lazy_instance_bodies](project_lazy_instance_bodies.md) — 템플릿 인스턴스 본문도 닿을 때만 검사하고 생성하기: `needsBody`의 인스턴스 규칙을 지우고 타입으로 찾는 해제 함수와 `str` intrinsic만 따로 지킨다
- [bc_inline](project_bc_inline.md) — 바이트코드 생성 단계의 작은 함수 인라인 (1단계: leaf 함수)
- [bc_register_fields](project_bc_register_fields.md) — 레지스터에 있는 레코드의 필드 접근과 인라인 `&지역` 인자 묶기
- [array_index_calls](project_array_index_calls.md) — 배열 인덱스 · 순회 · append의 내부 호출 줄이기
- [map_str_hash](project_map_str_hash.md) — Map[str] 키 해시를 네이티브로
- [string_index_simd](project_string_index_simd.md) — 문자열 탐색(`str.index`) SIMD 개선
- [string_interpolation](project_string_interpolation.md) — 문자열 보간 성능
- [rc_pairs_across_calls](project_rc_pairs_across_calls.md) [결정] — 참조 계수 쌍을 호출 너머로 지울 조건: 2를 골라 N-56을 루프 · 인자 기록으로 먼저 닫음(2026-12-26), 루프 원소 쌍 지우기도 마침(`mir_elem.zig`, closure · shapes −12%)
- [merge_sort](project_merge_sort.md) — `sort` · `sort_by_key`를 안정 병합 정렬로
- [precompiled_bytecode](project_precompiled_bytecode.md) — [보류] 미리 컴파일한 바이트코드 · 실행을 넘는 캐시. 본문 파싱 미루기를 먼저
- [jit_gate](project_jit_gate.md) [검토] — JIT 컴파일러: 구현 전, 준비 단계 계획은 `docs/specs/2026-12-24-jit-plan.md`(MIR 최적화 먼저, 관문 뒤 MIR 입력 JIT). 관문 앞의 다음 일은 `docs/specs/2026-12-25-perf-next-plan.md`(std 기본 연산, 참조 계수 쌍, 컴파일 비용)

## 컬렉션 · 문자열 · 수

- [collection_append_cap](project_collection_append_cap.md) — `Array` `+=` · `Slice` `<<`, `Slice.ensure_cap`, `Span.to_slice`
- [slice_eq](project_slice_eq.md) — 슬라이스 `==`는 원소를 비교, `max_by_key` · `min_by_key`, 제너레이터 `collect`
- [map_place](project_map_place.md) — `m[k]`는 자리, `Map.get_or_put`
- [heap](project_heap.md) — `Heap[T]`: 우선순위 큐
- [sort_closures](project_sort_closures.md) [검토] — 정렬과 지역을 캡처하는 클로저: 설계 검토
- [str_from_utf8](project_str_from_utf8.md) — `str.decode` 폐기와 `str.from_utf8`
- [str_byte](project_str_byte.md) — `str(byte)`는 같은 값의 rune
- [str_runes](project_str_runes.md) — `str.runes()`: 문자열을 rune 단위로 돌기
- [rune_class](project_rune_class.md) — 룬 분류 · `str(runes)` · `split()`
- [unicode_case](project_unicode_case.md) — `str.lower` · `str.upper`의 유니코드 대소문자 매핑
- [int_parse_base](project_int_parse_base.md) — 정수의 진법 파싱과 음수의 진법 `fmt`
- [float_places](project_float_places.md) — float의 소수 자릿수 `fmt`
- [parse_fixed](project_parse_fixed.md) [기각] — 소수를 정수 단위로 읽는 표준 함수는 넣지 않는다
- [math_abs](project_math_abs.md) — `math.abs`가 정수도 받는다
- [math_angles](project_math_angles.md) — 각도 변환 `deg_to_rad` · `rad_to_deg`
- [print_string](project_print_string.md) — `print` · `%{}`의 복합 값 표시
- [duration_format](project_duration_format.md) — `Duration.format`의 단위 선택과 `Duration.round`

## 표준 모듈

- [std_module_pages](project_std_module_pages.md) — 표준 모듈 페이지 `docs/std/`: 모듈별 입구(용도 · gotcha · 예제 발췌), `cyber doc --std`, 사이트의 `std/`, 발췌와 코드 블록의 검사
- [std_json_toon](project_std_json_toon.md) — 표준 모듈 `json` · `toon`, 엄격한 디코드, JSONC 옵션 · JSON Lines
- [std_path](project_std_path.md) — 표준 모듈 `path`
- [std_peg](project_std_peg.md) — 표준 모듈 `peg`
- [std_random](project_std_random.md) — 표준 모듈 `random` (0.5.1)
- [std_semver](project_std_semver.md) — 표준 모듈 `semver`, npm 범위 문법
- [std_diff](project_std_diff.md) — 새 모듈 `diff`: Myers 편집, unified 패치 만들기 · 읽기 · 적용
- [std_log](project_std_log.md) — 새 모듈 `log`: slog 꼴 키-값 짝(오버로드 0–6), text · JSON Lines, 설정은 Zig 프로세스 전역
- [test_runner](project_test_runner.md) — `test.run`(케이스마다 스레드, it · skip · only · on_main · bench, eq diff)과 `cyber test`(파일마다 프로세스)
- [std_cron](project_std_cron.md) — 새 모듈 `cron`: Vixie 5필드, `next`의 DST 규칙, `wait`
- [http_cookie_csrf](project_http_cookie_csrf.md) — `http_server`의 쿠키(`Response.cookies`) · CSRF 토큰
- [os_sysinfo](project_os_sysinfo.md) — `os.uptime` · `memory` · `process_memory` · `disk_usage` · `load_avg` · `user`
- [mime_escape_html](project_mime_escape_html.md) — 새 모듈 `mime`(확장자 → 타입), `encoding.escape_html`
- [time_every](project_time_every.md) — `time.every` 틱 생성기, 놓친 틱 버리기
- [term_layout](project_term_layout.md) — `term`의 줄바꿈 · 자르기 · 표 · 커서 · 진행 표시줄
- [term_keys](project_term_keys.md) — `term.raw` 키 입력 · `select` · `confirm`, 터미널 되돌리기, `os` stdin 버퍼 공유
- [std_regex](project_std_regex.md) — 표준 모듈 `regex`
- [std_stdin](project_std_stdin.md) — 표준 입력: 줄 입력 · 파이프 · 숨김 입력
- [std_time](project_std_time.md) — 표준 모듈 `time`
- [std_ndarray_todo](project_std_ndarray_todo.md) — numpy 같은 배열 모듈 `numeric`: 조사와 정한 것, 설계는 `docs/specs/2026-12-29-nd-array-design.md`(구현됨, 2026-12-30)
- [std_ndarray_survey](project_std_ndarray_survey.md) [검토] — numpy · Rust `ndarray` · Zig · Arraymancer 비교, 언어 준비 상태(2026-12-21 준비 끝)
- [std_gap_js_numpy](project_std_gap_js_numpy.md) [검토] — JavaScript · Node/Bun · numpy 대비 빠진 API, 끝 두 절에 Node v26 · Bun v1.5 재검토(2026-12-31)
- [janet_api_review](project_janet_api_review.md) [검토] — Janet API에서 참고할 모듈 · 기능
- [os_cmd](project_os_cmd.md) — `os.cmd`: 명령을 값으로, `os.which`와 `PATH` 찾기
- [dotenv](project_dotenv.md) — `.env` 읽기: `os.load_env_file` · `os.parse_env`, 덮지 않음, 치환 없음, 잘못된 줄은 오류
- [os_error_names](project_os_error_names.md) — OS 오류의 표준 이름
- [os_file_text_bytes](project_os_file_text_bytes.md) — `os` 파일 함수의 텍스트 · 바이트 이름
- [os_files](project_os_files.md) — `os`: 파일 다루기 함수 보강
- [windows_long_path](project_windows_long_path.md) — Windows의 260자 넘는 경로: `\\?\` 접두어와 `longPathAware` 매니페스트
- [seq_access_args](project_seq_access_args.md) — `first` · `get(i)` · `count(pred)`, enum 값의 `name()`, `parse_args`의 `--`와 모르는 옵션(종료 코드 2)
- [os_walk](project_os_walk.md) — `os.Dir.walk`: 깊이 우선 Walker
- [net](project_net.md) — `net` · `http`: 네트워크 모듈
- [backend_server](project_backend_server.md) — 세 번째 용도: Node.js · Bun 대신 쓰는 백엔드. 리버스 프록시 · Redis 뒤의 API 백엔드로 한정
- [redis](project_redis.md) [구현: 클라이언트 · Pub/Sub · 풀] — `redis` 모듈: RESP3(RESP2로 내려감), 서버 오류 · 자동 재연결 · 연결 풀 · timeout · 채널 명령의 결정, 클라이언트 비교
- [http_server](project_http_server.md) [구현: `serve` · `serve_parallel`] — HTTP/1.1 서버: 종료 옵션, 한도 기본값, 연결 한도 · 거절 · 헤더 처리에서 정한 것
- [http_server_compare](project_http_server_compare.md) [비교 · 미결정] — HTTP 서버 모듈: Go · Rust · Node · Bun · Python · Nim · Zig 비교와 Cyber 설계 제안
- [schedule](project_schedule.md) — 타이머 · 시한 · 재시도 스케줄

## 도구 · REPL

- [fmt](project_fmt.md) — `cyber fmt` 포매터
- [fmt_brace_style](project_fmt_brace_style.md) — 포매터의 중괄호 리터럴 스타일과 주변 포매터의 구성 철학
- [cli_doc](project_cli_doc.md) — `cyber doc` 매뉴얼과 에이전트 안내
- [agent_skill](project_agent_skill.md) — [진행] 코딩 에이전트용 Cyber 스킬: `cyber doc --skill` 내보내기와 drift 검사 계획, 7단계까지 끝
- [repl_result](project_repl_result.md) — REPL 맨 표현식의 값 출력
- [repl_commands](project_repl_commands.md) — REPL 조회 명령: `.doc` · `.which` · `.bc`
- [repl_modules](project_repl_modules.md) — REPL 세션이 가져오는 모듈: CLI가 자기 VM에 준다
- [flix_seven_questions](project_flix_seven_questions.md) — Flix의 일곱 질문을 Cyber에 대 보기: URL 캐시, LSP 완성 순위(측정), 결정적 출력, REPL 재선언 문구
- [csv](project_csv.md) — `csv` 모듈: parse · format · decode · encode, 관대한 읽기와 엄격한 따옴표
- [std_toml](project_std_toml.md) — `toml` 모듈: TOML 1.1, `json`과 같은 꼴, 지역 날짜시각 타입, 모르는 키 목록
- [coap](project_coap.md) [구현: 코덱 · 클라이언트 · 서버 · Observe] — `coap` 모듈(RFC 7252): 라이브러리 비교, 시간 제한 · 토큰 · Block2 · 응답 맞추기의 결정
- [postgres](project_postgres.md) [구현: 1 · 2 · 3단계] — `postgres` 모듈: wire 프로토콜, extended protocol의 text 인자, 행 → struct, `last_error` · `connect(&&why)`, SCRAM, 풀(`get`), TLS(`sslmode`)
- [mysql](project_mysql.md) [구현: 4 · 5단계] — `mysql` 모듈: protocol 41, prepared statement와 바이너리 행 → MySQL 텍스트, caching_sha2(전체 인증은 TLS · 소켓만), `ssl-mode`, LOCAL INFILE 거부, `transaction` · 풀 · `KILL QUERY`
- [sqlite](project_sqlite.md) [구현] — `sqlite` 모듈: amalgamation 3.55 내장(Zig 바인딩), `postgres` 꼴 API, `?` · `$1`, 제 타입에서만 변환, `busy_timeout` · `foreign_keys` 기본, 블로킹 호출, `wal` 옵션과 Litestream
- [pool](project_pool.md) [구현] — `pool` 모듈: 세 클라이언트 풀의 공통 관리(`Core[T]`, `get` · `give_back` · `Slot`, 대기열 · 수명), deadpool · puddle · generic-pool 비교
- [tls](project_tls.md) [구현] — `tls` 모듈: Zig `tls.Client`를 소켓 없이 바이트로, 덜 온 레코드는 소비 없이 다시, 핸드셰이크는 같은 엔트로피로 처음부터 다시 돌림
- [cbor](project_cbor.md) — `cbor` 모듈(RFC 8949): 다른 언어의 라이브러리 비교와 엄격한 읽기, 정수 키, 태그의 결정
- [binary](project_binary.md) — `binary` 모듈: 바이트 속 정수 · 실수 읽기 · 쓰기와 `Reader`
- [compress](project_compress.md) — `compress` 모듈: gzip · zlib · deflate 양방향, zstd · xz 풀기, 매직 바이트로 찾기
- [signal](project_signal.md) — `os.trap`: 신호를 적어 두고 `try_wait` · `wait`로 받는다, `os.pid` · `send_signal`
- [future_timeout](project_future_timeout.md) — `time.await_timeout`(시간 제한 `await`, `error.TimedOut`)와 `Future.await_all`
- [net_unix_udp](project_net_unix_udp.md) — `net.connect_unix` · `listen_unix`(파일은 남김), `net.udp_bind` · `send_to` · `recv_from`, 멀티캐스트(`join_group` · `set_multicast` · `reuse_port`)와 `recvmsg`
- [net_stop_waits](project_net_stop_waits.md) — `net`의 대기를 100 ms씩 끊어, 막힌 spawn 스레드가 프로그램 끝 · interrupt에 멈춤
- [http_download](project_http_download.md) — `http.download`: 2xx 본문을 `.part`를 거쳐 파일로, `io.Reader` 스트리밍은 미룸
- [io_blocking_model](project_io_blocking_model.md) — 동기 꼴 함수 하나, 동시성은 부르는 쪽이, `try_` · `Duration` 이름 규칙, `Duration`을 core로
- [c10k_server_todo](project_c10k_server_todo.md) [미착수] — 연결 1만 개를 받는 웹 서버: fiber poller, HTTP 서버 모듈, 부하 측정
- [http_proxy](project_http_proxy.md) — `http`의 프록시: 환경 변수(대문자 `HTTP_PROXY` 제외) · `no_proxy` · loopback 제외, `Options.proxy`, `CONNECT` 터널, Zig 클라이언트 복사
- [os_watch](project_os_watch.md) — `os.watch`: 바뀜을 묶음(`[]Change`)으로 `wait`, 50 ms debounce, 재귀 기본, inotify · FSEvents(dlopen) · `ReadDirectoryChangesW`
- [const_span](project_const_span.md) — 읽기 전용 span `[&const]T`(`ConstSpan[T]`), `str.span()`이 돌려줌, `[&]T` · 슬라이스에서 암묵 변환, findings N-3
- [docs_site](project_docs_site.md) — 문서 사이트 개편: 첫 화면 · 옆 목차 · 검색 · 테마, 매뉴얼 예제 기준선 검사, 대화형 tour(`tour.md`, wasm 검사), 도메인 모델링 방식의 예제
- [data_examples](project_data_examples.md) — Data 예제 2차(text_diff · json_query · csv_check · col_stats), 컴파일러 · 런타임은 고치지 않고 마찰을 모아 언어 세션에 넘김
- [domain_examples](project_domain_examples.md) — 범주별 도메인 예제(`examples/<범주>/`): 원본은 그대로 두고 같은 동작을 도메인 중심으로 다시 씀, 원본 대조 스크립트, std 병합 때 바꿀 자리 표
- [example_friction_std](project_example_friction_std.md) [완료] — 데이터 예제의 std 마찰: 목록 `any` · `all` · `index_by`, 10진만 읽는 `float.parse`, `fmt`의 `exp`, `term.display_width`, `csv.parse_rows`
- [case_payload_borrows](project_case_payload_borrows.md) — case payload를 빌린 채 case 바꾸기(N-229 · N-230 · N-231): 대상은 payload에 숫자 아닌 값을 가진 case 타입, span 원소는 빌리는 순간 표시
- [param_borrow](project_param_borrow.md) [결정] — 관리형 매개변수를 +0으로 받을지(성능 계획 2단계 5번): `^T`처럼 타입으로 정하기(권함) · 본문으로 추론 · `&str` 선언, `#[bind]` 계약, `sink`
- [consume_members](project_consume_members.md) [결정] — `meta.consume`은 타입의 `@deinit`만 건너뛰고 멤버는 정리한다. 검사는 `move`와 같다
- [send_verify](project_send_verify.md) — 사용자 `@send`가 만든 인자 복사본의 탈출 · 섞임을 전송 끝에 검사, 위반 시 새 스레드를 VM 끝까지 버림(N-301)
- [dyn_send](project_dyn_send.md) — 트레이트 객체 `^Dyn[T]` 전송: 타입으로 찾는 `@sendObject[S]` hook, 보낼 수 없는 S는 런타임 panic
- [closure_send](project_closure_send.md) — 클로저 `Func[...]` 전송: 새 함수 객체, 캡처 칸은 칸 객체의 type id로 찾는 `@sendObject` hook, 전송 표로 공유 보존
- [vector_send](project_vector_send.md) — 벡터 `[N]T` · `[..N]T` 전송: 원소별 `@send`, 부분 벡터는 길이까지, 크기 0 벡터 `@copy` 수정
- [std_crypto](project_std_crypto.md) — 새 모듈 `crypto`: 무작위 nonce `seal` · `open`, Ed25519 · P-256, argon2id 기본 비밀번호 해시와 비용 한도, hkdf
- [std_dns](project_std_dns.md) — 새 모듈 `dns`: 타입별 질의와 `query`, resolv.conf · Windows 서버, TCP 재질의, 압축 포인터 · 위조 답 방어
- [std_websocket](project_std_websocket.md) — 새 모듈 `websocket`: `recv`로 당겨 받기, 자동 pong, close 코드 규칙, 크기 상한 · 마스킹 · UTF-8 검사
- [http_server_stream](project_http_server_stream.md) — `http_server` 스트리밍 응답 `Response.stream`, SSE `events`, 101 뒤 `takeover`와 `websocket.upgrade`
- [os_pty](project_os_pty.md) — `os.Cmd.start_pty` → `os.Pty`: 새 세션 · 제어 터미널로 fork · exec, 청크 `read`와 `read(timeout)`, hangup 뒤 그룹 `SIGKILL`, `expect`는 패키지
- [std_archive](project_std_archive.md) — 새 모듈 `archive`: tar · tar.gz · zip `extract` · `create` · `open` · `writer`, Zig는 형식 · Cyber는 정책, Python `data` 필터보다 좁은 풀기 안전 · 크기 · 항목 한도
- [std_xml](project_std_xml.md) — 새 모듈 `xml`(순수 Cyber): 트리 · 이벤트 · ElementTree식 작은 경로 · 직렬화, 선언 있는 DTD는 `error.Dtd`, 엔티티는 다섯과 문자 참조만
