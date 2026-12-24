# 컴파일러 · VM의 고정 한계와 그 처리 (2026-11-08)

## 배경

컴파일러와 VM의 여러 번호가 좁은 정수형이다. 한계를 넘는 스크립트가 들어오면 safe 빌드에서 Zig의 `@intCast` · `+=`가
panic을 내 호스트 프로세스가 abort했다(발견 이슈 F-08 · F-09 · F-24). 에이전트가 생성한 긴 스크립트를 임베딩해 돌리는
용도(`project_direction.md`)에서는 스크립트 한 장이 호스트를 죽이는 경로가 가장 먼저 막혀야 한다.

## 결정

폭을 넓히지 않고 sema가 한계를 세어 `CompileError`로 보고한다. 폭을 u16으로 넓히려면 IR의
`extern struct`(`DeclareLocal.id` · `FuncParam.reg` · `Call.nargs` · `Field.idx`), `FuncSig.numParams()`,
`Proc.numParams`, bc_gen의 지역 변수 매핑과 wasm32 `@sizeOf` 검사까지 번진다. 그런데 에이전트 스크립트가 그 한계에
정상적으로 닿을 이유가 없다.

한계는 상수 `sema_local.max_proc_locals` · `sema_local.max_func_params` · `sema_local.max_struct_fields`로 두고 오류
메시지에 값을 찍는다(`04096230`).

## 한계 표

사용자 문서(`docs/docs.md`)는 Local variables 절에 지역 변수 256, 매개변수 255, 필드 255와 점프 거리(32767, `else` 없는
`if` 본문과 비교 하나가 조건인 루프는 65535)를, 문자열 절에 리터럴 65535바이트를 적었다. 아래 표가 전체다.

