---
aliases: [약어집, abbreviations, 소스 약어]
tags:
  - study
  - cyber
  - glossary
  - source-reading
---

# Cyber 소스 약어집 (0.5.13)

> 소스 파일 이름과 식별자에 나오는 약어를 풀어 쓰고, 이 저장소에서 가리키는 대상을 적는다. 개념과 계보는
> [용어집](00-glossary.md)과 각 장에 있다. 이 문서는 "이 글자가 무엇의 줄임이고 어디에 정의되어 있는가"에 집중한다.
> 위치는 `adade453`(0.5.13)에서 `rg`로 다시 확인했다. 0.5.10(`c2e4dbd0`) 판에 있던 약어 가운데 0.5.13까지 사라진
> 것(`bc_gen` 계열, 0.5.13에서 삭제)은 "삭제"로 밝혀 남겼다. "유래" 줄은 일반 지식이며 이 저장소의 사실이 아니다.

## 읽는 법

- 같은 약어가 모듈마다 다른 타입을 가리키는 경우가 있다. 대표가 `Cstr`다(1절).
- 약어 하나를 찾을 때는 `rg -n "pub const <이름>\b|fn <이름>\b" src`로 정의부터 본다. 정의 위 `///` · `//!` 주석이 가장
  정확한 설명이다. 단 낡은 주석도 있다. 0.5.10의 `src/ir.zig` 머리 주석이 그랬고 지금은 고쳐졌다(아래 IR).
- 0.4.17에 `sema.zig`(15,418줄)를 주제별 `sema_*.zig` 17개로 나눴다(`docs/decisions/project_sema_split.md`). 0.5.13의
  `sema.zig`는 1,778줄이고, `sema*.zig` 18개의 합은 32,401줄이다. 다른 파일의 선언은 재수출 별칭 없이 `sema_x.name`으로
  부른다. 그래서 이름 앞의 파일 접두가 곧 위치다.
- 0.5.12에 코드 생성이 트리 IR → MIR → 바이트코드로 바뀌었다. 옛 경로는 `-Dmir=false`로 한 릴리스 남았다가 0.5.13에서
  지워졌다(`8086228f`, 2026-12-20). `bc_gen.zig`는 없어졌고, 그 일은 다음 파일들로
  나뉘었다(`docs/decisions/project_mid_ir.md`, 04장). 옛 판의 `src/bc_gen.zig:줄` 위치는 이 파일들에서 함수 이름으로
  다시 찾는다.
  - `mir_lower.zig`: 트리 IR → MIR
  - `mir_opt.zig` · `mir_coalesce.zig`: MIR pass
  - `mir_bc.zig`: MIR → 바이트코드
  - `bc_emit.zig`: 명령 방출기
  - `codegen.zig`: 드라이버

---

## 1. 핵심: IR, MIR, cte, Cstr, ExprResult

### IR: intermediate representation

| 항목 | 내용 |
| --- | --- |
| 파일 | `src/ir.zig`(960줄) |
| 만드는 곳 | sema가 AST를 훑으면서 동시에 만든다. 생성 API는 `ir.Buffer`의 `newExpr`(`:892`), `newStmt`(`:918`), `pushStmt`(`:932`) |
| 쓰는 곳 | `mir_lower` 하나(`codegen.genChunkInner`, `src/codegen.zig:42` → `mir_bc.genFuncBlock` · `genMainBlock` → `mir_lower`). 0.5.11까지는 `bc_gen`이 트리 IR에서 바로 바이트코드를 냈다. C 백엔드는 0.4.19에서 지웠다(`54ce4f2e`) |
| 모양 | 트리. 문장은 `next`로 이은 리스트이고 식은 자식 포인터로 잇는다. 노드마다 AST 노드 포인터를 든다. `StmtCode` 26개, `ExprCode` 70개(0.5.10은 30 · 73) |
| 메모리 | 청크의 arena에서 노드마다 할당하고 `Chunk.deinit`에서 한꺼번에 푼다 |

머리 주석(`src/ir.zig:8-24`)은 설계 의도를 밝힌다. AST는 sema 결과를 담기에 맞지 않는다. 그래서 타입 검사, lifetime,
ARC, 소멸자 같은 무거운 일을 IR 단계에서 끝내고, 코드젠은 단순 번역만 하게 한다. 이 때문에 IR에는 소스에 없는 노드가
들어간다. 관리 임시값을 지역 변수로 꺼내기, 값 복사, retain/release, 정적 변수 초기화, zero 값이 그런 노드다.

0.5.10 판이 낡았다고 적은 두 구절("선형 배열", "bytecode and C backends")은 고쳐졌다. 지금 주석은 "`Buffer`의 arena에서
할당해 포인터로 이은 트리"이고 "`mir_lower.zig`가 트리 IR을 MIR로 내리고 `mir_bc.zig`가 생성한다"고 적는다. 이 문서들은
`ir.zig`의 IR을 MIR과 구별해 "트리 IR"이라 부른다.

```text
source ─▶ Tokenizer ─▶ parser(AST) ─▶ sema ──▶ 트리 IR ─▶ mir_lower ─▶ MIR ─▶ mir_opt · mir_coalesce ─▶ mir_bc ─▶ bytecode ─▶ vm.c
                                       │                                                          (bc_emit로 방출)
                                       └▶ cte(컴파일 타임 평가) ─▶ ct_inline(IR 상수)
```

