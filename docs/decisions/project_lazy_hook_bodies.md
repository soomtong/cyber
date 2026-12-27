# `@` 함수 본문도 닿을 때만 검사하고 생성하기 (성능 계획 3단계)

작성일 2026-12-27. 기준 HEAD `a6eb0916`.

상태: 구현(2026-12-27). 사용자는 "런타임 지원 함수를 필요할 때만 만드는" 쪽(3단계에서 고른 1번)이 유력하다고 했고, 아래
'권하는 것'의 1 ~ 4번으로 구현을 승인했다. 이 일은 실행 중 지연 생성이 아니라 `needsBody`의 규칙을 좁히는 일이다. 결과는
'한 것'.

## 배경

성능 계획 3단계(`docs/specs/2026-12-25-perf-next-plan.md`)의 목표는 `table_convert`와 `word_count`의 시작 시간을 0.9배로
줄이는 것이다. 두 커밋(`d7295a5f`, `a6eb0916`)으로 `table_convert`는 약 −10%, `word_count`는 약 −3%다. `word_count`
13 ms 가운데 5.4 ms가 모든 스크립트가 내는 몫(`print(1)`)이고, 그 가운데 코드 생성이 17%다. `print(1)` 하나에 함수
141개를 만든다.

## 사실

본문을 닿을 때만 검사하는 장치는 0.5.10에서 들어왔다(`project_startup_compile_cost.md` '한 것'). builtin과 표준 모듈은
`Chunk.lazy_bodies`이고, IR이 함수를 처음 가리키면 `FuncInfo.reached`를 켜며, `semaReachedFuncs`가 고정점까지 돈다.
코드 생성은 sema가 본문을 검사한 집합과 같다(`codegen.genAll`이 `c.ir.func_blocks`를 모두 생성). 그래서 141개가
나오는 까닭은 `compiler.needsBody`가 다음을 언제나 바로 검사하는 데 있다.

| 규칙 | `print(1)`에서 | 근거로 적힌 것 |
| --- | --- | --- |
| 이름이 `@`로 시작 | 34개, 그 몸이 IR로 끌고 오는 함수가 더 있다(`Scope.run` 225 명령, `Wyhash.*`, `fiber_cancel` 등) | "런타임이 타입이나 이름으로 찾는다" |
| 템플릿 인스턴스와 그 메서드(`ownerInstance`) | 약 60개. 대부분 위 `@` 몸이 펼친 것 | 실패한 컴파일이 함께 carry하고 함께 버린다 |
| trait 구현(`resolveImplFuncs`가 `reached`를 켬) | 약 17개(`AsSpan`의 `.span` 11개 등) | vtable을 컴파일 끝에 모두 채운다(`fillVtables`) |

실제로 IR 없이 찾는 길은 다음뿐이다(조사: `bc_emit.zig`, `core.zig`, `vm.c`).

- vtable: `fillVtables`가 모든 impl의 pc를 즉시 채운다. 셋째 규칙이 이것을 지킨다.
- 타입으로 찾는 해제 hook: `core.zig`의 `getDeinitObject` · `getTypeDtor`가 `type_.deinit_obj` · `type_.dtor`를 꺼내
  `genSymMap`에서 pc를 읽는다(`@destructBox`, 캡처 해제). 이 함수들은 `sema.getDtorFunc` · `getDeinitObjFunc`가 펼친
  템플릿 인스턴스라 둘째 규칙이 지킨다.
- `bc_emit.zig` 72 ~ 79행은 `getEqFunc(str)`를 부르고 `str_t.dtor`에 intrinsic을 붙인다. core의 바로 검사되는 본문이
  `@destruct[str]`를 먼저 만든다고 가정한다.
- VM에는 고정 함수 id 필드가 없다. fiber · scope · 빌림 표시 · `@await_fd` · `@taken_check`는 컴파일러가 만든 IR이
  `sema_call_ir`로 부르므로 그 기능을 쓰는 코드가 있을 때 IR로 닿는다. `@borrow_mark` 등은 `gen_intrinsic`이라 호출이
  VM 명령으로 바뀌어 본문은 쓰이지 않는다.