| 대상 | 한계 | 폭이 좁은 곳 | 넘으면 | 상태 |
| --- | --- | --- | --- | --- |
| 한 함수(main 포함)의 IR 지역. 매개변수 + 선언 지역 + 숨은 임시(`_opt` · `_temp` · `_main_res` 등) | 256 | `LocalVarS.id` · `ir.DeclareLocal.id` · `ir.FuncParam.reg`(u8) | `Too many local variables. A function can have at most 256 locals, including hidden temporaries.` | `04096230` 컴파일 오류. `checkLocalLimit`(`reserveLocalName` · `declareParam`) |
| 함수 · 메서드 · 람다 · 함수 타입의 매개변수 | 255 | `FuncSig.numParams() u8` · `Proc.numParams u8` · `ir.Call.numArgs u8` | `Too many parameters. A function can have at most 255 parameters.` | `04096230`. `checkParamLimit`(`resolveFuncSig` · `pushLambdaFuncParams` · `sema_type.resolveFuncType`) |
| C 가변 인자 함수 호출의 인자(고정 매개변수 포함) | 255 | `ir.Call.numArgs u8` | `Too many arguments. A call can have at most 255 arguments.` | `04096230`. `checkArgLimit`(`sema_func.getVmCVariantFunc`). 일반 호출은 매개변수 한계가 먼저 막는다 |
| 구조체 · cstruct 필드 | 255 | init IR `nargs u8` · `ir.Field.idx u8` | `Too many fields. A struct can have at most 255 fields.` | `04096230`. `checkFieldLimit`(`resolveStructFields`는 256번째 필드 위치에, `reifyStructType`은 타입 노드에) |
| 값 타입의 크기(구조체 · 벡터 `[N]T` · 옵션 · 결과 · choice · cunion) | 65535바이트 | `new`의 크기, `load_n` · `store_n`의 크기, 필드 오프셋(`Inst.val u16`, 바이트 단위) | `The type `X` is too large: N bytes. A value can be at most 65535 bytes. Keep large data in a slice (`[]T`).`(크기 곱이 usize를 넘으면 바이트 수 없이) | 2026-12-11 오류, findings N-24. `sema_type.checkValueSize`(레이아웃을 정하는 여덟 곳). `[N]T`의 `elem_size * n`은 넘침을 검사한다. 수정 전: `[9000]int`의 `^` 승격은 `gen_lift`에서, `[70000]int` 지역 변수는 `reserve_reg`에서 `@intCast` panic |
| 함수 프레임의 레지스터 슬롯(반환 · 호출 정보 · 매개변수 · 지역 · 임시) | 65535슬롯(8바이트, 약 512 KiB) | `Reg = u16`(피연산자 슬롯) | `The function's locals and temporaries are too large. A function frame can hold at most 65535 slots of 8 bytes. Keep large data in a slice (`[]T`).` | 2026-12-11 오류, N-24. `bc_emit.reserve_reg_at`. 지역 변수는 선언 위치, 임시는 그것을 만든 식의 위치에 보고한다. 값 한계만으로는 막히지 않는다(`[8191]int` 지역 변수 여덟 개). 수정 전 'integer overflow' panic |
| 문자열 리터럴 길이(보간 문자열의 조각 포함) | 65535바이트 | `pushConstString`의 `len << 48`(16비트), `vm.c` `CONST_STR` | `String literal too long. A string literal can have at most 65535 bytes. Split it and join the parts at runtime.` | `10f8290b` 컴파일 오류. `bc_emit.max_str_literal_len`, F-24. 수정 전에는 길이가 잘렸다(65536 → 0, 70000 → 4464) |
| 점프 거리. `jump`(`break` · `continue` · 루프 끝 · if 갈래 끝) · `release` · `release_opt` | 32767 명령 슬롯 | `vm.c` `JUMP`의 `int16_t`, `Inst.val u16` | `Function body too large. A jump can span at most 32767 bytecode slots. Move part of the body into another function.` | `8560b025` 컴파일 오류. `chunk.zig` `checkJump` · `backJump`(`patchJumpToCurPc` · `patchBreaks` · `patchForBlockJumps` · `pushJumpBackTo`), F-09 |
| 조건 점프 거리. `jump_f` · `jump_t`(앞으로만) | 65535 명령 슬롯 | `vm.c` `JUMP_F` · `JUMP_T`의 `pc += pc[2]`(부호 없음) | 같은 메시지, 65535 | `8560b025`. `patchJumpCondToCurPc` · `patchJumpNotCondToCurPc`. 수정 전: 32768~65535 슬롯의 앞 `jump`는 VM이 음수로 읽어 세그폴트, 그 이상은 `@intCast` panic |
| 비교하며 뛰는 점프 거리. `j_x`(앞) · `loop_x`(뒤, 루프 끝에 복제한 조건) | 65535 명령 슬롯 | `vm.c`의 거리 칸 `u16` | 같은 메시지, 65535 | 2026-12-25 JIT 계획 1단계에서 추가. `mir_bc.zig`의 fixup `.test_`, `genHeadCopy` |
| 한 청크의 함수 수 · 심볼 수 | u32 | `FuncSig.id` 등 | 실질적으로 닿지 않음 | 한계 아님 |
| 소스 파일 크기 | 16777215바이트(16 MiB - 1) | `tokenizer.Token.head`의 시작 위치 24비트 | `The source is N bytes. A source can be at most 16 MiB (16777215 bytes). Split it into modules, or read large data at run time.`(TokenError, 위치 1:1) | 2026-12-11 오류, findings O-17. `Tokenizer.tokenize` 시작에서 `MaxSrcLen`. 수정 전에는 시작 위치가 감겨 오류 위치가 틀리고, 이름을 잘린 텍스트로 읽어 맞는 프로그램을 거부했다. `cyber fmt`는 파일을 `1 << 24`바이트까지만 읽어(`format_cli.zig`) 'StreamTooLong'이고, stdin이나 `format()`은 'Source is too large.' |
| 식 · 문장의 중첩(sema) | 256단 | 네이티브 스택. Debug에서 호출 한 단 약 85 KiB, `+` 한 단 약 59 KiB, ReleaseSafe는 약 25 KiB | `The code nests too deeply. Expressions and statements can nest at most 256 levels. Move inner parts into local variables or functions.` | 2026-12-11 오류, findings N-21. `sema.enterNest`가 `semaExprNoCheck` · `semaStmt`에서 `Compiler.sema_nest`를 센다. 식 가운데서 검사하는 템플릿 본문도 같은 스택 위에 있으므로 청크를 건너 센다. 수정 전에는 `+` 300개 한 줄, 괄호 400겹, 호출 200겹(Debug)이 출력 없이 segfault 139 |
| 항 · 문장의 중첩(parser) | 1000단 | 네이티브 스택. 파서와 AST를 재귀로 걷는 `Node.pos` · `src` · `end`, `cyber fmt` | `The code nests too deeply. The parser can nest at most 1000 levels of terms and statements. ...`(ParseError) | 2026-12-11, N-21. `Parser.enterNest`가 `parseStatement` · `parseTermExpr` · `parseTightTermOpt` · `parseOptTypeSpecWith`와 왼쪽 체인(`parseExprWithLeft` · `parseTightTermWithLeft` · `parseOptNamePath`)의 연산자 · 고리마다 센다. 괄호 한 겹 2단, 호출 3단, 구조체 리터럴 약 4단. cte(`const` 초기값) · 타입 자리는 이 한계만 받는다(Debug 64 MiB에서 900단 통과 확인). 수정 전에는 `+` 2000개가 `Node.pos` 재귀로, 괄호 3000겹이 파서에서 넘쳤다 |
| sema 블록 깊이 | 16383(u14) | `Lifetime.block_depth`(`Local` 크기를 지키려고 `packed struct(u16)`) | 위의 중첩 한계가 먼저 걸린다(`if` 식이 한 단에 블록 둘이라 최대 약 512) | 2026-12-11 u8에서 넓힘. 수정 전 `if` 문 130겹(문장 한 단에 블록 둘)이 `@intCast` panic abort |
| 컴파일 타임 평가의 단계(cte 범위 `for` · `#for` 반복과 컴파일 타임 함수 호출) | 컴파일 하나에 1000000 | 없음. 컴파일러 시간 | 'Compile-time evaluation takes too many steps. A compile can take at most 1000000 loop iterations and calls at compile time. Move the work to run time.' | 2026-12-11 오류, findings O-20. `sema_resolve.countInlineEvalStep`(`MaxInlineEvalSteps`, `Compiler.ct_eval_steps`를 컴파일마다 0으로). 수정 전 `for 0..3000000`이 ReleaseSafe 0.38초, 끝값에 상한이 없었다 |
| 컴파일 타임 평가의 메모리(컴파일러 힙) | 컴파일 하나에 늘어난 살아 있는 바이트 256 MiB, 할당 누계 4 GiB | 없음. 컴파일러 메모리 · 시간 | 'Compile-time evaluation uses too much memory. A compile can hold at most 256 MiB of compile-time values at once. Move the work to run time.', 'Compile-time evaluation allocates too much memory. A compile can allocate at most 4096 MiB at compile time, counting the values freed again. Move the work to run time.'(가장 안쪽 식 위치) | 2026-12-11 오류, findings N-30. `Heap.reserve`의 `reserveEval`(`MaxEvalLiveBytes` · `MaxEvalAllocBytes`), 컴파일러 힙의 allocator를 감싼 `Compiler.eval_account`. 수정 전 `s = s + s` 31번이 RSS 7.4 GB 뒤 `@intCast` panic abort |
| 템플릿 인스턴스(타입 · 함수) | 컴파일 하나에 50000 | 없음. 컴파일러 시간(인스턴스 하나 Debug 약 1.6 ms) | 'Too many template instances. A compile can create at most 50000 instances of templates. Expand fewer distinct arguments, or move the work to run time.' | 2026-12-11 오류, O-20 리뷰. `sema_resolve.countTemplateInstance`(`template.expand_template2` · `expandResolvedFuncTemplate`의 새 인스턴스). 테스트 · 예제 최대 2298. 수정 전 `f[N - 1, P * 2]() + f[N - 1, P * 2 + 1]()`가 겹마다 두 배 |
| VM 스택 크기 | 스레드마다 기본 128 MiB(`thread.default_stack_limit`), 호스트가 `cl_vm_set_stack_limit`로 바꾼다 | `thread.zig` `growStackAuto`(1.5배, `stack_limit`에서 멈춤) | 'Stack overflow. The stack limit is N bytes.' panic, VM은 계속 쓸 수 있다 | `f03cf24c`(0.4.4), F-40. `project_stack_limit.md` |