- 유래: 컴파일러가 소스와 대상 코드 사이에 두는 표현이다. LLVM IR, Zig ZIR/AIR, Rust HIR/THIR/MIR처럼 여러 단계를 두는
  것이 보통이다. Cyber는 0.5.11까지 트리 IR 한 단계였고, 0.5.12에 그 아래에 MIR을 더해 두 단계가 됐다. 둘 다 SSA가
  아니다.

### MIR: mid-level IR

| 항목 | 내용 |
| --- | --- |
| 파일 | `src/mir.zig`(1,484줄, 자료 구조 · `layout` · 텍스트 출력 · 검사), `mir_lower.zig`(2,431줄), `mir_opt.zig`(463줄), `mir_coalesce.zig`(704줄), `mir_bc.zig`(2,411줄) |
| 만드는 곳 | `mir_lower`가 함수 블록(`ir.FuncBlock`)이나 main 블록 하나를 `mir.Body` 하나로 내린다. 인라인도 여기서 한다(`lowerInline`, `src/mir_lower.zig:1588`, 정책은 `inline_policy.zig`) |
| 쓰는 곳 | `mir_bc`의 `Gen`(`src/mir_bc.zig:365`)이 레지스터를 배정하고(`assignRegs`, `:650`) `bc_emit`를 불러 명령을 쓴다 |
| 모양 | 함수 본문이 basic block의 제어 흐름 그래프다. 블록은 중첩 식이 없는 문장 목록과 terminator 하나로 이루어진다. 값은 place(지역 변수 + 필드 · 인덱스 · deref projection 경로)에 살고, operand는 place를 copy나 move로 읽는다. `retain` · `drop` · `storage_live` · `storage_dead`가 명시적이다(`src/mir.zig` 머리 주석) |
| 메모리 | body마다 arena. body가 끝나면 한꺼번에 푼다 |
| 보기 | trace 빌드에서 환경 변수 `CYBER_MIR_DUMP=<함수 이름>`(`main`은 main 블록, `src/mir_bc.zig:191`) |

MIR 쪽 식별자:

| 이름 | 뜻 · 위치 |
| --- | --- |
| `Body` / `Block` / `BlockId` | 함수 하나의 MIR / basic block / 블록 번호(`src/mir.zig:427`, `:399`) |
| `Local` / `LocalId` / `LocalKind` | MIR의 지역 변수. 트리 IR의 지역 변수 id는 블록이 끝나면 되돌려 쓰는 칸이지만, 이것은 `declare_local`마다 새로 만든다(`mir_lower`의 `ir_locals` 스택이 둘을 잇는다) |
| `Place` / `Proj` | 값이 놓인 자리 = 지역 변수 + projection 경로(`src/mir.zig:85`, `:63`) |
| `Operand` / `Rvalue` | 문장의 피연산자(place의 copy · move, 상수) / 대입의 우변(`:114`, `:197`) |
| `Stmt` / `Terminator` | 블록 안 문장 / 블록 끝의 분기 · 호출 · 반환(`:229`, `:297`) |
| `Mark` | `storage_live` · `storage_dead`: 지역 변수의 저장 구간이 시작하고 끝나는 곳(`:410`). 레지스터 배정의 입력 |
| `Cancel` | 호출 지점의 취소 처리(없음 / pad 블록 등, `:288`). sema가 만든 cancel pad(`sema_call.semaCancelPad`)를 `mir_lower.lowerCancel`이 옮긴다 |
| `layout` | 블록 배치 순서를 정한다(`:659`). pad 같은 곁 코드는 본문 뒤로 간다 |
| `forwardAddrs` | `mir_opt`의 pass. `p = &x`만 담는 지역 변수 `p`의 `p.*.f`를 place `x.f`로 바꾼다(`src/mir_opt.zig:52`) |
| `coalesce` | register coalescing. 복사 `d = s`의 두 지역 변수가 간섭하지 않으면 같은 레지스터를 써 `mov`를 없앤다(`mir_coalesce.zig`, `wrapOf` `:444`) |
| `FrameShape` | 호출 프레임의 모양(반환 값, 호출 정보와 callee 칸, 인자). `mir_bc` 머리 주석 |
| `MirUnsupported` | `mir_lower`가 받지 못한 트리 IR 형태. 내부 오류이며 그 노드의 컴파일 오류로 보고된다(`reportUnsupported`) |
| `in_pad` / `cold_depth` | lowering 중 cancel pad 안 / 오류 경로 안이라는 표시. 그 안의 호출은 인라인하지 않는다(`src/mir_lower.zig:1516`) |

- 유래: Rust의 MIR(RFC 1211, 2015)이 이름과 어휘(place, rvalue, terminator, `StorageLive` · `StorageDead`)의 출처다.
  Cyber의 MIR은 borrow checking이 아니라 코드 생성(레지스터 배정, 인라인, 복사 제거)을 위해 들어왔다. borrow · move
  검사는 여전히 sema가 한다. 검사를 MIR로 옮기는 것은 계획의 3단계다(`docs/specs/2026-12-14-mid-ir-plan.md` 4절).