- 직접 호출 · 함수 값 · 클로저는 `Chunk.relocations`를 `finishAll`이 채운다. 생성되지 않은 함수를 가리키면
  `ensureFunc`가 둔 `static_pc = undefined`가 그대로 들어가고 검사가 없다.

C API에는 이름으로 스크립트 함수를 찾는 길이 없고, `meta`에도 실행 중 이름으로 함수 값을 얻는 기능이 없다. REPL과
`persist_main`은 앞 eval의 본문을 뒤 eval이 처음 닿는 경우를 이미 처리한다(`carry_funcs`). LSP와 오류 복구는 모든
본문을 검사한다(`recover`).

## 실험 (되돌림)

`needsBody`에서 `@` 규칙만 빼고 ReleaseSafe로 잰 시작 시간(두 빌드를 번갈아, hyperfine 10회 × 3):

| 대상 | 함수 수 | CPU 시간 |
| --- | --- | --- |
| `print(1)` | 141 → 37 | −23.5% |
| `use os` + `print(1)` | | −19.1% |
| `word_count` | 418 → 351 | −6.2% |
| `fmt` | | −3.7% |
| `table_convert` | | −3.0% |

인스턴스 규칙까지 빼도 함수 수가 더 줄지 않는다. 인스턴스 대부분을 `@` 몸이 펼치기 때문이다.

같은 변경으로 `task test`: behavior 534 × 4와 cli 43 · 84는 통과했다. 실패는 하나다. `lib_test/compile.zig` "Compiling
again and again with one VM does not grow its memory."의 `after_40 < base + 64 * 1024`가 깨졌다. 같은 테스트의 "되풀이해도
늘지 않는다"(`after_40 == total_requested_bytes`)는 통과했으므로, 컴파일마다 쌓이는 것이 아니라 기준점(`base`)이
작아졌거나 한 번 커지는 버퍼가 64 KiB를 넘은 것으로 보인다. 원인을 가린 뒤 정한다.

## 권하는 것

1. `@` 규칙을 지운다. 대신 IR 없이 찾는 것을 이름으로 따로 지킨다.
   - 해제 hook(`@destruct[T]` · `@deinitObject[T]`)은 인스턴스 규칙으로 계속 바로 검사된다. 확인만 한다.
   - `bc_emit.zig` 72 ~ 79행의 가정(`@destruct[str]`이 있다)을 그 자리에서 직접 펼치거나 닿게 해서 없앤다.
   - `@init` · `@deinit` · `@copy` 같은 메서드 hook을 sema가 IR 없이 쓰는 곳이 있는지 찾는다. 있으면 그 자리에서
     `reach`를 부른다.
2. relocation이 생성되지 않은 함수를 가리키면 실패하게 한다. `finishAll`에서 `static_pc`가 채워졌는지 확인한다(Debug
   assert와 ReleaseSafe 검사 중 비용을 보고 고른다). 규칙을 좁히면 놓친 길이 쓰레기 주소로 뛰는 결함이 되므로, 조용히
   틀리지 않게 하는 것이 먼저다.
3. 위 메모리 테스트의 실패 원인을 가린다.
4. 둘째 규칙(인스턴스)과 셋째 규칙(trait 구현)은 이번에 두지 않는다(trait 구현은 뒤이어 했다, '한 것 (trait 구현)'). 인스턴스는 실패 복구 설계(`semaCarriedFuncs`,
   `unreachFailed`)에 묶여 있고, 실험에서 더 줄지도 않았다. trait 구현은 vtable을 지연으로 채우거나 trait 관점으로 쓰이는
   타입만 채우는 설계가 필요하다(약 17개, 다음 후보).
5. 이번에 하지 않는 것: 실행 중 지연 생성. 청크 버퍼의 고정된 절대 pc, `debug_tables`, spawn 스레드가 실행 중 읽는
   `genSymMap`과 부딪힌다.

## 확인할 것

- 바이트코드가 달라진다(생성되는 함수가 준다). 대조는 "남은 함수의 명령이 같다"로 한다: `bc_norm.py diff`에서 사라진
  함수만 있고 바뀐 함수는 없어야 한다.