## 검증

- behavior 테스트 `functions/too_many_locals_error.cy`(지역 변수 257개) · `types/struct_too_many_fields_error.cy`(필드
  256개).
- lib-test `Compiler limits are compile errors, not panics.`: 함수 · main · 람다 · 함수 타입 · 구조체의 초과 6케이스가
  오류이고, 경계값 2케이스가 정상 실행된다. 경계값은 255 매개변수 + 지역 변수 1개(= IR 지역 256)와 255 필드 init이다.
  소스는 `repeat_src`로 생성한다.
- 수정 전 재현: 지역 변수 257개는 `integer does not fit in destination type`, 매개변수 256개는
  `integer overflow`(`numParams += 1`), 매개변수 257개 호출은 `integer does not fit`(`numArgs` 캐스트), 필드 300개
  init은 `integer does not fit`(`nargs` 캐스트)였다.
- 점프(F-09): lib-test `Jumps past the one-slot offset are compile errors, not panics or runtime crashes.`
  - 오류가 나는 경우: `while` 본문 `s += 1` 9000줄(역방향 `jump`), `if` 본문 17000줄(`jump_f`), `else` 본문 9000줄에
    `if` 분기 실행(앞 `jump`, 수정 전 세그폴트).
  - 정상 실행되는 경우: 7000줄 루프, 15000줄 `if`(60000 슬롯, u16에 맞음). `s += 1`은 `add_i16` 4슬롯이다.
  - behavior 테스트는 소스가 수천 줄이라 두지 않았다.
  - 오류 위치는 점프를 가진 문(루프 · `if` · `switch` · `case`)이다. `break` · `continue`의 위치는 `BlockJump`에 없어
    둘러싼 루프 문으로 보고한다.