### cte: compile-time evaluation(컴파일 타임 평가기)

| 항목 | 내용 |
| --- | --- |
| 파일 | `src/cte.zig`(3,780줄), 연결부 `src/ct_inline.zig`(477줄) |
| 진입점 | `cte.evalCall`(`src/cte.zig:1332`), `cte.evalFunc`(`:29`) |
| 방식 | 바이트코드 VM이 아니라 AST를 직접 도는 인터프리터다. 0.5.11부터 평가 예산이 있다. 컴파일 하나에 반복 · 호출 1,000,000단계까지이고(`sema_resolve.MaxInlineEvalSteps`, `src/sema_resolve.zig:555`), 넘으면 'Compile-time evaluation takes too many steps. ...' 컴파일 오류가 난다(실행 확인). 0.5.10까지는 예산이 없었다(10장 O-20) |
| 쓰이는 곳 | `const x = f()`, `#if`, `#for`, `#[consteval]`, 템플릿 인자, 타입 계산(`type.fn_ret(...)` 등) |

관련 약어:

| 약어 | 풀이 | 뜻 · 위치 |
| --- | --- | --- |
| `ct` | compile time | `ct_inline`, `ExprResultType.ct_value`(`src/sema.zig:530`), `Cstr.allow_ct_sym`, `pushCtBlock`(`src/ct_inline.zig:466`). 컴파일 타임에만 존재하는 값 · 블록 |
| `ct_inline` | compile-time inline | cte가 계산한 값을 IR 상수로 바꾸고 `#if` · `#for`를 sema와 잇는 모듈 |
| `EvalInt` / `EvalStr` | evaluated int / str | 컴파일 타임 전용 타입(`bt.EvalInt`, `src/types.zig:1441`; 힙 쪽 `EvalStr`는 `src/heap.zig:911`) |
| `eval_ref` | evaluation reference | const eval에서 쓰는 rc 타입 kind. 컴파일 대상과 무관하게 항상 8바이트다(`src/types.zig:36`의 주석). Option의 `zero_union` 대상이다 |
| `host_const_eval` / `host_builtin` | host constant evaluation / host builtin | Zig로 구현해 컴파일 중에 부르는 함수 종류(`src/sym.zig:910-911`). 소스에 "TODO: rename to `host_builtin`" 주석이 남아 둘이 공존한다 |
| `ConstEvalContext` | | `host_const_eval` 함수에 넘기는 문맥(`cy.ConstEvalContext`). C API 쪽 이름은 `CLConstEvalContext` |

- 유래: Zig `comptime`, C++ `constexpr`/`consteval`, D CTFE(compile-time function execution)다. Cyber의 `#` 접두
  구문(`#if`, `#for`)은 Zig `inline for`와 비슷한 자리다.

### Cstr: constraint(제약)

`Cstr`는 constraint의 줄임이다. 공통된 뜻은 "이 식을 처리할 때 바깥이 안쪽에 거는 조건"이지만, 모듈마다 다른 타입이다.

| 정의 위치 | 무엇을 제약하나 | 주요 필드 |
| --- | --- | --- |
| `src/sema.zig:704` `sema.Cstr` | 기대 타입과 맞춤 정책 | `target_t`(기대 타입), `reqTypeCstr`(안 맞으면 오류), `fit_target`(맞춰 변환), `use_as_borrow`, `assign_to_local`, `return_infer_error`(overload 후보를 시험하는 중에는 리터럴 추론 오류를 내지 않음), `soft_fits`, `allow_ct_sym`, `join_hint`(`if` 식의 `else` 합류) |
| (삭제, 0.5.12까지) `src/bc_gen.zig`의 코드 생성 쪽 `Cstr` | 값을 어느 레지스터에 둘지 | `type: CstrType`(`simple` · `tempReg` · `localReg` · `captured` · `discard`), `data.slot.dst`. `bc_gen`과 함께 없어졌다. 0.5.13에서 목적지는 MIR의 `Place`이고, 방출기에는 `GenValue`(`src/bc_emit.zig:1302`)만 남았다 |
| `src/cte.zig:1328` `CallCstr` | cte 호출이 값을 요구하는지 | `req_value` |
| `src/cte.zig:1390` `ExprCstr` | cte 식의 기대 타입 | `type`, `match_generic_type`, `check`, `fit_target`, `resolve_new_type` |
| `src/sym.zig:593` `WithCstr` | 템플릿 `with` 절의 타입 제약 | `name`, `cstr_t` |

`cgen.zig`의 빈 `Cstr`는 C 백엔드와 함께 사라졌고(0.4.19), 코드 생성 쪽 `Cstr`는 `bc_gen.zig`와 함께 사라졌다. 0.5.13의
`rg -n 'Cstr' src/bc_emit.zig src/mir*.zig`는 아무것도 찾지 못한다.

```zig
// sema 쪽: "이 식은 int여야 한다, 안 맞으면 오류"
const cstr = sema.Cstr.initRequire(int_t);   // target_t = int, reqTypeCstr = true, fit_target = true

// 코드 생성 쪽(0.5.12까지의 bc_gen): "결과를 지역 레지스터 3에 써라"
// Cstr{ .type = .localReg, .data = .{ .slot = .{ .dst = 3 } } }
// 0.5.13: MIR 문장 `_3 = <rvalue>`의 목적지 Place가 그 자리다
```