- 오류 문구와 trace: `@` 함수의 본문 오류가 이제 그 함수를 쓰는 프로그램에서만 보인다. 표준 모듈과 builtin은 "Every
  body of the standard modules compiles."와 오류 복구 검사가 지킨다. builtin(core)도 같은 검사를 받는지 확인한다.
- fiber · scope · spawn · 빌림 표시 · `Object` 박스 해제 · trait 객체를 쓰는 behavior 시험이 모두 통과해야 한다.
- REPL · `persist_main`에서 앞 eval이 쓰지 않은 `@` 함수를 뒤 eval이 처음 쓰는 경우(`carry_funcs` 경로)를 시험으로 둔다.
- 실패한 컴파일 뒤 다음 컴파일(`unreachFailed`)에서 `@` 함수의 `reached`가 새지 않는지.
- 측정: 위 다섯 대상과 계획 목표 3.

## 한 것 (2026-12-27)

- `needsBody`에서 `@` 규칙을 지웠다. 인스턴스 규칙이 남아 `@destruct[T]` · `@deinitObject[T]`는 그대로 바로 검사된다.
  Fable 리뷰가 IR 없이 함수를 쓰는 곳을 다시 훑었다(IR 노드 중 `*cy.Func`를 담는 것, 호스트 → 스크립트 호출, `fillVtables`,
  `@program_init` 류, intrinsic). 구멍은 없었다.
- `bc_emit.Sym.func.static_pc`를 `?[*]cy.Inst`로 바꿨다. 코드가 없는 함수로 가는 relocation은 `finishAll`이 'Internal
  error: no code was generated for ...' 컴파일 오류로 막는다(panic이 아니라 실패한 컴파일 경로라 세션이 산다).
  `forgetCode`가 null로 되돌리고, `getTypeDtor` · `getDeinitObject`는 null이면 panic한다.
- `bc_emit.zig`의 `@destruct[str]` 가정은 그대로 두고 주석을 고쳤다. intrinsic 등록이 컴파일마다 `str_t.dtor`가 있을 때만
  하므로, 없는 컴파일 뒤에 만들어지면 그 컴파일이 등록한다. `getEqFunc(str)`는 sema가 끝난 뒤 인스턴스를 펼칠 수 있고,
  그 본문은 검사되지 않지만 호출은 `cmp_str` 명령이 되고 IR이 닿으면 다음 컴파일이 검사한다.
- 메모리 테스트: 원인은 기준점이었다. 오류 복구는 내장 모듈의 모든 본문을 검사해 reset을 넘어 남는 버퍼가 크다. 일반
  컴파일이 그만큼 키우지 않게 되어 기준이 124856에서 78029바이트로 내려갔다. 기준을 잡기 전에 복구 컴파일을 한 번 한다.
  "되풀이해도 늘지 않는다"는 그대로 지킨다.
- 시험: `lib_test/session.zig` "A later eval of a session can first use the hooks that no earlier eval reached.". main에서
  실패한 eval과 `global_init.check`에서 실패한 eval(본문을 검사한 뒤 버림, `unreachFailed`) 뒤에 scope · spawn을 처음 쓴다.
- 바이트코드: 시험과 예제 2287개에서 사라진 함수를 빼면 남은 함수의 명령이 같다. 다른 것은 타입 id(`type=` ·
  `union_t=`, 만들어지는 타입이 줄어서)와 덤프 표시뿐이다. 덤프는 host 함수의 이름을 구현 포인터로 찾는데
  `@start_fiber` · `@start_scope_fiber`가 한 구현을 써서 이름이 섞여 찍힌다.
- 측정(ReleaseSafe, 이 변경만): `print(1)` −23.5%, `use os` + `print(1)` −18.8%, `word_count` −5.8%, `fmt` −3.7%,
  `table_convert` −3.3%. 3단계 기준선(`62a705e8`)에서는 `table_convert` −11.3%, `word_count` −8.9%, `fmt` −10.7%다.

## 한 것 (trait 구현, 2026-12-27)