- 문자열 리터럴(F-24): lib-test `String literals past 65535 bytes are compile errors, not truncated.` 65536바이트
  리터럴과 70000바이트 조각이 든 보간 문자열은 오류이고, 65535바이트는 `len()` 65535로 정상이다. C 문자열 포인터
  리터럴(`pushConstStrZPtr`, `const_64`)에는 길이 한계가 없다.

- 중첩(N-21): lib-test `Deep nesting is a compile error, not a stack overflow.`
  - sema 오류: 괄호 300겹, `and` 257개, `if` 문 300겹, 호출 300겹.
  - 파서 오류: 괄호 2000겹, `+` 100000개, `fn() -> ` 20000개, `use a.b...` 100000개.
  - 정상 실행: `+` 200개 · 900개(정수 · 실수 · `||` · 변수), `str` `+` 200개, `if` 문 200겹.
- 중첩 한계까지 스택이 모자라지 않게 CLI · LSP · 테스트 실행 파일의 메인 스택을 64 MiB로 둔다(`build.zig`
  `setMainStack`, wasm 제외). Zig 기본은 16 MiB이고 Linux에서는 시작 코드가 rlimit을 그만큼 올린다. worker 스레드는 16
  MiB라, Debug 빌드에서 `cy.eval`로 한계 가까이 중첩한 소스를 컴파일하면 아직 넘칠 수 있다(ReleaseSafe는 약 6.4 MiB). C
  API 호스트는 컴파일하는 스레드의 스택을 그만큼 준비해야 한다.
- 값 크기 · 프레임(N-24):
  - 오류 behavior 테스트: `types/struct_too_large_error.cy`(65536바이트 구조체) · `types/vector_too_large_error.cy` ·
    `functions/frame_too_large_error.cy`(`[8191]int` 지역 변수 일곱 개와 반환 임시).
  - 경계 `types/value_size_limit.cy`: 65528바이트 구조체의 끝 필드를 값 · `^S`로 읽고 쓰기, `[65535]byte`, `[8191]int`
    반환과 승격, `?[8190]int`, 32767바이트 너머 필드의 주소 `&p.c` · `&r.b[i]` · 정렬 안 된 `&u.c`.
  - 리뷰가 같은 계통의 조용한 오답을 찾았다. `genAddressOfField`의 `add_i16`은 즉치를 부호 확장해 32768 이상 오프셋이
    음수가 됐다. 그 오프셋은 `const_64` + `add`로 낸다. `load_*` · `store_*` · `load_n` · `store_n`의 오프셋은 부호 없는
    u16이라 맞았다.
- 감싸는 타입은 머리를 더한다. `?T` · `FutureValue[T]` 등은 `T`보다 8바이트 이상 커서, 한계에 가까운 `T`를 감싸면 이쪽이
  먼저 걸린다. 그때 위치가 core 안(`next` 등)으로 찍힐 수 있다.
- 타입 중첩의 시간(N-22): 파서 한계 아래의 타입 중첩은 컴파일 시간이 겹 수에 선형이어야 한다. cte가 `^T`의 자식을 두 번
  평가해 `^` 30겹이 끝나지 않던 것을 고쳤다. lib-test `Nested pointer types compile in linear time.`은 매개변수 · 별칭의
  `^` 60겹과 `^^%T` 추론을 본다. `[]T`는 겹마다 `Slice` 인스턴스가 하나 생겨(Debug 약 35 ms) 990겹이 Debug 약 35초다.
  병리가 아니라 인스턴스 비용으로 보고 둔다.