- 유래: sema의 `Cstr`는 기대 타입을 아래로 내려보내는 통로다. bidirectional type checking의 check 모드를 떠올리게 하지만
  모드 구분이 명시적이지 않다. 그래서 03장은 "넓은 뜻의 local type inference"라 부른다(용어집 참고). 0.5.12까지의 코드
  생성 쪽 `Cstr`는 레지스터 VM 코드젠에서 흔한 destination hint였다. Lua `luaK_exp2reg`의 목표 레지스터와 같은 발상이다.

### ExprResult

| 항목 | 내용 |
| --- | --- |
| 정의 | `src/sema.zig:556` |
| 뜻 | sema가 식 하나를 처리한 결과 |
| 필드 | `resType`(`value` · `value_local` · `value_field` · `sym` · `varSym` · `const_` · `func` · `capturedLocal` · `ct_value` · `infer_error` · `pinned_borrow`, `:521`), `type`, `data`(값이면 borrow의 owner `parent_local` 등), `addressable`(지역 변수 · 필드 접근), `owned`(소유한 임시값인가), `check_struct_field_access`, `ir`(만든 IR 식) |

`owned`와 `parent_local`은 06장이 다루는 ownership · borrow 추적의 입력이다.

---

## 2. 파일 · 모듈 이름

| 약어 | 풀이 | 파일 | 비고 |
| --- | --- | --- | --- |
| `ast` | abstract syntax tree | `ast.zig` | parser 산출물. `NodeType` 128개 |
| `sema` | semantic analysis | `sema.zig` + `sema_*.zig` 17개 | 이름 해석 · 타입 검사 · overload · ownership 연산 삽입 · borrow checking · 트리 IR 생성 |
| `sym` | symbol | `sym.zig` | 이름 있는 모든 것의 공통 머리 |
| `bc_gen` / `bcgen` | bytecode generation | (삭제, 0.5.12까지 `bc_gen.zig`) | 트리 IR → 바이트코드를 한 번에 하던 생성기. 0.5.12에 MIR 경로가 기본이 됐고 0.5.13에서 지워졌다(`8086228f`) |
| `mir` | mid-level IR | `mir.zig` | 1절. CFG 모양의 중간 IR과 그 검사 · 출력 |
| `mir_lower` | MIR lowering | `mir_lower.zig` | 트리 IR → MIR, 인라인(`lowerInline`) |
| `mir_opt` | MIR optimization | `mir_opt.zig` | lowering 뒤 pass(`forwardAddrs`) |
| `mir_coalesce` | register coalescing | `mir_coalesce.zig` | 복사로 이어진 지역 변수를 한 레지스터에 묶는다 |
| `mir_bc` | MIR → bytecode | `mir_bc.zig` | 레지스터 배정(may-live 구간 + linear scan), 호출 프레임, cancel 표. `compiler.zig`는 `mir_bc.Cache`를 든다 |
| `bc_emit` / `emit` / `bc` | bytecode emitter | `bc_emit.zig` | 명령을 `ByteCodeBuffer`에 쓰고 프레임(`Proc`, `beginFunc` · `endFunc`) · 포인터 레이아웃 · relocation · debug sym · vtable을 맡는다. IR을 걷지 않는다. `mir_bc` · `codegen`은 `emit`, `chunk.zig`는 `bc`라는 별칭으로 부른다 |
| `codegen` | code generation | `codegen.zig`(78줄) | 드라이버. 청크마다 함수 블록을 `mir_bc`로 넘긴다(`genAll`) |
| `inline_policy` | | `inline_policy.zig` | 인라인 가능 판정(`can_inline`)과 한도 상수 |
| `ffi_tramp` | FFI trampoline | `builtins/ffi_tramp.zig` | 흔한 서명의 extern 호출용으로 미리 만든 trampoline 풀. TinyCC 시작 비용을 피한다(0.5.11, `project_startup_compile_cost.md`) |
| `cgen` | C (code) generation | `cgen.zig` | 0.4.19부터 FFI의 `#[extern]` 접착 C 코드 생성만 남았다 |
| `cte` | compile-time evaluation | `cte.zig` | 1절 |
| `ct_inline` | compile-time inline | `ct_inline.zig` | 1절 |
| `capi` | C API | `capi.zig` | `cyber.h`의 Zig 쪽 미러. 소스에서는 `const C = @import("capi.zig")` |
| `lib` | library | `lib.zig`, `lib_test/` | libcyber 임베딩 진입점과 lib 테스트 |
| `vm` | virtual machine | `vm.zig`, `vm.c`, `vm.h` | 인터프리터 루프는 C(`vm.c`) |
| `vmc` | VM C header | 빌드가 `vm.h`를 translate-c한 Zig 모듈(`build.zig`의 `create_vmc_mod`) | `cy.vmc.RES_SUCCESS`처럼 쓴다 |
| `ffi` | foreign function interface | `std/os_ffi.zig`, 빌드 옵션 `-Dffi` | musl · `lib` 빌드는 FFI가 기본으로 꺼진다 |
| `tcc` | Tiny C Compiler | `tcc_stub.zig`, `builtins/c.zig` | FFI 접착 코드를 libtcc로 메모리에서 컴파일 |
| `dynlib` | dynamic library | `dynlib.zig` | `dlopen` 계열 |
| `cli` | command-line interface | `cli.zig`, `std/cli.cy` | CLI 전용 모듈 로더 |
| `lsp` | Language Server Protocol | `lsp_main.zig`, `src/lsp/` | `cyber-lsp`(`zig build lsp`) |
| `ln` | linenoise | `ln_stub.zig` | REPL 줄 편집 |
| `stdx` | standard library extensions | `src/stdx/` | Zig `std` 보충(`testing`, `ds` 등) |
| `fmt` | format(메시지) | `fmt.zig` | 오류 문구 포맷. `cy.fmt.v`(`:130`). `cyber fmt`가 아니다 |
| `format` | (source) formatter | `format.zig`, `format_cli.zig` | `cyber fmt`. 토큰 스트림을 다시 내보낸다 |
| `doc_cli` | | `doc_cli.zig` | `cyber doc`, `cyber doc --for-agents`(내장 `docs/docs.md`, `docs/agent-guide.md`) |
| `cy` | Cyber | `cyber.zig`, `builtins/cy.cy` | Zig 쪽 루트 네임스페이스이자 스크립트용 `cy` 모듈(`cy.parse`, `cy.eval`) |
| `refs` | references | `refs.zig` | 편집기 도구용 이름 참조 기록(`cl_vm_set_symbol_info`) |
| `fiber_wait` | | `fiber_wait.zig` | fiber 대기 표, `Scope` 준비 큐(`ScopeQueue`), 스레드별 timer(`TimerQueue`)(07장) |
| `global_init` | global initializer | `global_init.zig` | 전역 변수 초기화식의 도달 검사(F-88, 03장 4.9) |
| `mem_account` | memory accounting | `mem_account.zig` | VM 할당 계수와 `cl_vm_set_memory_limit`(F-41) |
| `cache` | | `cache.zig` | URL로 받은 것의 캐시 `~/.cyber/url`(URL import · `#c.bind_lib` · `os.cache_url`, CLI `-r`) |
| `win32` | | `win32.zig` | Cyber가 부르는 kernel32 함수(Zig 0.16이 std에서 뺀 것) |
| `dce` | dead code elimination | (삭제) | `dce.zig`는 꺼진 죽은 코드라 `bc169c5b`(0.4.3)에서 지웠다. `fiber.zig` · `llvm_gen.zig`도 같은 커밋 |
| `jit` / `aot` | just-in-time / ahead-of-time | (삭제) | `src/jit/`는 `b4145397`(0.4.3), `aot.c` · `aot.h`는 `54ce4f2e`(0.4.19). `cyber.h`의 `CL_JIT` · `CL_LLVM` 열거값만 구현 없이 남았다 |

