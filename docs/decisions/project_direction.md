# 이 fork의 용도와 방향

2026-10-31, LLVM 백엔드 항목을 닫으면서 적어 둔 것.

## 용도

- soomtong/cyber는 평소 쓰는 Python · Perl · Shell 스크립트를 Cyber로 대신하려고 직접 fork해서 빌드하는 저장소다. 목표는
  스크립트를 바로 실행하는 CLI이고, Cyber로 네이티브 바이너리를 만들 이유는 없다. 바이너리가 필요한 일은 Zig나 Odin 같은
  안정된 언어로 한다.
- 또 하나의 용도는 TARS 리눅스용 내장 에이전트 tars-agent(`/Users/dp/Repository/tars-agent`)의 실행 언어다. tars-agent
  ADR 0001이 Cyber로 정했다. 이 에이전트는 도구 호출을 JSON으로 나열하지 않고 스크립트를 써서 실행하는 CodeAct 방식이다.
  Zig 호스트가 `libcyber`를 정적 링크해 모델이 쓴 스크립트를 VM에서 돌린다. 그래서 작은 런타임, 빠른 시작, 임베딩 API가
  중요하다. tars-agent 쪽에서 런타임에 관한 사실을 정리한 문서는 그 저장소의 `docs/spec/08-cyber-implementation.md`다.
- 세 번째 용도(2026-12-08 추가, 사용자의 개인 목표)는 Node.js · Bun 대신 쓰는 백엔드 서버다. 앞의 두 용도와 부딪히면
  앞의 둘이 먼저다. 서버 기능은 `std` 모듈로 넣어 core와 VM에 비용을 얹지 않는다. 현재 상태, 빈 곳, 진행 방식은
  `project_backend_server.md`에 있다.

## 백엔드