- 추론 lambda 중첩의 시간(O-19): 결과 타입을 추론하는 lambda는 본문을 두 번(`!`가 있으면 세 번) 검사한다. 안쪽 lambda가
  바깥의 검사마다 다시 추론하면 시간이 중첩 깊이에 지수로 는다. 그래서 안쪽 lambda의 결과 타입을 문맥
  id(`sema_local.setLambdaCtx`)로 메모해 바깥의 다음 검사에서 다시 쓴다.
  - 문맥이 같다는 것은 부모 문맥 · 노드 · 서명 · form이 같고, resolve 문맥과 그 ct 지역 변수 수가 부모 lambda 때와
    같다는 것이다(`LambdaAt`).
  - 다음 lambda는 새 문맥이다: lambda 밖(함수 본문 · 템플릿 인스턴스)에서 시작한 lambda, lambda 안에서 초기화한 템플릿
    타입의 필드 기본값 속 lambda, `#for` · ct `switch` 캡처 안의 lambda.
  - lib-test `Nested lambdas that infer their result type compile in polynomial time.`(블록 lambda 40겹과 각 겹의 `#if`,
    `!`가 든 식 lambda 40겹).
- 컴파일 타임 평가의 단계(O-20): 컴파일 하나의 단위로 센다. 평가 뿌리(`const` 초기값 하나)마다 세면 뿌리 안에서 다른
  뿌리(템플릿 인스턴스의 ct 인자)를 열 때 세던 값을 저장하고 복원해야 한다. 전체 시간도 결국 뿌리 수에 비례한다. 컴파일
  하나로 세면 전체가 한 수로 묶인다.
  - 반복과 호출만 센다(Zig의 backward branch와 같은 생각). 한 반복이나 호출의 본문은 소스 크기에 묶이므로 시간은 한도 ×
    소스 크기로 묶인다. 내장 함수 하나가 오래 걸리는 것(큰 `repeat`)은 세지 않는다.
  - 한도 1000000은 clang `-fconstexpr-steps` 기본(2^20)과 같은 규모이고, 테스트 전체 · 예제의 최대(2181단계, 계측)보다
    수백 배 크다. Debug 빌드는 약 2초, ReleaseSafe는 약 0.15초에 끊긴다. Zig의 `@setEvalBranchQuota`처럼 한도를 올리는
    수단은 두지 않았다(필요한 예가 나오면 본다).
  - cte `for` 안의 `return`이 남은 반복을 건너뛰기만 하던 것도 루프를 끝내게 고쳤다. 그대로 두면 일찍 돌려준 큰 범위도
    한도에 걸린다.
  - behavior `meta/ct_eval_steps_error` · `meta/ct_eval_loop`.
  - 오버로드 후보 매칭(`tryRtOverload`)과 모호성 프로브(`checkAmbiguousCallArgs`)가 버린 분석의 단계는 되돌리고, 남긴
    후보의 분석만 센다. 버린 분석의 비용은 한 겹에서는 후보 수에 묶인다. 하지만 오버로드 호출이 겹치면 겹마다 곱해져
    (후보 수)^(깊이) × 한도가 된다(보안 리뷰가 찾음: 후보 셋 · 넷 겹 · 90만 단계에 Debug 25초, 한 겹마다 세 배).
  - 그래서 되돌리지 않는 작업량 `Compiler.ct_eval_work`를 따로 세고 4000000에서 끊는다. 한도 1000000의 시간 묶음이
    상수배로 유지된다. 두 셈을 두는 것은 오버로드 밖의 호출이 1000000을 온전히 쓰게 하려는 것이다.
  - 오버로드 인자 안에서는 한 겹마다 인자를 (시도한 후보 수 + 1)번쯤 분석하므로 실효 예산이 4000000 ÷ 그 곱으로 준다.
    후보 넷에 exact가 없으면 한 겹에서 `spin(500000)`이 오류이고, 후보 셋 두 겹이면 `spin(300000)`이 오류다(Fable 리뷰).
    무거운 계산은 `const`에 먼저 담는다.
  - 남은 것(N-31): ct 평가가 없어도 겹친 오버로드 호출은 sema 자체의 시간이 겹마다 약 2.4배가 된다. 작업량 셈은 ct
    단계만 묶는다.
  - 모호성 프로브와 인자 미리 분석(`checkAmbiguousCallArgs`)은 `CompileError`를 후보 불일치로 삼킨다. 다만 한도
    오류(`ct_limit_reached`)는 삼키지 않고 올린다. 삼키면 다음 후보가 같은 한도에 다시 닿기 때문이다. behavior
    `meta/ct_eval_work_error`.
  - 한도에 닿으면 `Compiler.ct_limit_reached`로 오류 복구를 멈춘다(`canGoOn`). 카운터가 한도에 머물러 뒤의 모든 평가가
    같은 오류를 내기 때문이다.
  - 셈은 `Compiler.compile`과, 컴파일 밖에서 부르는 `cl_find_type` · `cl_expand_type_template`(`VM.findType` ·
    `expandTypeTemplate`)에서 새로 시작한다(`resetCtLimits`).
  - 템플릿 인스턴스는 따로 센다. 재귀 템플릿은 `evalFunc`도 `for`도 지나지 않아 단계를 쓰지 않고, 인스턴스 하나가 반복
    한 단계보다 수천 배 비싸기 때문이다. 한도 50000은 Debug 약 54초이고 테스트 최대의 약 20배다.
  - 메모리(findings N-30): 단계 한도는 값의 크기를 보지 않는다. 그래서 `s = s + s`를 되풀이하는 `const S = dbl(31)`이
    RSS 7.4 GB를 쓰고 `Str.len`의 `@intCast` panic으로 호스트를 abort했다. 이제 컴파일러 힙(스레드 없는 `Heap`)의
    allocator를 `MemAccount`로 감싼다(`Compiler.eval_account`). 안쪽은 VM의 allocator라 VM 계정도 그대로 센다. 컴파일
    시작의 값(`resetCtLimits`)에서 늘어난 살아 있는 바이트는 256 MiB에서, 할당 누계(`MemAccount.allocated`)는 4 GiB에서
    끊는다.
  - 누계를 따로 두는 것은 한 단계가 살아 있는 한도만큼 복사할 수 있어 단계 한도만으로는 시간이 묶이지 않아서다. 한
    글자씩 붙여 가장 긴 문자열 리터럴(64 KiB)을 만드는 것이 약 2 GiB를 할당하므로 4 GiB로 정했다. `[N]T` 값은 이미 64
    KiB 값 크기 한도에 먼저 걸린다.
  - 메모리 검사는 `Heap.reserve`(큰 객체 · 바이트 버퍼 · `EvalStr` · `newArray`)에서 하고, 풀 페이지는 세지 않는다.
    컴파일러는 아무 할당에서나 멈출 준비가 안 되어 있다. 그래서 `reserve`는 `eval_limit_hit`을 세우고
    `error.OutOfMemory`를 돌려준다. 그 오류가 처음 지나는 식(`cte.evalExpr`)이나 내장 컴파일 타임 함수의
    감싸개(`zErrConstEvalFunc2`)가 이것을 컴파일 오류로 바꾼다(`cte.reportEvalMemory`). 그래서 위치는 가장 안쪽 식이고,
    `alloc_failed`(다음 eval의 VM 리셋)로 가지 않는다.
  - 메모리 한도의 테스트는 behavior `meta/ct_eval_memory_error` · `meta/ct_eval_alloc_error` ·
    `meta/ct_eval_memory_convert_error`, lib-test
    `The memory limit of compile-time evaluation holds after a reset.`이다.
  - 메모리 한도에 Fable 리뷰를 반영했다.
    - (1) 템플릿 인스턴스 · `ct_params`는 컴파일러 allocator로 할당하고 `heap.alloc`으로 풀어, 감싼 계정의 `used`가 0
      밑으로 감겼다. VM 리셋 뒤에는 감긴 값이 시작값이 되어 살아 있는 한도가 꺼졌다. 이제 힙이 풀기만 하는 것은
      `Heap.table_alloc`(컴파일러 힙에서는 VM의 allocator)으로 풀고, `reserveEval`은 차이를 부호 있는 값으로 읽는다.
    - (2) 식을 평가한 뒤의 변환(`evalFitTarget`의 `EvalStr` → `str`)에서 난 거절이 'Error: OutOfMemory'와 VM 리셋으로
      갔다. 이제 `evalExpr` 전체를 감싼다. 어떤 식도 보고하지 않은 거절은 `Compiler.compile`의 catch가 위치 없이
      보고한다(allocator가 거절한 것이 없을 때만).
    - (3) 아무 할당에서나 끊긴 평가는 값을 반쯤 만든 채 버릴 수 있다(64 MiB 누수). 그래서 `Heap.eval_abandoned`이면
      내리거나 리셋할 때 `heap.sweep()`을 한다.
    - (4) 4 GiB 상수가 wasm32의 `usize`에 들지 않아 빌드가 깨졌다. wasm32에는 64비트 atomic도 없어 누계는 `usize`로 두고
      차이를 `-%`로 읽으며, 한도 비교는 `u64`로 한다. 32비트에서 포화 덧셈은 한도에서 멈춰 넘지 않았다(verify의 wasm
      behavior가 찾음).
    - (5) 문구를 두 한도로 나눴다.