`sema_*.zig` 17개의 약어 풀이(줄 수는 03장 4.1의 표):

| 파일 | 접미의 뜻 |
| --- | --- |
| `sema_access` | 인덱스 · 필드 · 풀기(access) |
| `sema_alias` | `^T` · 전역 변수 뒤 별칭의 런타임 exclusivity 표시(0.5.8). 0.5.11 ~ 0.5.13에 지역 변수에 담은 borrow · 루프 캡처 · slice 원소까지 넓어져 3,000줄이 됐다 |
| `sema_assign` | 대입, 복합 대입 |
| `sema_borrow` | borrow 계수, shared · exclusive 검사 |
| `sema_call` | 호출식, cancel pad, `spawn` |
| `sema_err` | error set 합 · 전파 |
| `sema_expr` | 식 일반, 이항 · 단항, lambda와 결과 타입 추론 |
| `sema_func` | 호출 매칭, overload resolution, 템플릿 인자 추론 |
| `sema_hint` | 오류 문구의 제안(hint). 기대 타입 전달이 아니다 |
| `sema_init` | 초기화 리터럴 |
| `sema_lit` | 리터럴, 암시적 변환 `semaFitTarget` |
| `sema_local` | 지역 변수, 블록 · proc push/pop, 함수 본문 |
| `sema_move` | 평가 순서(`seqPush` · `seqFlush`), ownership · move, 전역 변수에서 값 꺼내기(`finishGlobalTake`) |
| `sema_resolve` | 선언 · 템플릿 해소(resolve), `ResolveContext` |
| `sema_stmt` | 문장, non-lexical borrow 종료(`lastNamingStmt`), `try` · `scope` |
| `sema_switch` | `switch` |
| `sema_type` | 타입 식 해석, `type X const:`, trait · `Dyn` 검사, 값 타입 크기 한계(`checkValueSize`) |

---

## 3. 소스에서 자주 쓰는 짧은 별칭

파일 머리의 `const X = ...` 별칭은 한 번 익히면 모든 파일에서 같은 뜻이다.