사용자 지시로 이어서 했다. trait 구현 메서드는 vtable로만 불리므로 IR에 이름이 없다. 그러나 vtable을 쓰려면 trait
객체가 있어야 하고, trait 객체는 IR `.trait` 한 가지로만 만들어진다(`sema_lit.zig`의 `^T` → `^Dyn[T]` 두 곳과
`sema_local.zig`의 default method `self`). 그래서 "trait 객체를 만들 때 그 구현을 닿게 한다"로 바꿨다.

- `types.Impl.as_object`: `ir.Buffer.newExpr`가 `.trait`를 만들면 `reachImpl`이 그 impl에 표시하고, 이미 풀린
  `impl.funcs`를 닿게 한다. 이번 컴파일에서 풀리는 타입은 본문 검사 때 `impl.funcs`가 비어 있으므로
  `resolveImplFuncs`가 `as_object`를 보고 닿게 한다(`reached_funcs`에 넣어 실패 시 `unreachFailed`가 되돌린다).
- `fillVtables`는 청크 대신 `static_pc`로 채운다. 코드가 없는 메서드의 칸은 panic하는 host 함수(`noTraitCode`, 'Internal
  error: a trait method was called whose code was not generated.')를 가리켜, `CALL_TRAIT`의 빠른 경로에 검사를 더하지 않고
  주소 0으로 뛰지 않는다.
- 앞 컴파일의 타입을 이번 컴파일이 처음 trait 객체로 쓰면 그 메서드는 main 청크에서 생성된다(`carry_funcs`).
  `finishAll`이 `carry_funcs`의 메서드마다 그 타입의 vtable을 다시 채운다. 메서드의 `parent`는 오버로드 묶음(`.func`)이고
  그 위가 타입이다. 첫 구현은 이것을 놓쳤고, 새 세션 시험이 위 panic으로 잡았다.
- 범위: 지연 청크(core · std)의 템플릿이 아닌 타입뿐이다. 템플릿 인스턴스의 메서드(`[]int.span` 등 `AsSpan` 11개)는
  인스턴스 규칙으로, 사용자 소스는 모두 검사하므로 그대로다.
- 시험: `lib_test/session.zig` "A later eval of a session can first make a trait object of a type of an earlier eval.".
  사용자 소스의 본문은 언제나 검사되므로 core `Duration`의 `Display`가 늦게 생성되는 경로를 밟는다. main에서 실패한 eval,
  늦은 본문을 검사한 뒤 실패한 eval(전역 초기화 순서) 다음에 성공한다.
- 바이트코드: 2287개 가운데 1개만 남은 함수가 달랐다. `src/test/modules/http.cy`의 `@destruct[[]int]`가 전에는
  `RawBuffer`의 해제를 인라인했고 이제 `@destruct`를 부른다. 본문이 검사되는 차례가 바뀌어 인라인 판단이 달라졌다.
- 측정(ReleaseSafe, 이 변경만): `use os` + `print(1)` −12.2%, `fmt` −2.2%, `word_count` −2.0%, `print(1)` −1.2%,
  `table_convert` −0.9%. 3단계 기준선(`62a705e8`)에서는 `table_convert` −12.4%, `word_count` −11.8%, `fmt` −13.1%,
  `print(1)` −24.6%, `use os` + `print(1)` −29.7%로 계획의 목표 3에 닿았다.
- 남은 후보: 인스턴스 규칙(뒤이어 했다, `project_lazy_instance_bodies.md`. 해제 hook은 이제 인스턴스 규칙이 아니라
  `getDtorFunc` · `getDeinitObjFunc`가 닿게 해서 지킨다). 이 변경 위에서 규칙을 통째로 빼면(시험은 돌리지 않음) `print(1)`의 함수가 35개에서 16개로 줄고
  `word_count` −5.4%, `fmt` −4.1%, `table_convert` −3.1%다. 실패 복구 설계(`semaCarriedFuncs`)와 타입으로 찾는 해제
  hook(`@destruct[T]` · `@deinitObject[T]`)을 따로 지켜야 하므로 별도로 정한다.

## 관련

- `project_startup_compile_cost.md`: 본문을 닿을 때만 검사하는 장치(0.5.10)와 그때 둔 예외
- `project_precompiled_bytecode.md`: 실행을 넘는 캐시(계획 3단계 6번)
- `docs/specs/2026-12-25-perf-next-plan.md` 3단계