## 기록 규칙

사용자에게 보이는 동작이 바뀌는 수정(버그 · 언어 규칙 · 한계)은 커밋과 함께 `docs/releases/unreleased.md`에 적고, 언어
규칙이면 `docs/docs.md`에도 적는다. 릴리스 때 `unreleased.md`를 `docs/releases/<v>.md`로 옮긴다. 발견 이슈
표(`docs/study/10-findings-register.md`)는 원인과 위치의 기록이고, 매뉴얼을 갱신할 때의 원본은 `unreleased.md`다.

## 큰 리터럴 (2026-12-22, 0.5.11 리뷰 후보)

리스트 · 맵 리터럴은 원소를 먼저 프레임의 벡터 `[N]T`에 담기 때문에 값 크기 한도 65535바이트에 걸렸다(정수 8191개). 이제
원소 전체가 그보다 크면 `sema_init.LargeLit`이 힙의 `[]T`에 차례로 넣는다(`Slice.@lit_new`).

- 상수처럼 호출도 숨은 지역 변수도 만들지 않는 원소는 32개씩 프레임 벡터 `_part`에 모아 `@lit_push_span`으로 복사한다.
  처음에는 원소마다 `@lit_push`를 불렀다. 그런데 호출이 MIR 블록을 끝내므로 블록 × 지역 변수 비트셋을 도는
  `mir_bc.assignRegs`가 O(n²)이었다(정수 10만 개 1.3초 → 조각 방식 0.04초, 30만 개 0.11초).