| 별칭 | 원래 이름 | 예 |
| --- | --- | --- |
| `cy` | `@import("cyber.zig")` | `cy.Chunk`, `cy.Type`, `cy.sema`, `cy.ir` |
| `C` | `@import("capi.zig")` | `C.HostFn`, `C.VM` |
| `bt` | `cy.types.BuiltinTypes` | `bt.I64`, `bt.EvalInt`, `bt.FuncSig` |
| `v` | `cy.fmt.v` | `reportErrorFmt("... `{}`", &.{v(t)}, node)` |
| `vmc` | translate-c한 `vm.h` | `vmc.RES_SUCCESS`, `vmc.ResultCode` |
| `c` (함수 인자) | 대개 `*cy.Chunk` | `fn seqPush(c: *cy.Chunk, ...)`. `*Compiler`일 때도 있으니 타입을 본다 |
| `t` (함수 인자) | 대개 `*cy.Thread` | `fn zAwait(t: *cy.Thread, ...)`. 테스트 파일에서는 `stdx.testing` 별칭이기도 하다 |

---

## 4. 식별자 안의 약어

### 4.1 컴파일러

| 약어 | 풀이 | 뜻 / 예 |
| --- | --- | --- |
| `decl` | declaration | `FuncDecl`, `declNode()` |
| `sig` | signature | `FuncSig`(`src/sema.zig:1008`), `func.sig.ret` |
| `func` / `fn` | function | `funcptr_t`, `fn_ret` |
| `recv` | receiver | 메서드의 `self` 인자 |
| `expr` / `stmt` | expression / statement | `ExprResult`, `StmtCode` |
| `lhs` / `rhs` | left / right-hand side | 이항식 양쪽 |
| `ctx` | context | `ResolveContext`, `ConstEvalContext` |
| `ret` | return | `ret_size`, `RET_GEN` |
| `tmp` | temporary | 임시 레지스터 · 임시값 |
| `idx` | index | |
| `elem` | element | `elem_t` |
| `inst` | instruction | VM 명령(`Inst`, `pc`의 타입). 컴파일러 쪽 템플릿 인스턴스는 `Instance`(`src/template.zig:16`)로 풀어 쓴다 |
| `seq` | sequence(평가 순서) | `seqPush`(`src/sema_move.zig:119`), `seqFlush`(`:183`), `Chunk.seq_pending`. 끝난 피연산자를 문장 앞에서 지역 변수로 끌어올려 left-to-right를 지킨다 |
| `proc` | procedure | sema의 함수 본문 단위 상태(`sema.Proc`, `src/sema.zig:383`), 방출기의 프레임 상태(`bc_emit.Proc`, `src/bc_emit.zig:1214`, `c.cur_proc`) |
| `cont` | continuation 또는 continue | 문맥으로 구분한다(대기 큐 / 루프 `continue`) |
| `opt` | option 또는 options | `?T` 타입 / 빌드 · 함수 옵션 |
| `res` | result | `ExprResult.resType`, `CLEvalResult` |
| `src` / `dst` | source / destination | 레지스터 이동 |
| `_t` 접미사 | type | `target_t`, `elem_t`, `cstr_t` |
| `rt_` 접두 | runtime | `rt_id`(`src/bc_emit.zig:662`), `rt_relocations`(`src/chunk.zig:430`), `rt_param_idx`(`src/sema_resolve.zig:933`). 실행 시점의 id · 상태 |
| `NullId` | null id | `maxInt(u32)`. 없는 id를 뜻하는 센티널(`src/cyber.zig:134`; C 쪽 `CL_NULLID`) |

### 4.2 코드 생성(`mir_bc` · `bc_emit`)

| 약어 | 풀이 | 뜻 |
| --- | --- | --- |
| `reg` | register | 레지스터 VM의 슬롯(8바이트). `Reg = u16`(`src/bc_emit.zig:19`), `reg_end`(프레임에서 다음 빈 슬롯), `max_regs`, `type_reg_size`(`:988`). `bc_gen` 시절에는 `reg_end`가 임시 스택의 꼭대기였고, 지금은 `mir_bc.assignRegs`가 구간으로 배정한다 |
| `GenValue` | generated value | 값이 놓인 위치(지역 변수 · 임시 레지스터, `src/bc_emit.zig:1302`). 트리 시절 구조의 잔재다(HANDOFF의 MIR 2단계 잔여) |
| `cold_depth` | | 오류 경로 안의 깊이(`src/mir_lower.zig:202`). 이것이 0이 아니거나 cancel pad 안(`in_pad`)이면 인라인하지 않는다(`:1516`) |
| `bc_hot` | bytecode hot | 루프에서 불리는 함수 표시(`FuncInfo.bc_hot`, `src/sym.zig:955`; `src/sema_call.zig:587`에서 켬). 인라인 비용 규칙이 쓴다(`src/mir_lower.zig:1530`) |
| `bc_param_pinned` | | (삭제, 0.5.12까지) 본문이 대입하거나 주소를 잡는 매개변수의 비트 집합. `bc_gen`과 함께 없어졌다. 인라인된 `&지역` 인자를 레지스터로 읽는 일은 MIR pass `forwardAddrs`가 맡는다 |
| `ptr_table` / `ptr_layouts` | pointer table / layouts | 호출 지점 pc → 스택 안을 가리키는 슬롯 배치. 스택 이동 보정용(04장 4.10, 05장 4.7) |
| `cancel_table` | | 지점 pc → cancel pad pc(04장 4.9) |
| `inline_sites` | | 인라인 구간과 부모 사슬. 트레이스 펼치기용 |
| `debugTable` / `DebugSym` | debug symbol | pc → 소스 위치(`DebugSym`, `src/bytecode.zig:852`). 실패할 수 있는 명령에만 붙인다 |
| `pushFCode` | push failable code | `F`는 failable. 실패할 수 있는 명령이라 debug sym을 함께 넣는다(`src/chunk.zig:993`, `pushFailableDebugSym` `:964`) |
| `func_table` | | 각 함수 `chk_stk`의 pc. pc → 프레임 메타데이터 |
| `cancel_sites` | | `mir_bc`가 모으는 "취소 표 항목이 있는 호출" 목록(`src/mir_bc.zig:383`). 함수 끝에서 `cancel_table`로 쓴다(`:637`) |
| `ptr_layout_builder` | | 방출 중인 프레임의 슬롯별 포인터 표시. 호출 지점에서 `ptr_table` 항목이 된다 |