- 바이트코드 VM이 유일한 백엔드다. C 백엔드는 2026-11-23에 지웠고(아래 기록), 네이티브가 다시 필요하면 LLVM으로 새로
  만든다. 처음(2026-10-31)에는 "네이티브가 필요하면 TCC/C AOT(`-Dtest-backend=tcc|cc`)로 충분하다"고 적었다.

  2026-11-23 덧붙임: 그 문장은 확인 없이 적은 것이다. C 백엔드(`-tcc`, `-cc`, `CL_TCC`, `CL_CC`)는 지금 어떤 스크립트도
  컴파일하지 못한다. `print(1.5)`가 `core:17`(`#[bind] fn abort`)에서 'CompileError: Expected function
  implementation.'으로 끝난다. upstream에서 물려받은 상태이고 CI는 이 백엔드를 돌린 적이 없다. 원인은 세 겹이다.
  1. `src/sema_resolve.zig`가 `#[bind]` 함수를 해소할 때, 백엔드가 VM이 아니면 VM에 묶인 함수마다 `.cy` 본문을
     요구한다(`c.compiler.config.backend != C.BackendVM and decl.stmts.len == 0`). core와 meta의 63개 함수에 본문이
     없다.
  2. `src/cgen.zig`의 `mapType(builtins_c, "int", ...)` 계열이 null을 만난다. `int` · `i32` · `byte` · `r32` · `r64` ·
     `float`가 이제 템플릿의 별칭이라 이름으로 찾는 타입 심볼이 아니다.
  3. cgen의 이름 표가 옛 `$name` 훅 이름을 쓴다. `core.cy`는 지금 `@name`을 쓴다.

  런타임 쪽 결함도 있다. `src/aot.c`의 `cb_float_fmt`는 1e21 이상의 값에서 버퍼 밖을 읽고, `cb_utf8_seq_len`은 본문이
  비어 있다.

  2026-11-23 결정: 지금은 고치지 않고 제품이 사실대로 말하게 한다. `Compiler.compile()`은 JIT를 거절한 바로 뒤에서
  `C.BackendTCC`와 `C.BackendCC`를 'The C backend (-tcc, -cc) does not work in this version. Run with the bytecode VM
  (the default).' 컴파일 오류로 거절한다. CLI는 컴파일 전에 같은 문구를 찍고 종료 코드 1로 끝난다. `cyber help`는 두
  옵션을 'Not working in this version.'으로 적는다.

  백엔드 코드(`src/cgen.zig`, `src/aot.c`, `src/aot.h`)는 남긴다. 고치는 사람을 위한 길은 둘이다.
  `-Dtest-backend=tcc|cc`(`task test:behavior BACKEND=tcc`)는 전처럼 백엔드에 닿고, CLI는 환경 변수
  `CYBER_C_BACKEND=1`을 주면 거절하지 않는다. 둘 다 라이브러리의 `clCBackendDev` 스위치를 켠다(`src/lib.zig`,
  `docs/build.md`). 고칠 때는 위의 1 → 2 → 3 순서로 막힌다. 발견 표 F-33 · F-195.

  2026-11-23 점검: 막는 곳(관문)을 하나씩 풀어 보며 살폈고 코드는 고치지 않았다. scratchpad의 worktree에서 막는 줄만
  임시로 풀고 `print(1.5)` 한 줄을 `CYBER_C_BACKEND=1 cyber -tcc`로 돌렸다. 위 셋 뒤에 둘이 더 있고, 그 뒤는 보지
  못했다.
  1. 관문 1(본문 검사): 실행으로 확인했다. 본문 없는 `#[bind]` 함수에는 컴파일 타임 전용 함수(`EvalStr` · `EvalBuffer` ·
     `FuncSig`의 메서드, `meta`의 대부분)도 섞여 있다. 이들은 C로 나갈 일이 없으니 검사 자체가 지금 구조와 맞지 않는다.
  2. 관문 2(`mapType`): `cgen.zig`의 `c.syms.getPtr(sym).?`가 null panic을 낸다. `int` · `i32` · `r32` · `r64` · `byte`
     · `float`는 `type_alias` 심볼이고 `MetaType`은 없다.
  3. 관문 3(이름 표): `$newObjectUndef` · `$getDeinitObject` · `$newAstrUndef` · `$newUstrUndef` · `$freeObject` ·
     `$releaseOnly` · `$memcpy` · `uge` · `` $infix** ``를 찾지 못한다(같은 `.?` panic).
  4. 관문 4(타입 선언): `declareType`이 `eval_int` · `eval_ref` · `ex_borrow` · `generic` 종류에서 'Unsupported:
     EvalInt' panic을 낸다. `ex_borrow`(`&&T`)는 런타임 타입이라 건너뛸 수 없고 구현이 필요하다. `dyn_trait` ·
     `partial_vector` 등을 다루는 분기도 없다.
  5. 관문 5(Zig 0.17): `genFuncBlock`의 첫 `pushSpanFmt("{f} ...", typeNameRet(...))`가 `ArrayList`의
     `pointer_stability` assert에 걸린다. 포맷 중에 같은 출력 버퍼를 다시 건드리는 것으로 보인다(원인은 확인하지 않음).
     함수 하나도 내보내지 못한다.

  IR 범위: `genStmt`는 `ir.StmtCode` 30개 중 21개, `genExpr`는 `ir.ExprCode` 73개 중 56개를 다룬다. 그래서 부호 있는
  정수 산술, 클로저, `switch` 식, generator, fiber가 통째로 없다. 빠진 것은 다음과 같다.
  - 문장: `discard` · `pop_locals` · `yield` · `suspend_` · `ret_gen` · `trap` · `setCaptured` · `breakpoint` ·
    `dumpBytecode`
  - 식: `closure` · `case_cond` · `switch_case` · `const16` · `init_zero` · `undef` · `asr` · `imul` · `idiv` · `imod` ·
    `fmod` · `gen_next` · `gen_end` · `fiber_resume` · `unwrap_nz` · `vector` · `partial_vector`

  런타임 `src/aot.c`는 376줄이고 스레드, fiber, Future, `Map` 쪽 host 함수가 없다.

  살아 있는 부분: `cgen.zig`는 FFI(`src/builtins/c.zig`)가 쓴다(`cgen.Chunk`, `genFuncForwardDecl`, `genExternToVmFunc`,
  `genVmToExternFunc`, `gen_extern_func_ptr_wrapper`, 타입 이름 · 값 변환). 이 길은 `ffi/ffi.cy` 등으로 CI에서 돈다.
  그래서 파일을 통째로 지울 수는 없다. 지운다면 `gen` · `genStmt` · `genExpr` 쪽과 `aot.c` · `aot.h`만이다.

  판단: 되살리는 일은 버그 수정이 아니라 백엔드를 새로 만드는 크기다(관문 다섯, 빠진 IR 26개, 런타임). 거절을 유지한다.

  2026-11-23 결정(사용자: "죽은 백엔드 코드는 삭제하자. 나중에 LLVM을 사용할 기회가 있으면 새로 만들도록 하자"): C
  백엔드를 지웠다. 위에 적은 거절과 개발자 경로(`clCBackendDev`, `CYBER_C_BACKEND`, `-Dtest-backend`)도 함께 없앴다.
  지운 것은 `src/aot.c` · `src/aot.h`, `cgen.zig`의 `gen` 계열, `CL_TCC` · `CL_CC`, `CLEvalConfig.spawn_exe`,
  `VM.last_exe_error`, `AotCompileResult`다. `cgen.zig`의 FFI 쪽과 `libtcc`는 남는다.

  CLI는 `-tcc` · `-cc`에 'The C backend (-tcc) was removed. Run without the option.'을 낸다. CLI는 모르는 옵션을
  무시하므로, 안내가 없으면 조용히 VM에서 돈다. `VM`에서 필드를 지우면 `vm.h`의 `ZVM` 패딩 넷을 다시 잰다(빌드 오류가
  값을 알려 준다).

  네이티브 백엔드를 다시 한다면 LLVM으로 새로 만든다. `CL_LLVM`은 자리만 있고 컴파일은 `error.TODO`다. 옛 코드는
  `git show b9be5709:src/cgen.zig`로 본다.