- 호출이 든 원소는 하나씩 `@lit_push`로 넣고 그 식의 숨은 지역 변수를 바로 끝낸다(`popLocals`). 조각에 모으면
  `seqFlush`가 앞 원소마다 지역 변수를 붙잡아 조각 안에서 O(k²)였다(4000개 5초 → 0.43초, 같은 일을 `append` 문장
  4000개로 쓴 것과 같음).
- 대상이 `[]T`면 그 리스트가 결과다(복사 없음). 다른 초기화 함수(`Map` · `Set` · 사용자 타입)는 리스트의 span을 받고,
  리스트는 문장 끝에 해제된다. 그래서 원소가 복사 가능해야 한다. `[]T`가 NoCopy를 담지 못하기 때문이다. 복사할 수 없는
  원소는 프레임 한도를 그대로 두고 오류 문구만 바꿨다.
- 지역 변수에 담는 span 리터럴(`sp := [&]int{...}`)은 벡터가 지역 변수의 lifetime을 따르는 별도 경로다. 여기에는 한도를
  두고 리스트 `.span()`을 안내한다.
- 남은 것: 한도 아래에서 원소마다 호출이 있는 리터럴은 약 250개부터 지역 변수 한도 오류가 난다(기존). 원소 수를 보고도
  같은 낮추기를 고르게 하면 풀리지만, 중간 크기 상수 리터럴의 경로가 바뀌어 미뤘다. 원소마다 `!`가 있는 4000개 리터럴은
  ReleaseFast 1.3초다(손으로 쓴 문장과 같음, MIR 배정의 일반 비용).
- 리뷰(Fable)가 찾아 고친 것:
  - 조각 벡터 `_part`를 다시 쓸 때 옛 원소를 놓지 않아 `^T` · 함수 값 원소가 샜다. `str`은 복사가 호출이라 조각에 들지
    않아 이 누수가 보이지 않았다. 이제 `@lit_push_span`이 원소를 옮기고(`@memcpy`) `_part`는 다시 dead가 된다.
  - 하나씩 넣는 `@lit_push`가 객체 인자를 호출자가 관리하는 규약(`sema_func.ownOrManageArg`)을 따르지 않아 원소마다
    참조가 남았다.
  - 원소가 2047바이트를 넘으면 `[32]T`가 값 한도를 넘었다. 조각 길이는 `min(32, 65535 / 크기)`이고, 1이면 조각 없이
    넣는다.
  - 문장을 더할 수 있는 원소(호출 · 분기 · 람다 · 보간) 앞에서는 쌓인 원소를 먼저 넣는다(`isPlainNode`). 뒤 원소의
    문장이 앞 원소마다 지역 변수를 붙잡지 않게 하려는 것이다. 처음에는 리터럴 토큰이 아닌 원소마다 먼저 넣어 식별자 ·
    enum · 상수 10만 개가 0.04초에서 0.8초 · 1.5 GB로 나빠졌다(두 번째 리뷰).