### 4.3 VM · 런타임

| 약어 | 풀이 | 뜻 |
| --- | --- | --- |
| `pc` | program counter | 현재 명령 위치(`Inst*`) |
| `fp` | frame pointer | 현재 호출 프레임의 시작. 반환 슬롯이 맨 앞이다 |
| `rc` | reference count | 객체 헤더의 참조 수 |
| `ARC` | automatic reference counting | 컴파일러가 retain/release를 넣는 방식. `^T`에만 쓴다 |
| `vtable` | virtual (method) table | trait 메서드 dispatch 표(`vm.vtables`) |
| `chk` / `stk` | check / stack | `CHK_STK`: 함수 진입 시 스택 여유 검사와 fp 조정 |
| `ovf` | overflow | `AddOvf` 등 overflow 검사 명령(0.5.0) |
| `i8` ~ `i64` / `r8` ~ `r64` / `f32` · `f64` | signed integer / raw integer / float | `r`은 unsigned가 아니라 "부호 비트를 해석하지 않는 raw 정수"다(`type r8 = Raw[8]`, `src/builtins/core.cy:531`; `byte`도 `Raw[8]`, `:530`). raw 정수는 넘치면 wrap |
| `u48` | unsigned 48-bit | `setOpArgU48`(`src/bytecode.zig:193`): 6바이트 피연산자에 호스트 함수 포인터를 담는다 |
| `host_depth` | | 스택에 걸린 호스트(C/Zig) 프레임 깊이. 0이 아니면 fiber `suspend`와 `CL_AWAIT`가 막힌다(`src/vm.zig:1296`) |
| `dyn` | dynamic | 0.3의 동적 타입. 0.4 이후 타입 시스템에는 없다(`Dyn[T]`는 trait의 동적 dispatch로 다른 것) |

### 4.4 opcode (`src/vm.h`의 `Code*` 열거, 145개. 0.5.10의 144개에 `GLOBAL_ADDR`가 더해졌다)

| opcode | 풀이 |
| --- | --- |
| `CHK_STK` | check stack. 함수 첫 명령. 반환 슬롯을 프레임 앞에 두고 스택이 모자라면 키운다 |
| `CALL` / `CALL_HOST` / `CALL_TRAIT` / `CALL_UNION` / `CALL_PTR` | VM 함수 / 호스트 함수 / trait 메서드(vtable) / 함수 union(클로저 등) / 함수 포인터 호출 |
| `RET_GEN` | return generator. generator 함수 호출이 본문을 실행하지 않고 프레임을 힙에 복사해 `Generator`를 돌려준다 |
| `RET_Y` | return (from) yield. `yield v`가 값을 반환 슬롯에 쓰고 프레임을 힙으로 되돌려 쓴 뒤 소비자로 돌아간다 |
| `GEN_NEXT` / `GEN_END` | generator `next()` / `end()`. `GEN_NEXT`는 힙 프레임을 소비자 스택으로 `memcpy`한다 |
| `FIBER_RESUME` / `SUSPEND` / `FIBER_END` | stackful fiber 전환(0.4.7). 스택 자체를 바꾼다 |
| `AWAIT` | `Future.await()`. Zig `zAwait`(`src/vm.zig:1356`)로 넘긴다 |
| `CHK_ERR_SET` | check error set(0.5.7). `#[bind]` 함수의 반환 오류가 선언한 집합 안인지 확인한다(`zCheckErrSet`, `src/vm.zig:1595`). 0.5.11부터 함수 값 · trait를 거친 호출 뒤에도 붙는다(`bc_emit.push_chk_err_set_dyn_reg`, `src/mir_bc.zig:2242`, 10장 O-15) |
| `GLOBAL_ADDR` | 힙 값을 담은 전역 변수의 주소 얻기(0.5.11). spawn 스레드에서 실행되면 'A spawned thread cannot use the global `g`. ...' panic을 낸다(`zPanicGlobalOffMain`, `src/vm.zig:1586`, `project_spawn_globals.md`) |
| `AddOvf` · `SubOvf` · `MulOvf` · `AddI16Ovf` · `NegOvf` | 부호 있는 정수 overflow 검사(0.5.0). 넘치면 'Integer overflow.' panic. 옛 명령과 달리 CamelCase로 이름 붙었다 |
| `AddI16` · `AddMulI16` · `And64` | 손으로 고른 superinstruction(즉치 덧셈, `a + i*k`, 마스크 and) |
| `Trait` | `Dyn` 값 만들기(vtable 인덱스 + 데이터 포인터, `src/vm.c:1343`) |
| `TRAP` / `TRAP_DEBUG` | panic 지점 |