- LLVM 백엔드(`src/llvm.zig` · `src/llvm_gen.zig`, `-Djit`)는 켜지 않는다. upstream도 2025-11 이후 손대지 않은 미완성
  경로다. Zig 0.17 업그레이드의 남은 항목 7(LLVM-C 번역 모듈)은 이 이유로 닫았다. 당시에는 `cy.hasJIT` 뒤에 있어 빌드에
  영향이 없으므로 두었고, 2026-11-04 죽은 코드 정리에서 파일을 지웠다.
- 복사-패치 JIT(`src/jit/`, CLI `-jit`)는 LLVM 백엔드와 다른 경로다. 2026-11-01에 확인해 보니 세 겹으로 동작하지 않는다.
  1. `src/compiler.zig`의 `C.BackendJIT` 분기가 `jitgen.gen` 앞에서 무조건 `error.Unsupported`를 돌려준다(upstream
     `f401a101`, 2024-07-10 "Refactor to `Slot`"부터).
  2. 그 분기를 지우면 `src/jit/gen.zig`에 `gen` 함수가 없어 컴파일되지 않는다. gen.zig는 IR을 `idx` 정수로 다루던 옛
     API(`genStmt(c, idx: u32)` 등) 그대로라 지금 IR(`*ir.Stmt` · `*ir.Expr`)과 맞지 않는다. Zig는 도달하지 않는 코드를
     분석하지 않아서 빌드는 통과한다.
  3. 그보다 앞서 `cyber -jit x.cy`는 `core.cy`의 `#[bind]` 함수에서 "Expected function implementation"으로 멈춘다.

  bytecode에 새 opcode를 넣을 때 JIT 지원은 맞추지 않는다. JIT를 살리려면 gen.zig를 지금 IR과 bytecode에 맞춰 다시 써야
  하므로 별도 결정이 필요하다.

  2026-11-01 결정: `Compiler.compile()` 맨 앞에서 `C.BackendJIT`를 "The JIT backend is not supported." 컴파일 오류로
  거절한다. CLI `-jit`과 임베딩 API `CL_JIT`에 똑같이 적용된다(lib 테스트 "JIT backend is rejected with a clear compile
  error."). `cyber help`에서 `-jit`를 뺐고 `docs/docs.md`의 JIT 절은 지원하지 않는다고 고쳤다. `CL_JIT` enum 값은 ABI
  호환을 위해 남긴다.

  2026-11-06 결정(사용자 지시): 잔재를 모두 지운다. 지운 것은 다음과 같다.
  - `src/jit/` 11개 파일(gen, 어셈블러, 스텐실, 생성 스크립트)
  - `Compiler.jitBuf` · `CompileResult.jit`, `Chunk.jit_funcs` · `Chunk.jit`
  - `bc_gen`의 JIT 생성 단계와 `func.info.jit` 분기
  - `FuncInfo.jit`(packed라 `padding`을 u3으로 늘려 크기 유지)
  - `#[jit]` 속성(parser · ast · sema, 테스트 `functions/jit_func.cy`)
  - `ByteCodeBuffer.labels`(JIT만 쓰던 역방향 점프 표)
  - `enter_jit` opcode(`vm.h` enum, `vm.c` `JENTRY` · `CASE`, `FRAME_JIT`, `JitEntry`, x86_64 `i2c` naked 어댑터)
  - `-Djit` 빌드 옵션과 `cy.hasJIT`, `TestBackend.jit`
  - lib-test `All declarations compile.`의 `jitgen` 예외

  남긴 것은 `CL_JIT` enum 값과 `cy.Backend.jit`(ABI), CLI `-jit`과 `Compiler.compile()`의 거절 오류, 그 lib 테스트다.
  `docs/docs.md` JIT 절은 코드가 제거됐다고 한 문장 고쳤다.
- 2026-12-14 검토(사용자): JIT는 구현 항목으로 넣지 않고 다시 볼 관문과 설계 제약만 둔다(`project_jit_gate.md`).
  컴파일러의 장기 방향은 MLIR이 아니라, 트리 IR과 바이트코드 사이에 중간 IR 한 층을 두는 것이다(`project_mid_ir.md`,
  계획 `docs/specs/2026-12-14-mid-ir-plan.md`). 범용화에 필요한 것은 `project_general_purpose.md`에 있다.

## 따라오는 우선순위

- 릴리스 번들과 `install.sh`는 CLI 실행 환경을 바로 쓰게 하는 데 맞춘다. 실행 환경은 실행 파일 `cyber`와 언어 서버
  `cyber-lsp`이고, 표준 모듈은 실행 파일에 들어 있다.
- 에이전트 루프 쪽 검토는 임베딩 API(`src/lib.zig`, `cyber.h`)와 `-Dffi=false` 같은 작은 구성이 기준이 된다.

## upstream과의 관계 (2026-10-31 추가)

- upstream(fubark/cyber)은 2025-11 커밋 이후 사실상 멈춰 있다. upstream이 끝내지 못한 재설계는 기다리지 않고 이 fork가
  직접 설계하고 구현한다. 당시 꼽은 것은 스택형 `Fiber`, REPL의 지역 변수 이월, Attributes 문서였고 모두
  들어갔다(`project_coroutines.md` Fiber 구현 절, `persist_main`, `docs/docs.md` Attributes 절). generator reset은 하지
  않기로 했다. 새 generator는 함수를 다시 불러 만든다.
- 순서는 용도를 따른다. 스크립트 CLI와 에이전트 루프 임베딩에 필요한 것부터 한다. 1.0 전까지는 upstream과의 호환보다
  설계를 앞세워 깨지는 변경을 허용하고, 막을 구멍은 경고 단계 없이 바로 오류로 한다(`project_borrow_model.md`,
  `project_str_byte.md`). 바꿀 때는 `docs/decisions`에 결정을 먼저 적는다.
- 코루틴 관련 경위와 평가는 `project_coroutines.md`에 있다.

## 정체성 (2026-11-20 추가)

- 개발 과정을 "자연어 → 의사 코드 → 타입 있는 자동 메모리 언어 → 저수준 시스템 언어"로 볼 때 사이버는 세 번째 단계
  언어다. 알고리즘과 메모리 관리를 따로 생각하게 하는 쪽이 기본이다. `move` · `&&` · `NoCopy` 같은 네 번째 단계 도구는
  성능을 다듬을 때 꺼내는 선택이다. 근거와 그에 따른 과제(마지막 사용 분석, 0.5 뒤)는
  `docs/study/11-design-principles-review.md` 2절에 있다.

## 0.5부터의 설계 원칙 (2026-11-30 추가)

0.4까지는 upstream이 남긴 설계의 구멍을 메우고 버그를 고치는 일이 중심이었다. 문서에만 있던 `try` 블록을 살렸고,
동작하지 않는 C 백엔드와 JIT는 거절하다가 지웠으며, Planned 표시는 남길 것과 뺄 것을 골랐다(`project_try_block.md`, 위
"백엔드", `project_planned_features.md`). 0.5부터는 이 fork가 언어의 모양을 직접 정한다(사용자, 2026-11-30). 아래는
그때까지의 결정에서 되풀이된 기준을 모은 것이다. 새 기능을 검토할 때 이 기준으로 먼저 따진다.

1. 의도는 선언에 드러낸다. 기본으로 다 여는 대신 선언이 고른 것만 연다. newtype의 `with Ops[...]`는 적은 연산자만
   열고(`project_branded_types.md`), `FsError!str`는 집합의 이름만 낸다(`project_error_sets.md`). 무엇이 뜻이 있는지는
   값의 의미가 정하므로 그 판단을 코드에 남긴다.
2. 검사는 컴파일 타임에 하고, 런타임에는 비용을 두지 않는다. newtype은 값 타입이라 할당이 없고, error set은 정적
   정보뿐이라 `!T`와 레이아웃이 같다. 런타임 표현을 바꾸는 안(Kotlin의 데이터 있는 오류, `distinct` 원시 타입)은 따로
   결정한다.
3. 새 키워드를 만들기보다 있는 문법을 넓힌다. `with`(trait 구현)에 `Ops`, 비트 OR `||`에 집합 합, 전치 `!`에 `E!T`를
   얹었다. 넓힌 문법은 기존 뜻과 같은 계열이어야 한다(비트 OR와 집합 합).
4. 작게 시작하고 마찰을 잰 뒤 넓힌다. branded type은 A(관용구 · 해시) 뒤에 B(연산자), effect는 error set 뒤에 R
   채널이다. 집합 추론, 다형성, payload처럼 비용이 큰 부분은 예제에서 필요가 보일 때 연다.
5. 오류 문구는 고칠 길을 말한다. 무엇이 틀렸는지, 어느 이름 · 타입인지, 어떻게 고치는지를 한 문장에
   담는다('`error.NotFoud` is not in the error set `ParseIntError`, so the comparison is always false. Its names are
   ...').
6. 모델이 쓰는 스크립트도 기준이다. tars-agent에서 스크립트를 쓰는 쪽은 모델이다. 그래서 표기가 늘어 토큰과 실수 지점이
   느는 설계는 그만큼의 검사 이득이 있어야 한다. 조용히 틀리는 코드(오류 이름 오타, 섞인 id)를 컴파일 오류로 바꾸는 것이
   우선이다.
7. 1.0 전까지는 깨지는 변경을 허용한다. 구멍은 경고 단계 없이 바로 오류로 만들고, 릴리스 노트의 호환성 절에 적는다.