- 남은 비용: 원소마다 호출이나 분기가 있으면 블록이 원소 수만큼 생긴다. 그러면 MIR 배정이 원소 수의 제곱으로 느리고
  메모리를 쓴다(`[]int{f(0), ...}` 5만 개 1.1초 · 2.8 GB, 지역 변수 읽기와 `and` 분기가 섞인 6만6천 개 8.6초 · 9 GB).
  같은 일을 문장으로 써도 같다(`mir_bc.assignRegs`의 블록 × 지역 변수 비트셋). 루프 본문 안의 큰 리터럴은 분기
  한도(32767 슬롯) 'Function body too large'에 걸린다(기존 한도).
- 시험: `types/literal_large`, `literal_large_nocopy_error`, `literal_large_span_local_error`.

## 산술 체인 (2026-12-22, 0.5.11 리뷰 후보)

`a + b + c ...`는 왼쪽으로 한 단씩 중첩된다. sema가 왼쪽 피연산자로 재귀해 257항부터 중첩 한도 오류였다. 이제
`sema_expr.semaArithLeft`가 왼쪽 가지를 모아 가장 안쪽부터 반복으로 분석한다. 각 단은 재귀가 하던 그대로 같은
힌트(`semaExprHint`의 cstr), `finishExpr`(refs 기록 · raw 포인터 검사), `checkExprCstr`를 거친다. 산술 분기의 본문은
`semaArithOp`으로 떼어 재귀 경로와 같이 쓴다.

- 체인으로 보는 단은 다음을 모두 만족한다.
  - 산술 분기의 연산자다(비트 · `+ - * / % **`).
  - 왼쪽이 숫자 리터럴이 아니다. 숫자 리터럴이면 오른쪽을 먼저 분석하는 다른 경로다.
  - `place_subst`가 바꾸는 노드가 아니다.
- 이제 한도는 파서(약 990항)다. MIR 낮추기(`mir_lower`)도 IR 트리의 왼쪽 피연산자로 재귀해 990단에 Debug 약 22 MiB,
  ReleaseSafe 약 6.3 MiB를 썼다. 전 sema 한도의 최악(호출 250겹)과 같은 수준이다. 하지만 순수 `+` 체인은 전에는 256단
  오류였으므로, Debug의 16 MiB worker 스레드(`cy.eval`)에서는 800항부터 오류 대신 크래시가 됐다(Fable 리뷰).
- 그래서 `mir_lower.lowerChainLeft`가 64단 넘는 체인을 안쪽부터 반복으로 낮춘다. 각 단을 `lowerOperand`처럼 임시에
  계산하고, 아래 단의 결과를 `pre_left`로 넘겨 그 단의 `lowerOperand`(왼쪽 읽기)가 받는다. 체인 단으로 보는 것은
  `binop`으로 낮추는 IR 연산이고 값 타입이며 never가 아닌 것이다. 이 연산은 `add` ~ `fmod`이고, `add`의 `offset` 경로도
  왼쪽을 `lowerOperand`로 먼저 읽는다. 64단 이하는 재귀 그대로라 보통 코드의 임시 순서가 바뀌지 않는다.
- 고친 뒤 990항 체인은 Debug 2 MiB 메인 스택에서도 돈다. lib-test
  `A chain of 900 arithmetic operators compiles on a 4 MiB stack.`(고치기 전 Bus error).
- 리뷰(Fable)는 두 차례 받았다. sema 동등성은 256항 미만에서 부모와 출력이 같았다(오류 문구 · 위치, 타입 확장, 리터럴
  왼쪽, `**`, 연산자 메서드, op-assign, 템플릿 본문 등). 루프 낮추기는 66 · 130 · 255항 29가지 형태에서 a15b7059와
  같았다.
- 남은 것: `const` 초기값 체인은 cte가 깊이만큼 재귀해 Debug 4 MiB에서 250항, 16 MiB에서 990항이 넘친다(ReleaseSafe
  990항은 8 MiB에서 통과). 전부터 그랬다.
- 호출이 드는 연산자(`str` `+`, 연산자 메서드)는 왼쪽 결과를 빌려 넘기려고 단마다 숨은 지역 변수를 두어 약 250항에서
  지역 변수 한도에 걸린다. 전에는 256단 중첩 한도로 거의 같은 자리에서 걸렸다. 문장 안 임시값을 쓰인 뒤 바로 끝내는 일반
  작업으로 미뤘다. 한도 아래 리터럴의 호출 원소와 같은 뿌리다.
- `and` · `or`는 단마다 블록 둘과 숨은 지역 변수를 열고 왼쪽을 바깥 블록 안에서 분석한다(move 판정 `move_branch`).
  반복으로 풀면 블록 구조와 숨은 지역 변수의 lifetime이 바뀌어 그대로 두었다.