덤프(`cyber compile`)에서는 소문자 이름(`chk_stk`, `call`, `ret_gen`)으로 찍힌다. 일부 명령은 피연산자가 덤프에 나오지
않는다(04장 6.12).

### 4.5 접두사 규칙

| 접두사 | 뜻 | 예 |
| --- | --- | --- |
| `cl_` / `CL` | 임베딩 C API(`src/include/cyber.h`). 무엇의 줄임인지는 헤더에 적혀 있지 않다(Cyber Library로 추정) | 함수군: `cl_vm_*`(VM · eval · 한도 · 세션 · `cl_vm_wait`), `cl_thread_*`(호스트 함수 안에서 인자 · 반환), `cl_mod_*`(모듈 바인딩, `cl_mod_lazy_bodies`, `cl_mod_std`), `cl_future_*`(호스트 future). 타입: `CLVM`, `CLThread`, `CLEvalConfig`, `CLReport`. 결과: `CL_SUCCESS`, `CL_AWAIT` |
| `z` / `z_` | Zig로 구현해 C(`vm.c`)에 export한 함수(`@export` 목록, `src/vm.zig:1650` 근처) | `zAwait`, `zCheckErrSet`, `zCallTrait`, `zPanicGlobalOffMain`, `z_ret_generator` |
| `Z` | C 쪽에서 본 Zig 구조체(`src/vm.h`) | `ZVM`, `ZThread`, `ZSlice`, `ZList` |
| `RES_` | VM 실행 결과 코드(C, `src/vm.h:863`의 `ResultCode`) | `RES_SUCCESS`, `RES_AWAIT`, `RES_PANIC`, `RES_STACK_OVERFLOW`(오류가 아니라 스택 확장 요청), `RES_INTERRUPT`, `RES_UNKNOWN` |
| `@` (Cyber 소스) | 컴파일러 · 런타임 내부 함수, 특수 메서드 | `@send`, `@deinit`, `@copy`, `@check_sendable`, `@isUniqueRef`, `@index_addr`, `@program_init` |
| `#` (Cyber 소스) | 컴파일 타임 구문 · 속성 | `#if`, `#for`, `#[bind]`, `#[extern]`, `#[inline]`, `#[consteval]` |

---

## 5. 혼동하기 쉬운 쌍

| 쌍 | 구분 |
| --- | --- |
| 트리 IR(`ir.zig`) vs MIR(`mir.zig`) | sema가 만드는, 의미가 결정된 트리 vs 코드 생성용 CFG. ownership 연산은 트리 IR에서 이미 정해지고 MIR은 그것을 옮긴다 |
| `sema.Cstr` vs 옛 `bc_gen`의 `Cstr` | 기대 타입 제약 vs 레지스터 배치 제약(후자는 0.5.12까지) |
| `cte` vs `vm` | AST 인터프리터(컴파일 중) vs 바이트코드 인터프리터(실행 중). 의미가 어긋난 결함 계통(10장 D)의 원인 |
| `fmt.zig` vs `format.zig` | 오류 문구 포맷(`cy.fmt.v`) vs `cyber fmt` formatter |
| `cgen` vs `codegen` | FFI 접착 C 코드 생성 vs 바이트코드 생성의 드라이버. 트리 IR을 읽는 것은 `mir_lower`뿐이다 |
| `mir_bc` vs `bc_emit` | MIR을 걸으며 레지스터 · 프레임을 정하는 생성기 vs IR을 모르는 명령 방출기 |
| `inst` vs `instance` | VM instruction(약어) vs 템플릿 instance(풀어 씀) |
| `scope`(수식어) vs `scope \|s\|:`(블록) | borrow의 lifetime을 인자에 묶는 매개변수 · 반환 수식어(06장) vs structured concurrency 블록(07장). parser는 문장 머리의 `scope` 뒤가 `\|`일 때만 블록으로 본다 |
| `Dyn[T]` vs `dyn` | trait의 동적 dispatch 값 vs 0.3의 동적 타입(삭제) |
| `fiber`(0.3) vs `Fiber`(0.4.7 이후) | 0.3의 `coinit`/`coresume`/`coyield`와 `src/fiber.zig`(0.4.3에서 삭제) vs 지금의 stackful fiber(`FIBER_RESUME` 계열, `src/fiber_wait.zig`) |
| `host_const_eval` vs `host_builtin` | 같은 종류의 옛 이름과 새 이름이 공존(`src/sym.zig:908` TODO) |
| `s.start` vs `s.spawn` vs `spawn` | `scope` 블록 안의 fiber(같은 스레드) vs scope에 묶인 스레드(0.5.13, 블록이 합류를 기다린다) vs 묶이지 않은 스레드(`Future[T]`) |
| `persist_main` vs `single_run` | main의 지역 변수를 다음 eval로 넘긴다(세션) vs eval을 한 번만 하므로 main의 지역 변수 해제를 생략하고 종료 시 sweep한다(CLI). 둘 다 종료 시 순환 검사를 하지 않는다 |
