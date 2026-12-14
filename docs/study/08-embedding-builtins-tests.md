---
aliases: [임베딩/빌트인/테스트, libcyber 장, 08 embedding-builtins-tests]
tags:
  - study
  - cyber
  - embedding
  - libcyber
  - capability
  - stdlib
  - testing
  - lsp
---

# 08. 언어 바깥과 만나는 면: 임베딩 C API, 표준 라이브러리, 테스트 체계

> 기준: 커밋 `c2e4dbd0`(Release 0.5.10). 줄 번호는 모두 이 커밋 기준이다.
> 대상 소스: `src/include/cyber.h`, `src/lib.zig`, `src/capi.zig`, `src/compiler.zig`(로더 · resolver), `src/sema_resolve.zig` · `src/sema_expr.zig` · `src/sema_func.zig`(`#[bind]` · deny 검사),
> `src/bc_gen.zig` · `src/vm.c` · `src/vm.zig`(`CALL_HOST` · `CHK_ERR_SET`), `src/builtins/*`, `src/std/*`, `src/cli.zig`, `src/lsp/`, `build.zig`, `build.zig.zon`,
> `src/behavior_test.zig`, `src/test/setup.zig`, `src/test_runner.zig`, `src/lib_test/*`, `src/tools/verify.sh`, `.github/workflows/pr-build.yml`.
> 실행 확인: macOS aarch64 CLI · 라이브러리와 Linux aarch64(musl, 정적, docker `alpine`) CLI · 라이브러리. 둘 다 `c2e4dbd0`에서 ReleaseSafe로 빌드했다.
> 라이브러리는 `zig build lib -Doptimize=ReleaseSafe`(macOS)와 `-Dtarget=aarch64-linux-musl`(Linux)로 만들고, C 호스트는 `cc`와 `zig cc -target aarch64-linux-musl`로 링크했다.
> 본문에서 "실행 확인"은 두 플랫폼에서 돌린 것, "코드 판독"은 소스만 읽은 것이다.
> 선행: [05 VM 런타임](05-vm-runtime.md)(checkpoint · fuel), [06 ownership · borrow](06-memory-ownership.md)(인자 소유 규약), [07 코루틴과 동시성](07-coroutines-concurrency.md)(`CL_AWAIT`, timer).

## 1. 한줄 요약

Cyber는 Lua 계열의 "프로세스 안 인터프리터 + C API"로 임베딩되지만, 값이 타입이 정해진 8바이트 슬롯이라 Lua의 가상 스택 대신 "선언(`#[bind]`)이 정한 슬롯 배치를 호스트가 순서대로 읽는" 규약을 쓰고, 신뢰하지 않는 스크립트의 권한은 프로세스 격리가 아니라 컴파일 타임 거부(`deny_raw_ptrs` · `deny_spawn` · `deny_ffi`)와 resolver 허용 표로 줄이며, 표준 라이브러리는 같은 `#[bind]` 규약 위에 Cyber 소스로 쓰여 실행 파일에 내장되고 매 실행 소스에서 컴파일되되 0.5.10부터 닿은 함수 본문만 검사 · 생성한다. 건전성은 증명이 아니라 기대 출력 · 기대 오류 · 누수 0 불변식을 가진 1,250개 behavior 케이스와 할당 실패 퍼즈, 세 OS의 CI로 좁힌다.

## 2. 이 장이 다루는 설계 문제

임베딩 언어는 네 가지 경계를 설계해야 한다.

1. 값의 경계. 호스트와 스크립트가 값을 어떻게 주고받고, ownership은 누가 갖는가. Lua는 가상 스택에 동적 값을 push/pop하고 GC가 lifetime을 관리하며, 호스트가 오래 붙들 값은 registry에 넣는다. CPython C API는 `PyObject*`와 수동 참조 계수(new/borrowed reference 규약)를 쓴다. QuickJS는 `JSValue`와 `JS_FreeValue`, V8은 `HandleScope` 안의 `Local<T>`와 `Persistent<T>`다. 이들은 모두 게스트의 값이 동적 타입이다. 경계의 한쪽이라도 정적 타입이면 타입 정보가 경계 어디에 실리는가가 문제가 된다. 호스트만 정적인 경우에는 호스트 언어의 타입에서 변환 코드를 만든다(mlua의 `FromLua`/`IntoLua` trait, Rhai의 `register_fn`이 Rust 함수 서명에서 `Dynamic` 변환을 끌어내는 것. Lua와 Rhai 자체는 동적 타입이다). 게스트가 정적인 경우에는 양쪽이 공유하는 인터페이스 기술이 정본이 된다(Wasm component model의 WIT).
2. 오류와 대기의 경계. 스크립트의 실패(컴파일 오류, panic, 중단)를 호스트에 어떻게 알리고, 호스트의 느린 작업(사용자 승인, 네트워크)을 스크립트가 어떻게 기다리는가. Lua는 `lua_yield`/`lua_resume`으로 코루틴을 C 경계 밖으로 내보내지만 C 함수 안에서는 continuation 함수(`lua_yieldk`, 5.2)가 필요하다. JS 엔진은 promise job을 queue에 쌓고 그 queue를 비우는 시점을 호스트와 나눈다. QuickJS는 호스트가 `JS_ExecutePendingJob`을 부르고, V8은 microtask queue를 기본 정책(`MicrotasksPolicy::kAuto`)에서 script call depth가 0으로 돌아올 때 스스로 비우되 timer · I/O 같은 macrotask의 event loop는 embedder가 돌린다.
3. 권한의 경계. 신뢰하지 않는 코드가 할 수 있는 일을 무엇으로 제한하는가. 선택지는 (a) 프로세스 · 주소 공간 격리(Wasm 선형 메모리, V8 isolate를 별도 프로세스에), (b) 런타임 권한 검사(Deno의 `--allow-read` 등 flag), (c) capability 전달(WASI, object-capability), (d) 언어 표면 축소(Lua에서 `io` · `os` 라이브러리를 열지 않음)다.
4. 자원의 경계. 시간(fuel, interrupt), 스택, 메모리 상한과 할당 실패. Wasmtime은 fuel과 epoch interruption, `ResourceLimiter`를 둔다. Lua는 `lua_Alloc` 하나로 할당을 호스트에 넘기고, mlua는 그 위에 메모리 한도를 얹는다. V8은 `TerminateExecution`을 다른 스레드에서 부른다.

여기에 언어 쪽 문제가 둘 더 붙는다. 표준 라이브러리를 그 언어 자신으로 쓸 때(dogfooding) 매 실행 컴파일 비용을 어떻게 줄이는가(V8 startup snapshot, Lua의 precompiled chunk, Python의 `.pyc`), 그리고 증명 없는 언어 구현에서 건전성의 회귀를 무엇으로 막는가(golden test, differential testing, fuzzing, Rust의 ui/compile-fail 테스트).

## 3. 이론적 배경과 계보

임베딩 언어. Ousterhout의 Tcl("Tcl: An Embeddable Command Language", USENIX Winter 1990)은 응용 프로그램마다 따로 만들던 명령 언어를 라이브러리 하나로 묶자는 제안이었고, 호스트가 C 함수를 명령으로 등록하는 모양을 정했다. Ierusalimschy · de Figueiredo · Celes의 Lua("Lua: An Extensible Extension Language", Software: Practice and Experience 26(6), 1996)는 그것을 가상 스택 기반 C API로 다듬었고, "Passing a Language through the Eye of a Needle"(ACM Queue 9(5), 2011; CACM 54(7), 2011에 재수록)에서 C API가 GC 경계 · 오류(`longjmp`) · 코루틴과 맞물리는 방식을 정리했다. Cyber의 C API(`cyber.h`)는 이 계보에 있지만 가상 스택을 두지 않는다. 값이 정적 타입 슬롯이라 호스트 함수의 인자는 선언이 정한 순서와 크기로 프레임에 놓이고, 호스트는 그것을 `cl_thread_int` · `cl_thread_str` 등으로 차례로 읽는다(4.3절). lifetime은 GC가 아니라 컴파일러가 넣는 retain/release와 06장의 소유 규약이 정하고, 호스트가 그 규약을 지킨다.

capability. Dennis & Van Horn("Programming Semantics for Multiprogrammed Computations", CACM 9(3), 1966)은 capability라는 말을 들였다. computation마다 C-list(capability list)가 있고, 그 항목 하나가 객체를 가리키는 포인터와 그 객체에 허용된 동작의 표시를 함께 담는다. C-list는 supervisor만 고칠 수 있으므로 프로그램이 항목을 지어낼 수 없다. 뒤의 문헌이 이것을 "위조 불가능한 토큰"으로 요약한다. Miller의 박사 논문("Robust Composition", Johns Hopkins University, 2006)은 이것을 언어 수준의 object-capability 모델로 옮겨, 참조를 가진 것만 권한을 갖고 ambient authority(전역에서 누구나 닿는 권한)를 없애는 규칙으로 정리했다. 현대의 사례는 WASI다. preview 1은 호스트가 미리 열어 준 디렉터리의 file descriptor에서만 경로를 풀 수 있게 했고, WASI 0.2(2024-01, component model 위로 옮김)는 WIT의 import와 resource handle로 같은 것을 표현한다. 반대 방향의 사례는 Deno의 `--allow-read` 계열 flag다. 권한이 값이 아니라 프로세스(또는 권한을 줄여 띄운 Worker) 단위의 설정이고 런타임 op이 그것을 검사하므로, 그 안의 모든 코드에 ambient하다. Cyber는 이 가운데 capability를 고르지 않았다. 권한은 VM의 eval 설정 flag(`deny_*`)와 resolver가 거르는 모듈 이름 표로 정해지고, 스크립트 안에서 권한이 값으로 전달되지 않는다. 따라서 이 장은 Cyber의 장치를 "capability-based"나 "sandbox"라고 부르지 않는다. 같은 주소 공간에서 돌고, 컴파일 타임에 표면을 깎는 deny-list와 import allowlist의 혼합이다(4.5절).

FFI. 외부 함수 호출은 두 갈래다. libffi처럼 런타임에 호출 규약을 해석하는 방식과, 서명마다 접착 코드(trampoline)를 미리 또는 그때 컴파일하는 방식이다. Cyber는 후자를 TinyCC(`libtcc`)로 한다. `#[extern]` 선언을 모아 C 소스를 만들고 메모리에서 컴파일해 묶는다(`src/cgen.zig`의 FFI 쪽, `src/builtins/c.zig`). 0.4.19에 C 백엔드(`-tcc`, `-cc`)를 지울 때 이 부분만 남겼다(`docs/releases/0.4.19.md` "C 백엔드를 삭제했다").

표준 라이브러리 알고리즘. `regex`는 Thompson의 NFA 시뮬레이션("Regular Expression Search Algorithm", CACM 11(6), 1968)을 캡처 슬롯과 스레드 우선순위로 확장한 Pike VM이다. 이 이름은 Cox가 "Regular Expression Matching: the Virtual Machine Approach"(2009, 웹 문서)에서 Rob Pike의 구현에 붙여 쓴 것이다. 검색 한 번이 O(m · n)이고, 그 상한을 지키려고 backreference와 look-around를 받지 않는다(Cox의 글은 Pike VM에 backreference를 얹을 수는 있지만 같은 pc의 스레드를 합치는 가지치기가 깨져 상태 수가 지수로 는다고 적는다). `peg`는 Ford의 PEG("Parsing Expression Grammars: A Recognition-Based Syntactic Foundation", POPL 2004)를 Ierusalimschy의 LPeg parsing machine("A Text Pattern-Matching Tool Based on Parsing Expression Grammars", SP&E 39(3), 2009)으로 실행한다. 정렬은 안정 merge sort(0.5.3, `docs/decisions/project_merge_sort.md`), `Map`의 문자열 해시는 Wyhash다(`project_map_str_hash.md`).

테스트. golden(snapshot) 테스트는 기대 출력을 파일로 고정해 비교하는 관행이다. McKeeman("Differential Testing for Software", Digital Technical Journal 10(1), 1998)은 같은 명세의 구현 여럿을 같은 입력에 돌려 차이를 버그 후보로 삼는 방법을 정리했고, Miller · Fredriksen · So("An Empirical Study of the Reliability of UNIX Utilities", CACM 33(12), 1990)는 무작위 입력으로 유틸리티를 죽이는 fuzzing을 처음 체계적으로 보고했다. Yang · Chen · Eide · Regehr("Finding and Understanding Bugs in C Compilers", PLDI 2011, Csmith)는 이 둘을 결합해 컴파일러를 겨냥했다. Cyber는 golden 테스트(`--cytest: pass|error|panic`)를 주력으로 하고, 할당 실패 퍼즈와 `regex` · `peg` · `time`의 differential fuzz(Python · 기준 구현과 비교, `src/tools/*_fuzz_*`)를 보조로 두며, "케이스가 끝났을 때 살아 있는 객체 0, 새는 블록 0"이라는 불변식을 모든 케이스에 건다(4.11절).

진단. Czaplicki의 "Compiler Errors for Humans"(Elm 블로그, 2015)와 Rust RFC 1644("Default and expanded errors for rustc")는 오류 문구가 무엇이 틀렸는지만이 아니라 어떻게 고치는지를 말해야 한다는 전통을 만들었다. Cyber는 0.4.11 · 0.4.12에서 같은 정책을 들였고(4.5절의 deny 문구가 대안을 말하는 것), 그 독자가 사람만이 아니라 LLM이라는 점이 다르다(09장).

네 계보에서 Cyber가 고른 자리를 2절의 경계에 맞춰 놓으면 이렇다. 값의 경계에서는 Lua의 가상 스택과 동적 태그를 버리고 선언이 정한 슬롯 배치를 골랐다. 얻은 것은 변환 없는 경계이고 잃은 것은 경계의 타입 검사다(4.3절). 권한의 경계에서는 주소 공간 격리와 capability 전달을 버리고 컴파일 타임 표면 축소와 import allowlist를 골랐다. 구현이 작고 런타임 비용이 없는 대신 표면이 늘 때마다 표와 검사를 사람이 넓혀야 하고, 빠진 자리가 곧 구멍이다(4.5절의 `meta.load`). 표준 라이브러리에서는 snapshot과 바이트코드 캐시를 버리고 내장 소스와 지연 본문을 골라, 직렬화 형식 없이 시작 비용을 줄이되 "닿지 않은 본문은 검사하지 않는다"는 비단조성을 떠안았다(4.9절). 건전성에서는 증명 대신 golden 테스트와 누수 0 불변식을 골랐고, 그것이 닿지 않는 범위가 8절의 과제다. 4절은 이 순서로 구현을 따라간다.

## 4. Cyber의 메커니즘

### 4.1 전체 그림

```
 호스트 (C / Zig)                                  libcyber
 ───────────────                                  ────────────────────────────────────────────────────
 cl_vm_init / initx / init_mem ─────────────────▶ VM.init: Compiler, main Thread, 심볼 표   (src/lib.zig:25-84)
 cl_vm_set_resolver / loader / printer ─────────▶ 함수 포인터 저장
 cl_vm_set_fuel / stack_limit / memory_limit ──▶ Thread.c.fuel, 스택 상한, MemAccount 한도
 cl_vm_evalx(uri, src, CLEvalConfig, &res) ─────▶ VM.eval
                                                    ├ resolver("core", curUri=main)          (src/compiler.zig:946)
                                                    ├ loader(mod, uri) -> 소스 + cl_mod_add_func 표
                                                    ├ parse → sema(deny 검사 · #[bind] 연결) → IR → bc_gen
                                                    └ execBytecode (src/vm.c)
 CLRet host_fn(CLThread*) ◀──────────────────────── CALL_HOST                                (src/vm.c:1008)
 CL_AWAIT ◀─────────────────────────────────────── 미완료 Future를 root가 await               (07장)
 cl_vm_resume / abandon / next_timer ───────────▶ 멈춘 eval 이어 가기
 cl_vm_compile_error / compile_report ◀──────────── 구조화된 컴파일 오류(오류 복구 시 여러 개)
 cl_vm_interrupt (아무 스레드) ─────────────────▶ *t->c.interrupt = 1 → 다음 CHECKPOINT
```

공개 표면은 `cyber.h`의 함수 선언 154개다(`rg`로 센 값, 0.4.2 장이 센 113개에서 늘었다). 결과 코드는 일곱 가지다: `CL_SUCCESS`, `CL_AWAIT`, `CL_ERROR_COMPILE`, `CL_ERROR_PANIC`, `CL_ERROR_UNKNOWN`, `CL_ERROR_INTERRUPT`, `CL_ERROR_SUSPENDED`(`src/include/cyber.h:41-52`). Zig 쪽 오류를 이 코드로 바꾸는 표는 `src/lib.zig:299-311`의 `evalResultCode` 하나다.

```zig
// src/lib.zig:327-336
export fn cl_vm_evalx(vm: *cy.VM, uri: C.Bytes, src: C.Bytes, config: C.EvalConfig, out: *C.EvalResult) C.ResultCode {
    var res = C.Success;
    out.* = vm.eval(C.from_bytes(uri), C.from_bytes(src), config) catch |err| b: {
        res = evalResultCode(err);
        break :b undefined;
    };
    vm.last_res = res;
    return res;
}
```

`src/capi.zig`는 C 쪽이 아니라 Zig 쪽 얇은 래퍼다. `@cImport`한 `cyber.h`(`cyber_c`)의 타입을 Zig 이름으로 다시 내보내고(`C.EvalConfig`, `C.BindFunc`), CLI · LSP · 테스트 하네스가 C API를 Zig에서 부를 때 쓴다(`src/capi.zig:1-40`). 즉 Cyber 자신의 도구들이 C ABI의 첫 사용자다(4.10절). Zig 쪽에 미러 구조체가 없으므로 헤더의 구조체 배치가 곧 ABI다. `CLEvalConfig` 끝에 `deny_spawn`(0.4.11), `deny_ffi`(0.4.23)가 붙을 때마다 릴리스 노트는 "호스트는 다시 컴파일해야 한다"고 적었다. 1.0 전이라 깨지는 변경을 허용하는 정책이고, 버전 필드나 크기 필드로 구조체를 확장 가능하게 만드는 Win32 · Vulkan식 장치(`cbSize`, `sType`/`pNext`)는 없다.

### 4.2 VM 수명과 세션

생성은 세 갈래다. `cl_vm_init`(malloc), `cl_vm_initx(CLAllocator)`(Zig `std.mem.Allocator` 배치), `cl_vm_init_mem(CLMemFuncs)`(C 호스트의 `alloc(ctx, size, align)` · `free(ctx, ptr, size, align)`, `src/include/cyber.h:353`). `free`가 할당 때의 크기와 정렬을 돌려받는 것은 Zig 할당자 인터페이스가 이미 그 둘을 쥐고 있어 비용이 없기 때문이고, 호스트는 블록 머리에 크기를 적지 않고 크기별 풀을 만들 수 있다(`docs/decisions/project_c_mem_funcs.md` 결정 2). `realloc`은 두지 않았다. 세 함수 모두 할당 실패에 `NULL`을 돌려주고 그때까지 받은 블록을 모두 돌려준다(0.4.23, `project_capi_alloc_failure.md`). Lua의 `lua_newstate`가 메모리 부족에 `NULL`을 돌려주는 것과 같은 선택이다(5.2 매뉴얼). 결정 문서는 QuickJS의 `JS_NewRuntime`과 wasmtime C API의 생성 함수도 같다고 적었으나 이 장에서는 그 둘의 원문을 확인하지 못했다.

같은 VM에서 eval을 반복하면 core와 이미 올라온 모듈 chunk는 재사용되고 main chunk만 새로 만든다. 상태 보존의 단위는 `CLEvalConfig.persist_main`이다. 켜면 main의 지역 변수 · 함수 · `use`가 다음 eval로 넘어간다. 0.5.10 헤더가 적은 세션 규칙은 다음과 같고, 6절의 `host_policy` 실험이 이를 실행으로 보인다.

| 사건 | 지역 변수 | 선언 · `use` | 근거 |
|---|---|---|---|
| 뒤 eval의 컴파일 오류 | 유지 | 유지 | `cyber.h:437-444` `cl_vm_reset_pending` 주석, 0.4.11 F-131 |
| panic · interrupt · `cl_vm_abandon` | 버림 | 유지 | `docs/docs.md` "Session reset." |
| VM의 첫 컴파일 실패, 컴파일러 안의 할당 실패 | 버림 | 버림(reset 대기) | `cl_vm_reset_pending`이 true |
| `cl_vm_compile` | 버림 | 버림(먼저 reset) | `cyber.h` `cl_vm_compile` 주석 |
| `cl_vm_validate` | 보임, 남기지 않음 | 보임, 남기지 않음 | `project_vm_validate.md`(0.4.4, F-05) |

`cl_vm_reset_pending`(0.4.11)은 "지금 세션이 날아갔는가"를 호스트가 물을 수 있게 한 것이다. 이것이 없으면 호스트는 LLM에게 "앞 턴의 변수가 사라졌다"고 알릴 수 없었다. panic이 지역 변수를 버리는 것은 설계 결정이다. panic은 힙을 통째로 쓸어 내므로(05장, `freeHeapPages`) 그 힙을 가리키던 지역 슬롯을 살릴 수 없다. 호스트 쪽 자원은 그 sweep에서 `@deinit`이 불리지 않으므로 `cl_vm_add_cleanup`(0.4.21)으로 따로 등록한다(4.7절).

결과 값은 `fn main() -> T`의 반환, 또는 `persist_main` eval의 마지막 맨 표현식이다(`cyber.h:446-458`). 값은 VM이 소유하고 다음 eval · reset · deinit · `cl_vm_release_result`까지 유효하다(0.4.9). 0.4.2 장이 "마지막 표현식은 값이 아니다"라고 적은 문제(F-52)는 0.4.x에서 두 경로로 정리됐다.

### 4.3 호스트 함수: `#[bind]`에서 `CALL_HOST`까지

경로는 0.4.2와 같은 골격이고, 세 곳이 바뀌었다(인자 읽기 순서, 오류 집합 검사, 할당 실패 표시).

```
 loader 콜백                                 모듈 소스
 cl_mod_add_func(mod, "check", fn)          #[bind] fn check(name str) -> Err
   → chunk.host_funcs["check"]                 │ sema: resolveHostBindFunc (src/sema_resolve.zig:853)
                                               │   이름 = #[bind='..'] 문자열 또는 writeFuncName의 한정 이름
                                               │   host_funcs에 없으면 fallback_bind_func, 그것도 없으면
                                               │   'Host func `check` failed to load.'
                                               ▼
                                            func.type = .hostFunc
                                               │ bc_emit.pushCall (src/bc_gen.zig:3995-4005)
                                               ▼
                                            .call_host base, <함수 포인터 u48 즉시값>
                                            .chk_err_set ret, ...     ← 반환 타입이 닫힌 error set일 때만 (bc_gen.zig:1757-1759)
 ─────────────────────────────────────────────────────────────────────────────────────────
 실행: CASE(CALL_HOST) (src/vm.c:1008-1054)
   fp = stack + base; stack[base..base+2] = {hostcallinfo, pc, stack}
   fp_end = stack + base + 4          ← 매개변수 읽기의 시작
   res = fn(t)
   host_alloc_failed면 res = zHostCallResult(t, res)   ← 값 생성 실패를 panic으로 (0.4.23)
   RET_AWAIT / RET_FIBER_AWAIT / 0이 아니면 RES_PANIC
```

```zig
// src/sema_resolve.zig:853-869
pub fn resolveHostBindFunc(c: *cy.Chunk, func: *cy.Func, host_attr: *ast.Attribute) !C.BindFunc {
    const src_c = c.compiler.chunks.items[func.src()];
    const host_name = try host_attr.getString();
    ...
    return src_c.host_funcs.get(bind_name) orelse {
        return src_c.fallback_bind_func orelse {
            return c.reportErrorFmt("Host func `{}` failed to load.", &.{v(bind_name)}, @ptrCast(func.decl));
        };
    };
}
```

설계상 읽을 점.

- 호스트 함수 표는 선언된 chunk의 것이다(`func.src()`). main chunk는 loader를 거치지 않으므로 표가 비어 있고, 스크립트가 `#[bind] fn foo()`를 써도 호스트 함수에 닿지 않는다. 표가 모듈 단위라는 점이 이 언어의 FFI 권한 경계 가운데 유일하게 구조적인 것이다.
- 함수 포인터가 바이트코드 즉시값으로 박힌다(`setOpArgU48`). 바이트코드는 같은 프로세스 안에서만 의미가 있고, 직렬화 · 스냅샷은 이 점 하나로도 relocation 표를 요구한다(4.9절, 8절).
- 매개변수 읽기 순서. 0.4.2까지는 `cl_thread_ret`이 `fp_end`를 초기화했으므로 호스트가 반드시 그것부터 불러야 했다. 0.4.11(F-133)에서 `CALL_HOST`가 직접 `fp_end = stack + base + 4`를 놓게 됐고(`src/vm.c:1024`), 0.4.11의 F-137이 함수 값 · trait · union 경로를 같은 규칙으로 맞췄다. 지금 규칙은 "`cl_thread_ret`은 매개변수 앞이나 뒤 어디서나, 사이에서는 안 된다(그러면 읽기가 처음으로 돌아간다)"다(`cyber.h:1003-1008`, `src/thread.zig:1002-1014`). `host_bind.c`의 `close_`가 매개변수를 먼저 읽고 `cl_thread_ret(t, 0)`을 뒤에 부른다.
- 타입 검사가 없다. 호스트가 선언과 다른 접근자를 쓰면 다른 매개변수의 바이트를 읽는다. 헤더가 이를 명시한다. Wasm component model이 WIT로 경계 타입을 기계 검사하는 것과 대조된다. Cyber의 경계 타입 정보는 소스 문자열(`#[bind]` 선언)에 있고, 그 문자열과 C 코드의 일치는 사람 책임이다.

소유 규약은 06장의 `ownOrManageArg`(`src/sema_func.zig:1458-1474`) 하나로 정해진다. object 계열(`^T`)은 호출자가 관리하고 그 밖(`str`, `[]T`, 관리 필드가 있는 struct)은 복사본을 피호출자가 소유한다. 호스트 함수도 피호출자이므로 값으로 받은 `str`은 `cl_str_deinit`, `[]T`는 `cl_slice_deinit`로 놓는다. borrow만 하려면 선언을 `[&]T`(span)로 한다. CPython C API에서는 함수마다 문서가 인자와 반환을 borrowed reference · new(strong) reference · stolen reference 가운데 하나로 정하고 호스트가 그 문서를 따른다. Cyber는 같은 구분을 `#[bind]` 선언의 매개변수 타입이 정한다. 정본이 문서에서 선언으로 옮겨 갔을 뿐 C 쪽을 검사하는 것은 없으므로, 잘못 쓰면 누수(놓지 않음) 또는 이중 해제(borrow한 것을 놓음)가 되는 구조는 같다.

오류 집합의 경계 검사(0.5.7). Cyber의 typed error set은 런타임 표현이 그냥 `error` 값이다(02장). 컴파일러는 닫힌 집합 `E`에 대한 `switch`가 `else` 없이 모든 이름을 다루면 통과시킨다. 그런데 호스트 C 코드는 집합을 모른다. 그래서 반환 타입이 `E` 또는 `E!T`인 `#[bind]` 함수의 직접 호출 뒤에 `chk_err_set` 명령이 붙는다.

```zig
// src/bc_gen.zig:1764-1775
/// A `#[bind]` function that returns an error set (`-> E`) or a result with one (`-> E!T`): the compiler trusts
/// the names of the set (`switch` without `else`), which the host code may not keep to. `chk_err_set` checks the
/// error after the call and panics for a name outside the set. A success only compares the tag.
fn push_chk_err_set(c: *Chunk, ret: Reg, func: *cy.Func, node: *ast.Node) !void {
```

`vm.c:2005-2017`의 `CHK_ERR_SET`은 `-> E!T`에서는 결과의 tag가 오류(0)일 때만, `-> E`에서는 언제나 `zCheckErrSet`(`src/vm.zig:1517-1527`)을 부른다. `E!T`의 성공 경로 비용은 비교 하나다. 결과를 버리는 호출에는 붙지 않는다(`inst.ret.type != .discard`).

이 검사의 계보는 타입 없는 쪽에서 온 값을 정적 타입 쪽 경계에서 런타임 검사로 지키는 연구들이다. Findler · Felleisen("Contracts for Higher-Order Functions", ICFP 2002)은 함수 값의 contract는 그 자리에서 검사할 수 없으므로 함수를 검사하는 wrapper로 감싸야 한다는 것을 보였고, Siek · Taha("Gradual Typing for Functional Languages", Scheme and Functional Programming Workshop 2006)는 한 언어 안에서 dynamic 타입 `?`와 정적 타입이 만나는 자리에 컴파일러가 cast를 넣는 체계를 정식화했다. Cyber의 경우는 `?` 타입이 있는 gradual typing이 아니다. 타입 없는 외부 구성 요소(C 호스트)가 준 값을 선언된 타입에 맞춰 보는 경계 contract 쪽이고, 검사하는 것도 타입 전체가 아니라 error set의 소속 하나다. 그리고 검사는 직접 호출에만 있다. 함수 값 · trait를 거친 호출에는 `chk_err_set`이 생성되지 않는다(`src/bc_gen.zig:1757`의 조건이 `expr.func.type == .hostFunc`인 직접 호출 경로뿐). Findler · Felleisen이 다룬 higher-order 경우, 곧 값이 된 함수가 경계 검사를 벗어나는 경우가 그대로 구멍으로 남은 것이다. `docs/docs.md`("`#[bind]` hooks.")는 "A call through a function value or a trait is not checked, so the host must give only names of the set."라고 적는다. 6절 실험 E6이 그 구멍의 결과를 보인다: 집합 밖 이름이 `else` 없는 `switch`에 닿으면 Zig 안전 검사 'integer does not fit in destination type'으로 호스트 프로세스가 abort한다(macOS · Linux 같음). 이 abort가 일어나는 Zig 코드의 위치는 확인하지 못했다.

### 4.4 모듈 로더와 허용 표

모듈은 두 콜백으로 들어온다. resolver(`CLResolverFn`)는 `use`마다 불리고 가져오는 쪽 `curUri`와 지정자 `uri`를 받아 해석된 uri를 돌려준다. loader(`CLModuleLoaderFn`)는 해석된 uri의 모듈이 처음 올라올 때 한 번 불려 소스와 호스트 함수 표를 채운다. 라이브러리 기본 loader는 15개 모듈을 안다.

```zig
// src/compiler.zig:2419-2455 (발췌)
const mods = std.StaticStringMap(ModuleEntry).initComptime(.{
    .{"core", ...}, .{"meta", ...}, .{"math", ...}, .{"cy", ...}, .{"c", ...}, .{"io", ...}, .{"test", ...},
    .{"time", ...}, .{"json", ...}, .{"peg", ...}, .{"regex", ...}, .{"toon", ...}, .{"path", ...},
    .{"random", ...}, .{"retry", ...},
});

pub fn default_loader(vm_: ?*C.VM, mod_: ?*C.Sym, spec: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
    const name = C.from_bytes(spec);
    if (mods.get(name)) |entry| {
        C.mod_lazy_bodies(mod_.?);
        res[0] = .{ .src = entry.bind(vm_.?, mod_.?), .manage_src = false };
        return true;
    } else {
        return false;
    }
}
```

CLI는 여기에 `libc`, `os`, `net`, `http`, `cli`와 플랫폼 모듈(`os.macos.cy`, `os.linux.cy`, `windows/*.cy`)을 더한다(`src/cli.zig:50-93`). 즉 파일 · 프로세스 · 네트워크는 라이브러리 기본 loader에 없다. 라이브러리 호스트가 이것을 주려면 자기 loader로 `os`를 싣고 그 결과를 스스로 책임진다.

허용 표를 loader가 아니라 resolver로 만드는 이유는 `docs/decisions/project_embedding_module_allowlist.md`(0.4.13 · 0.4.14)가 적었다. loader는 모듈당 한 번, 이름만 받으므로 "누가 가져오는가"를 모른다. `core`가 `use meta`를 하므로 `meta`는 스크립트보다 먼저 올라오고, `math`가 `use c`를 하므로 이름으로 `c`를 막으면 `use math`가 깨진다. resolver는 `curUri`를 받으므로 "`curUri`가 `main`인 `use`만 표와 맞춘다"가 가능하다. 0.4.14는 컴파일러 자신의 내부 조회(`@initBindLib`의 `c`, `meta`)가 resolver를 부르지 않게 바꿔 이 규칙을 깨끗하게 만들었다.

한 가지 주의가 남는다. main chunk의 암묵적 `core` 가져오기는 resolver를 `curUri = main`으로 부른다(`src/compiler.zig:946`, `resolveModuleUriFrom(mainChunk, &buf, "core", null)`). 그래서 허용 표에 `core`가 없으면 모든 eval이 'Module `core` is not on the allowlist ...'로 실패하고, VM의 첫 컴파일 실패이므로 reset 대기가 된다(6절 실험 E4의 첫 시도, 실행 확인). lib 테스트(`src/lib_test/session.zig:960`)는 `core`를 허용하지만 `docs/docs.md` "Allowing modules."의 예제와 설명은 이것을 말하지 않는다(9절 보고 대상).

resolver가 거부한 `use`의 컴파일 오류에는 위치가 없다(`has_loc = 0`, 실행 확인). `use`를 해석하는 `src/sema_resolve.zig:258`이 오류 위치로 `node.spec`(문자열 지정자 노드)을 넘기는데, `use os`처럼 이름 하나로 쓴 꼴에서는 그것이 null이기 때문으로 읽힌다(코드 판독. 문자열 지정자 꼴에서 위치가 붙는지는 실행하지 않았다). `src/chunk.zig:636`의 `get_chunk_by_uri`와 `src/compiler.zig:946`의 암묵적 `core`도 노드 없이 `resolveModuleUriFrom`을 부른다. LSP와 LLM 피드백이 줄을 가리키지 못한다.

### 4.5 권한: 세 개의 deny와 허용 표

0.4.4 ~ 0.4.23에 걸쳐 세 옵션이 생겼다. 모두 `CLEvalConfig` · `CLCompileConfig`의 bool이고 기본은 false, CLI는 켜지 않는다(CLI는 의도적으로 열려 있다).

| 옵션 | 막는 것 | 검사 위치 | 면제 판정 | 근거 |
|---|---|---|---|---|
| `deny_raw_ptrs`(0.4.4, F-06) | 결과 타입이 `Ptr[T]` · `PtrSpan[T]` · 그 option인 모든 식 | `sema_expr.check_raw_ptr` (`src/sema_expr.zig:864-885`) | 노드의 chunk uri가 `is_std_module_uri` (`src/compiler.zig:2439`) | `project_deny_raw_ptrs.md` |
| `deny_spawn`(0.4.11) | `spawn` 호출 | `src/sema_func.zig:970`, 런타임 백스톱 `src/builtins/core.zig:1981` | `c.is_builtin`, `isBuiltinModuleNode` | 0.4.11 릴리스 노트 |
| `deny_ffi`(0.4.23) | `#[extern]` 함수 · 전역 · 함수 타입, `use c`(별칭 포함), `cy.VM` 생성(런타임 panic) | `src/sema_resolve.zig:259`(`use c`), `:714`(함수), `:943-960`(전역), `src/sema_type.zig:1480`(함수 타입), `src/builtins/cy.zig:81` | `isBuiltinModuleNode` (`src/sema_expr.zig:4001`) | `project_deny_ffi.md` |

메커니즘의 공통점은 "값이 생기는 자리를 막는다"이다. `deny_raw_ptrs`는 역참조 · 인덱스 · 캐스트를 하나씩 막는 대신 `semaExpr`가 낸 결과 타입을 본다. 그래서 타입 이름을 쓰지 않고 추론으로 얻는 `alloc(int)`, `StaticMap.get`의 `?Ptr[V]`도 걸린다. `deny_ffi`는 extern 선언 자체를 막아 builtin 모듈 밖에서 extern 함수가 생기지 않게 한다. 이것은 Rust의 `unsafe` 경계를 "crate 단위 flag"로 근사한 것과 비슷하다(`#![forbid(unsafe_code)]`가 crate의 표면에서 unsafe 블록을 없애고 의존성은 신뢰하는 것처럼, Cyber는 builtin 모듈만 신뢰한다).

면제 판정이 두 가지라는 점이 연구 과제다. `deny_raw_ptrs`는 chunk의 uri 이름이 기본 loader 표에 있는가(`is_std_module_uri`)를 보고, `deny_spawn` · `deny_ffi` · intrinsic 사용 금지는 bind 함수가 `markBuiltinModule`(`src/builtins/core.zig:284-288`)로 켠 `is_builtin` flag를 본다. 둘은 같은 집합이 아니다. `retry`는 표에 있지만 bind 함수가 `markBuiltinModule`을 부르지 않는다(`src/std/retry.zig:6-8`). 그래서 `retry`는 `deny_raw_ptrs`에서는 면제, `deny_ffi`에서는 사용자 chunk다. 지금은 `retry.cy`에 `Ptr` · `spawn` · `extern`이 없어 차이가 드러나지 않는다(코드 판독). 반대로 uri 이름으로 판정하는 쪽은, 호스트 loader가 자기 모듈을 표의 이름(예: `json`)으로 해석해 주면 그 모듈이 면제된다는 뜻이다. 이름 기반 신뢰는 capability가 아니라 ambient authority의 한 형태다.

`docs/docs.md` "Denying raw pointers."가 나열한 표준 모듈 목록에는 `retry`가 빠져 있다(`is_std_module_uri`에는 있다). "Denying C FFI."의 목록에서 `retry`가 빠진 것은 코드와 맞는다.

세 옵션과 허용 표를 다 켜도 닫히지 않는 길이 남는다.

- `meta.load(path)`. 0.5.10에서 이 함수는 호출된다. 컴파일 타임에 main 소스의 디렉터리를 기준으로 파일을 읽고, 절대 경로를 막지 않는다(`src/builtins/meta.zig:577-593`, `meta.cy:94-96`의 "TODO: This should restrict loading files above the project root."). 라이브러리에서 main uri가 `main`처럼 디렉터리 없는 이름이면 'Cannot determine root path.'로 실패하지만, 호스트가 `/tmp/turn.cy`처럼 경로꼴 uri로 eval하면 세 deny를 모두 켠 상태에서 `/etc/hosts`를 읽었다(6절 실험 E7, macOS · Linux 실행 확인). `project_embedding_module_allowlist.md`는 "0.4.13에서는 인자 `str`이 컴파일 시점 값이 될 수 없어 어떤 꼴로도 부를 수 없었다"고 적고 있어 이 기록은 낡았다. 어느 커밋에서 호출 가능해졌는지는 확인하지 못했다. 방어는 docs.md가 권하는 대로 resolver에서 `meta`를 막는 것이다.
- `#[bind]` 함수 값 경로의 오류 집합(4.3절).
- 같은 주소 공간. deny 옵션은 스크립트가 표준 라이브러리의 버그(예: 런타임 안쪽의 `catch fatal()`, `project_capi_alloc_failure.md` "남은 것")를 밟아 호스트를 죽이는 것을 막지 못한다. Wasmtime의 선형 메모리처럼 하드웨어 경계를 쓰지 않는 이상, 안전은 언어 검사와 런타임 구현의 정확성에 그대로 기대고 있다.

### 4.6 컴파일 오류의 구조화와 오류 복구

0.4.5(F-52)가 요약 문자열에서 ANSI 색을 빼고(`cl_vm_set_error_color`로 켬) `CLCompileError {kind, msg, uri, has_loc, line, col, len}`(`cl_vm_compile_error`)을 더했다. 0.4.10이 LSP를 위해 `cl_vm_set_error_recovery`와 `CLReport`(범위, 바이트 오프셋, note 사슬) · `cl_vm_compile_report_count/report/report_note`를 더했고, 0.5.7이 `CLReport`에 quick fix(`fix_pos` · `fix_end_pos` · `fix_text` · `fix_title`)를 붙였다. 0.4.2 장이 "오류 복구 없음(F-78)"이라 적은 것은 0.4.10 ~ 0.4.16에 걸쳐 바뀌었다. 기본은 여전히 꺼져 있어 CLI와 기본 임베딩은 첫 오류에서 멈추고, 켜면 본문을 실패한 문장 없이 다시 검사한다(본문당 최대 10번, 선언 오류는 건너뛰고 다음 선언, `cyber.h:732-743`).

이 설계는 rustc나 Roslyn의 "오류 노드를 만들고 계속 가는" 복구와 다르다. Cyber의 sema는 첫 오류에서 Zig 오류(`error.CompileError`)로 빠져나오고, 복구 모드는 "그 문장을 빼고 본문을 처음부터 다시 검사"하는 재시도다. 문장 단위 재실행이라 구현이 작고, 대가는 본문 길이 × 오류 수의 재검사 비용과 "지역을 선언하지 못한 문장은 블록을 끝낸다"는 규칙(그 뒤 사용이 연쇄 오류가 되지 않게)이다. 실험 E4의 `recovery`가 세 오류를 한 번에 받는다.

### 4.7 자원 한도, 중단, 정리

| 장치 | API | 메커니즘 | 근거 |
|---|---|---|---|
| fuel | `cl_vm_set_fuel` | `CHECKPOINT()`(루프 back edge · 호출)마다 `--t->c.fuel < 0`이면 `RES_INTERRUPT` (`src/vm.c:393-398`) | 0.4.2 이전부터, 05장 |
| interrupt | `cl_vm_interrupt`(아무 스레드) | 같은 매크로가 `*(volatile u8*)t->c.interrupt`를 본다 | `project_vm_interrupt.md` |
| 호스트 함수 안의 중단 | `cl_thread_interrupted`(0.4.21) | 오래 막히는 호스트 함수가 flag를 보고 일찍 돌아온다. 결과는 버려진다 | `cyber.h:963-967` |
| stack | `cl_vm_set_stack_limit`(0.4.4) | 넘치면 'Stack overflow. The stack limit is N bytes.' panic | `project_stack_limit.md` |
| memory | `cl_vm_set_memory_limit`(0.4.5) | `MemAccount`가 VM의 모든 할당을 세고, 힙 · 스택이 자랄 때만 거부해 `panic: OutOfMemory` | `project_memory_limit.md` |
| 할당 실패 | 호스트 할당자가 `NULL` | 컴파일러 안이면 `CL_ERROR_COMPILE` + reset 대기, 스크립트면 panic, 뒷정리면 `CL_ERROR_UNKNOWN` | `project_compile_alloc_failure.md` |
| 호스트 자원 정리 | `cl_vm_add_cleanup`(0.4.21) | panic · interrupt의 힙 sweep와 VM deinit 때 한 번 실행 | `cyber.h:968-978` |

fuel과 interrupt가 같은 검사점을 쓰는 것은 Wasmtime의 fuel/epoch과 같은 구조이고, Rhai의 `set_max_operations`(연산 수 상한)와 같은 결정성을 준다(같은 스크립트는 같은 지점에서 멈춘다). 표준 라이브러리 쪽 긴 루프(Zig로 쓴 `regex` · `peg` 매칭)는 일정 단계마다 interrupt flag를 보고 "결과 없음"이 아닌 별도 코드(-1, -4)로 돌아와 Cyber 쪽 루프의 checkpoint에 맡긴다(`project_std_regex.md` "구현", `project_std_peg.md` "구현"). 중단이 실패한 검색으로 보이지 않게 하는 장치다.

메모리 한도가 "컴파일러와 호스트 함수의 할당은 세되 거부하지 않는다"는 것은 의도된 비대칭이다. 컴파일러를 임의 지점에서 멈추면 세션이 reset되므로(4.2절 표), 한도는 스크립트가 힙 · 스택을 키우는 자리에서만 건다. 호스트는 "스크립트에 N바이트"를 `cl_vm_memory_used(vm) + N`으로 준다.

`cl_vm_add_cleanup`은 RAII의 소멸자가 panic sweep에서 불리지 않는 문제를 호스트 쪽 표로 보완한다. Cyber의 panic은 C++ 예외나 Rust의 기본 panic(소멸자 실행), Go의 panic(defer 실행)처럼 unwind하지 않고 스레드 힙을 통째로 sweep한다(05장 3.6절). 가까운 선례는 Erlang process의 종료다. process가 죽으면 그 heap은 객체별 정리 없이 한 번에 버려지고, 바깥 자원(port)은 process에 묶인 소유 관계로 닫힌다. Cyber에는 그 묶음이 없어서 호스트 자원(열린 파일, 자식 프로세스)이 샜고, `cl_vm_add_cleanup`의 표가 그 역할을 한다. 0.4.21은 `os.File` · 디렉터리 · `os.cmd` 프로세스에 이 정리를 붙였다(F-209 · F-210).

### 4.8 호스트 대기: `CL_AWAIT`와 timer

메커니즘은 07장에 있다. 임베딩 쪽에서 볼 것만 적는다. 호스트 함수는 `cl_future_new(t, Future[T] 타입, tag)`로 미완료 future를 돌려주고, root 문맥이 그것을 await하면 eval이 `CL_AWAIT`로 반환한다(0.4.8). 호스트는 `cl_vm_pending_futures`로 기다리는 future들을 받고 `cl_future_tag`로 요청을 찾는다. 포인터를 비교하지 않는 것은 스크립트가 버린 future의 주소가 다음 future에 재사용될 수 있기 때문이다(`cyber.h:493-515`). 0.5.10은 timer를 VM 안으로 옮겼다. timer만 기다리는 eval은 `CL_AWAIT`로 나오지 않고 VM 안에서 잔다(100 ms마다 interrupt를 본다). 호스트 future와 timer를 함께 기다리면 `CL_AWAIT`로 나오고, 호스트는 `cl_vm_next_timer`(`src/lib.zig:449-455`)가 준 시각까지는 resume해야 자는 fiber가 이어 간다. 테스트 하네스(`src/test/setup.zig:293-299`)와 CLI(`src/main.zig` `resumeAtTimers`)가 같은 루프를 쓴다.

이것은 Lua의 `lua_yield`를 C 경계 밖으로 꺼내는 방식과 같은 방향이지만 단위가 다르다. Lua는 코루틴 하나를 yield하고, Cyber는 eval 전체(root 문맥과 그 아래 fiber들)를 멈춘다. 그래서 호스트에는 "이벤트 루프를 돌리는 쪽이 누구인가"라는 질문이 남는다. 지금 답은 "VM이 timer와 준비 큐를, 호스트가 자기 future를 돌린다"이고, QuickJS처럼 호스트가 `JS_ExecutePendingJob`으로 job queue를 비우는 모델과 반대이고, timer와 I/O의 event loop를 embedder에 두는 V8과도 반대다.

### 4.9 표준 라이브러리: 같은 `#[bind]` 규약, 내장 소스, 지연 본문

core와 표준 모듈은 사용자 모듈과 같은 길로 들어온다. 각 모듈의 bind 함수가 `cl_mod_add_func`로 호스트 함수 표를 채우고 `@embedFile`한 Cyber 소스를 돌려준다. core는 `src/builtins/core.cy`(6,752줄)와 `src/builtins/core.zig`(3,330줄, 호스트 함수 표 `funcs` 154항목 `:84-276`, 타입 표 `types` 38항목 `:41-82`)다. 래퍼가 `CLBindFunc.kind`에 대응한다: `cFunc`(38), `zErrFunc`(78, Zig 오류를 `@errorName` panic으로), `zErrFunc2`(1), `zErrConstEvalFunc`(13, 컴파일 타임 평가), `zErrBuiltinFunc`(23, sema가 IR을 직접 만드는 훅), `zDeclFunc`(2)(`rg` 집계). C 호스트는 `CL_BIND_FUNC_VM`만 만들 수 있다. 나머지 세 kind는 `CLUnit*` · `CLNode*` 같은 컴파일러 내부 타입을 받아 C 쪽에 그것을 다룰 API가 없다.

Cyber 소스와 Zig의 나눔은 성능 측정으로 정한다. 표준 모듈의 소스 · 바인딩 크기(줄, `wc -l`):

| 모듈 | Cyber | Zig | `#[bind]` 수 | 나눔 |
|---|---|---|---|---|
| `json` · `toon` · `path` | 1,264 · 1,091 · 107 | 13 · 13 · 13(bind만) | 0 | 순수 Cyber |
| `retry` | 234 | 12(bind만, `markBuiltinModule` 없음) | 0 | 순수 Cyber(0.5.10) |
| `regex` | 1,444 | 664 + `regex_unicode.zig` | 5 | 파서 · 컴파일러는 Cyber, PikeVM 루프와 UCD 표는 Zig |
| `peg` | 1,541 | 640 | 2 | 파서 · 검사 · 코드 생성은 Cyber, parsing machine은 Zig |
| `time` | 2,450 | 248 | 8 | 달력 · 서식은 Cyber, 시계 · tz 파일은 Zig |
| `random` | 208 | 240 | 15 | 생성기는 Zig |
| `math` | 1,189 | 338 | 40 | |
| `os` | 2,050 + 플랫폼 | 1,394 | 10 | 상당 부분을 `libc` extern으로(CLI 전용) |
| `net` | 741 | 없음 | 0 | POSIX `libc` · Windows `ws2_32` 위의 Cyber(0.5.9) |

`regex`의 결정 기록은 "PikeVM 단계를 VM에서 돌리면 1 MB · 스레드 4개에 약 160 ms"라는 측정으로 매칭 루프를 Zig로 내렸다(`project_std_regex.md` 결정 3). 원칙은 "파싱 · 검사 · 코드 생성처럼 입력이 작은 쪽은 Cyber, 입력 크기에 비례하는 바이트 루프는 Zig"이고, 프로그램은 `[]int` 하나로 경계를 넘긴다(값 하나라 소유 규약이 단순하다). CPython의 `re`가 같은 나눔이다. 패턴 파서와 컴파일러(`sre_parse` · `sre_compile`, 3.11부터 `re._parser` · `re._compiler`)는 Python이고 매칭 엔진 `_sre`는 C다.

새 표준 모듈은 Rust · Zig · Nim · Python의 해당 라이브러리를 1차 자료로 비교한 뒤 설계한다는 프로젝트 규칙이 있다. 기록은 `docs/decisions/project_std_*.md`(regex · peg · time · random · path · json_toon · stdin)와 `project_net.md` · `project_os_cmd.md`의 "비교" 절이다. 예를 들어 `regex`는 Rust `regex` 1.13의 문법과 의미를 기준으로 하되(받는 패턴은 ripgrep과 같은 뜻, 받지 않는 것은 컴파일 오류), Nim이 PCRE 래퍼에서 겪은 lifetime 문제와 Nimony의 longest-match DFA가 Perl 계열 의미와 갈라지는 점을 근거로 순수 PikeVM을 골랐다(`project_std_regex.md` "비교 검토"). `peg`는 LPeg `re` 표기를 기준으로, Janet의 데이터 표기는 "keyword와 이종 tuple 리터럴이 없는 언어에서는 생성자 호출의 중첩이 된다"는 이유로 버렸다(`project_std_peg.md` 결정 1). 표준 라이브러리 설계가 언어 기능의 빈 곳을 드러내면 우회하지 않고 언어를 고친다는 것도 같은 규칙의 일부다. 0.5.10의 `retry`가 블록 lambda와 `%E!%T` 추론의 마찰을 드러내 언어 쪽이 바뀐 것이 그 예다(`docs/releases/0.5.10.md` 머리말).

내장과 시작 비용. 0.4.7부터 CLI도 표준 모듈 소스를 실행 파일에 내장한다(디스크의 `src/builtins/core.cy`를 읽지 않는다). `src/cache.zig`는 컴파일 결과 캐시가 아니다. `~/.cyber/entries`에 URL로 가져온 모듈 소스를 저장하는 다운로드 캐시이고(`src/cli.zig:457-470`, `src/std/os.zig:114-135`), 바이트코드 · IR 직렬화는 없다. 그래서 모든 실행이 core와 쓰는 표준 모듈을 소스에서 다시 컴파일한다. 0.5.10의 `project_startup_compile_cost.md`는 이 비용이 0.4.3 → 0.5.9 사이 `print(1)` 6.7 → 10.0 ms, `use os` + `print(1)` 9.2 → 17.8 ms로 늘었고, 그 대부분이 쓰지 않는 함수 본문의 sema · 코드 생성임을 측정했다. 해법은 Zig의 lazy analysis(참조된 선언만 분석) 계보의 지연 본문이다.

- builtin · 표준 모듈 chunk에 `lazy_bodies`를 켠다(`markBuiltinModule`, 기본 loader의 `cl_mod_lazy_bodies`).
- IR이 함수를 처음 가리킬 때(`.call` · `.func_ptr` · `.release`) `FuncInfo.reached`를 켜고 작업 목록에 넣는다. trait 구현은 vtable이 IR에 없으므로 `resolveImplFuncs`가 켠다. `@`로 시작하는 이름(런타임이 타입으로 찾는 hook)과 템플릿 인스턴스는 언제나 검사한다.
- 사용자 소스는 전부 검사한다. Zig는 모든 소스를 지연하지만 Cyber는 "쓰지 않는 함수의 오류도 보인다"를 사용자 코드에 지킨다. 표준 모듈의 쓰지 않는 본문은 테스트 "Every body of the standard modules compiles."(`src/cli.zig`)가 오류 복구 모드로 전부 검사해 지킨다.
- 오류 복구 모드(LSP)는 지연하지 않는다.

결과는 `print(1)` 6.9 ms, `use os` + `print(1)` 9.8 ms(M1 Max, 결정 문서의 측정)이고, `cyber compile`의 함수 수는 실험 E3에서 `print(1)` 111개, `use os` + `print(1)` macOS 168개 · Linux 169개다(플랫폼 모듈 차이). 남은 큰 비용은 core · std 전체를 매번 토큰화 · 파싱하는 것과 `initBindLib`의 TinyCC 컴파일(약 1.1 ms)이고, 그다음 단계로 결정 문서는 파싱 · sema 결과의 캐시(스냅샷)를 적어 두었다(8절).

임베딩 호스트도 `cl_mod_lazy_bodies(mod)`(`src/lib.zig:925-928`)로 자기 모듈에 같은 규칙을 쓸 수 있다. 실험 E8은 그 의미론적 대가를 보인다: 지연 모듈은 닿지 않은 본문의 타입 오류를 보고하지 않는다. 컴파일이 성공하는 프로그램의 집합이 모듈 적재 방식에 따라 달라지는 것이고, 이것은 C++ 템플릿의 "인스턴스화되지 않은 본문은 검사가 약하다"와 같은 종류의 비단조성이다.

`#[bind]`가 붙은 선언과 사용자 바인딩이 같은 규약이라는 것은 dogfooding의 이점이다. core의 `Array.append`가 `alloc_`(`src/builtins/core.zig:86`)로 내려가는 길과 tars-agent의 `fs.read`가 호스트로 내려가는 길이 같은 `CALL_HOST`다. 대가는 core 바인딩이 쓰는 세 kind(`CONST_EVAL` · `BUILTIN` · `DECL`)가 C 호스트에게 닫혀 있어 규약이 실제로는 두 층이라는 점이다.

### 4.10 도구들은 C API의 첫 사용자다

| 도구 | 구성 | C API 사용 |
|---|---|---|
| `cyber` CLI | `src/main.zig`, `src/cli.zig` | `cl_vm_evalx`/`eval_path`, CLI loader · resolver(`init_cli`), `resumeAtTimers` |
| REPL | Cyber로 쓴 `cy.repl`(`src/builtins/cy.cy:1252-1504`) | 자식 `cy.VM`에 `persist_main=true` eval, `.which`는 `VM.which`(`src/builtins/cy.zig:127`) |
| `cyber-lsp` | `src/lsp/server.zig`(2,586줄) 외 | `cl_vm_initx` + `init_cli`, `cl_vm_set_error_recovery(true)`, `cl_vm_set_symbol_info(true)`, `cl_vm_compile(..., skip_codegen=true)`(`:133-151`, `:977-978`), `cl_vm_symbol_at` · `symbol_refs(_to)` · `members_at` · `names_at` · `symbol_tokens` · `symbol_hints`, `cl_vm_format` |
| `cyber fmt` | `src/format.zig` · `src/format_cli.zig` | 파서만, `cl_vm_format`과 같은 코드 |
| `cyber doc` | `src/doc_cli.zig` | `docs/docs.md` · `agent-guide.md` · `api.json`을 내장, 가이드 예제를 VM으로 돌려 확인(`:588-605`) |

LSP가 별도 분석기(rust-analyzer처럼 컴파일러와 다른 증분 엔진)가 아니라 같은 컴파일러를 매 편집마다 처음부터 돌리는 구조라는 점이 특징이다(`docs/specs/2026-11-12-lsp-design.md`). 장점은 진단이 CLI와 정확히 같다는 것이고, 비용은 증분성이 없다는 것이다. 지연 본문이 오류 복구 모드에서 꺼지므로 LSP는 0.5.10의 시작 비용 개선을 받지 않는다. `CL_HINT_PATTERN_LITERAL`(0.4.21)은 `regex.compile` · `peg.compile`에 넘긴 문자열 리터럴을 편집기에서 미리 컴파일해 보게 한다. 표준 라이브러리의 "문자열 안의 언어"를 정적 검사로 끌어내는 작은 장치다.

### 4.11 테스트 체계

`zig build test`(`build.zig:255-266`)는 여섯 스위트를 묶는다.

| 스텝 | 대상 | 규모(c2e4dbd0, `rg` 집계) | 누수 검사 |
|---|---|---|---|
| `behavior-test` | `src/behavior_test.zig`의 `Tests.`(`.cy` 케이스) · `Compile.` · `FFI.` 등 | 등록 케이스 1,250개, `--cytest:` 지시 `error` 751 · `pass` 418 · `panic` 80 | 케이스마다 `SafeAllocator`, 객체 수 0, trace 빌드는 refcount 합 0 |
| `lib-test` | `src/lib_test/*.zig` | 테스트 159개(compile 35, session 29, api 21, await 21, format 19, limits 18, runtime 10, alloc_fail 6) | Zig 기본 러너 |
| `lib-standalone-test` | `examples/libcyber/{main,bind_module,host_tool,host_await}.c`를 C로 컴파일 · 실행 | 4개 | 예제가 직접 단언 |
| `cli-test` | `src/cli.zig`의 테스트 | 4개("Every body of the standard modules compiles." 포함) | |
| `trace-test` | `src/trace_test.zig` | 11개(ARC retain/release 수) | |
| `lsp-test` | `src/lsp/test.zig` 외 | 43개 | Windows · wasm 제외 |

behavior 케이스는 파일 하나가 하나의 golden 테스트다. 파일 끝의 `--cytest: error` 뒤 주석 줄이 기대 오류 리포트 전체이고, `--cytest: panic`은 `[trace]` 앞뒤의 머리 · 꼬리, `pass`는 성공이다(`src/behavior_test.zig:1717-1809`). 기대 텍스트의 `@MainPath()`는 해석된 경로로 바뀐다. 케이스는 파일 시스템을 훑지 않고 `run.case("...")`의 수작업 목록이다. `--cytest:`가 든 1,249개 파일이 모두 목록에 있다(이 장에서 `comm`으로 대조, 차집합 없음). 자동 발견이 없는 대신 등록 누락을 잡는 검사도 없다. `-Dtest-shards`(기본 4)개 프로세스가 케이스를 나누고(`testShard`, `:66-77`), `-Dtest-filter`가 경로 부분 문자열로 거른다.

불변식은 하네스의 `defer`에 있다.

```zig
// src/test/setup.zig:301-318
        defer {
            const main_thread = c.vm_main_thread(vm);
            if (c.TRACE()) {
                c.vm_release_result(vm);
                const grc = c.thread_rc(main_thread);
                if (grc != 0) {
                    c.thread_dump_live_objects(main_thread);
                    std.debug.panic("unreleased refcount: {}", .{grc});
                }
            }
            const count = c.thread_count_objects(main_thread);
            if (count != 0) { ... std.debug.panic("unfreed objects: {}", .{count}); }
        }
```

여기에 `project_test_leak_checks.md`(2026-11-15)가 두 층을 더했다. 케이스마다 VM 전용 `SafeAllocator`를 두고 `VMrunner.deinit()`이 남은 블록 수를 돌려 `leaked N blocks in <경로>`로 실패시키며(`src/test/setup.zig:357-373`), 커스텀 러너(`src/test_runner.zig`)가 테스트 함수마다 `testing.allocator`의 누수를 실패로 센다. 그 전에는 러너가 `deinit()`의 결과를 버려 누수 보고가 찍혀도 종료 코드가 0이었다. 이 불변식은 "모든 경로에서 ownership이 정확히 한 번 해제된다"는 06장 규칙의 실행 증거다. 증명은 아니지만, borrow checker(독립 pass가 아니라 sema 안의 검사)가 놓친 이중 해제는 refcount 음수나 해제된 객체 접근으로, 놓친 move는 누수로 드러난다.

보조 장치.

- 할당 실패 퍼즈(`src/tools/alloc_fuzz/`): eval 하나의 N번째 할당을 실패시키는 `ProbeAlloc`을 N마다 새 프로세스로 돌려 abort와 누수를 찾는다. 회귀용 `FailingAlloc` 테스트는 `src/lib_test/alloc_fail.zig`에 있다.
- differential fuzz: `regex_fuzz_gen.py` · `peg_fuzz_gen.py` · `time_fuzz_gen.py` · `time_zone_fuzz_gen.py`가 입력을 만들고 `*_fuzz_run.cy`가 Cyber 결과를 기준 구현과 대조한다(`src/tools/`). McKeeman의 방법을 표준 라이브러리 단위에 쓴 것이다.
- 헤더 계약: lib 테스트 "Every function declared in cyber.h is exported."가 translate-c 선언의 모든 `cl*` 함수 주소를 참조해 export 없는 선언을 링크 오류로 잡는다(0.4.5, F-51). Zig가 참조되지 않는 extern을 분석하지 않는 성질을 거꾸로 이용한 검사다.
- 16단계 검증(`src/tools/verify.sh`): Debug · ReleaseFast · ReleaseSafe · trace 끔의 `zig build test`, lib-test 두 모드, standalone, wasm32-wasi 빌드와 wasmtime 실행 네 개, `docs/api.json` 최신성, REPL과 stdin 파이프. 커밋 전 단계로 쓴다.
- CI(`.github/workflows/pr-build.yml`): ubuntu-24.04(x86_64-linux-gnu, selinux), macos-26-intel, macos-26(aarch64), windows-2022(gnu, msvc는 `-Dffi=false` 라이브러리), wasm32-wasi. Windows 러너는 0.5.10에서 timer 테스트 둘이 "호스트의 sleep이 VM 시계보다 몇 ms 일찍 끝난다"는 이유로 실패해 하네스가 `cl_vm_next_timer`를 다시 읽는 루프로 바뀌었다(`docs/releases/0.5.10.md`, `src/lib_test/await.zig:333-340`). 플랫폼 차이가 API 계약("resume 뒤 다시 읽는다")으로 올라간 사례다.

Rust의 ui 테스트(rustc의 진단 텍스트를 `.stderr` 파일로 고정)와 비교하면, Cyber의 `*_error.cy`는 같은 golden 방식이지만 기대 텍스트가 같은 파일의 주석에 있어 소스와 기대가 함께 움직인다. 반면 bless(기대를 자동 갱신하는 `--bless`) 도구는 없다.

### 4.12 빌드와 배포: `build.zig.zon` 의존

0.4.11부터 다른 Zig 프로젝트가 `build.zig.zon` 의존으로 libcyber를 받는다. `build.zig`의 `lib` 스텝이 `installHeader("src/include/cyber.h", "cyber.h")`로 헤더를 아티팩트에 붙이고(`build.zig:167-183`), 받는 쪽은 `b.dependency("cyber", .{ .static = true }).artifact("cyber")`로 링크한다. 패키지 `.paths`에는 `docs/docs.md` · `docs/agent-guide.md` · `docs/api.json`이 들어 있어(`build.zig.zon`) 호스트가 빌드 때 표준 모듈 API 목록을 읽어 허용 표를 만들 수 있다(0.4.14). FFI 기본값은 `lib` 스텝에서 false이고(`build.zig:170-171`), CLI는 wasm · musl 대상에서 false다(`build.zig:398`). 그래서 이 장의 Linux 바이너리(musl, 정적)는 `#[extern]` 호출이 panic이다(실험 E2).

## 5. 소스 읽기 지도

| 질문 | 먼저 볼 곳 |
|---|---|
| C API 계약 | `src/include/cyber.h`(전체가 주석 달린 명세), 특히 `:283-337`(설정), `:430-458`(eval · 세션), `:466-556`(await · timer), `:620-743`(오류 · 복구), `:960-978`(interrupt · cleanup), `:1003-1024`(매개변수 규약) |
| export 구현 | `src/lib.zig`(`cl_vm_evalx` `:327`, `cl_vm_next_timer` `:449`, `cl_mod_lazy_bodies` `:925`, `HostMem` `:44-84`) |
| 모듈 해석 · 적재 | `src/compiler.zig:946`(core), `:2419-2455`(기본 loader), `:2457`(resolver 호출), `src/chunk.zig:636`, `src/cli.zig:50-93` |
| `#[bind]` | `src/sema_resolve.zig:815-869`, `src/bc_gen.zig:1757-1775` · `:3995-4013`, `src/vm.c:1008-1054` · `:2005-2017`, `src/vm.zig:1514-1540` |
| deny 검사 | `src/sema_expr.zig:860-885` · `:4001-4005`, `src/sema_func.zig:970`, `src/sema_resolve.zig:259` · `:943-960`, `src/sema_type.zig:1480`, `src/builtins/cy.zig:81`, `src/builtins/core.zig:1981` |
| 인자 소유 | `src/sema_func.zig:1458-1474`, `src/thread.zig:998-1021` |
| core · std 바인딩 | `src/builtins/core.zig:41-288`, `src/std/*.zig`의 `bind`, `src/builtins/meta.zig:577` |
| 테스트 하네스 | `src/behavior_test.zig:66-99` · `:1422` · `:1717-1809`, `src/test/setup.zig:237-372`, `src/test_runner.zig` |
| 도구 | `src/lsp/server.zig:133-151` · `:977`, `src/doc_cli.zig:588`, `src/builtins/cy.cy:1252` |
| 결정 기록 | `docs/decisions/project_embedding_*.md`, `project_deny_*.md`, `project_capi_*.md`, `project_c_mem_funcs.md`, `project_compile_error_report.md`, `project_startup_compile_cost.md`, `project_test_leak_checks.md`, `project_std_*.md` |

## 6. 실험

예제는 모두 `/private/tmp/claude-501/s/457574095766/scratchpad/ex/08/`에 있다. CLI는 macOS `bin-mac/bin/cyber`, Linux는 `docker run --rm -v .../bin-linux/bin:/c -v .../ex/08:/w -w /w alpine /c/cyber <파일>`로 돌렸다. C 호스트는 macOS에서 `cc -o X X.c -I<lib>/include <lib>/lib/libcyber.a`, Linux에서 `zig cc -target aarch64-linux-musl`로 링크해 alpine에서 돌렸다. 두 플랫폼의 출력이 같으면 한 번만 싣는다.

### E1. 표준 모듈 둘러보기 (`std_tour.cy`)

```cy
use regex
use peg
use json
use random
use time

-- regex: Pike VM. A pattern that backtracking engines take exponential time on.
re := regex.compile('(a|aa)*c')!
s := 'a'.repeat(5000)
t0 := time.monotonic()
print(re.is_match(s))
elapsed := time.monotonic() - t0
print(elapsed < time.millis(1000))

-- No backreferences: a feature outside the regular languages is a compile error.
var diag regex.Diag = {}
try:
    _ = regex.compile('(a)\\1', &&diag)!
else |err|:
    print('backref: %{err} at %{diag.pos}: %{diag.msg}')

-- peg: ordered choice and captures.
g := peg.compile("""
    list <- item (',' item)*
    item <- {:num: [0-9]+ :}
""")!
cap := g.parse('10,20,30')!
for cap.all('num') |c|:
    prints('%{c.text} ')
print('')

-- json: round trip of a dynamic value.
v := json.parse('{"a": [1, 2.5, "x"], "b": null}')!
print(json.stringify(v))

-- random: a seed makes the stream reproducible on every platform.
random.seed(42)
print(random.int(0..1000))
print(random.int(0..1000))
```

macOS · Linux 출력(같음):

```
false
true
backref: error.Syntax at 3: Backreferences (`\1`) and octal escapes are not supported: matching never backtracks. Capture both parts and compare them in code. A character by number is `\x41` or `\x{1F600}`.
10 20 30 
{"a":[1,2.5,"x"],"b":null}
814
318
```

`(a|aa)*c`는 역추적 엔진에서 피보나치 수만큼 갈래가 생기는 패턴이다. 5,000자에서 1초 안에 끝난다는 것만 단언했다(시간 값 자체는 싣지 않았다). backreference 거부 문구가 "무엇이 안 되고 대신 어떻게 하라"를 말하는 것이 3절의 진단 정책이다. `random.seed(42)`의 두 값이 두 플랫폼에서 같다는 것은 `project_std_random.md`의 재현성 약속을 확인한다. 처음 쓴 판에서 `'a' * 5000`은 'Can not find the symbol `*` for `str`.'이었고, `!else` 블록이 끝까지 가는 꼴은 'An `!else` block must not reach its end. ...'였다. 둘 다 고친 판만 실었다.

### E2. FFI: macOS와 Linux musl의 차이 (`ffi.cy`)

```cy
use c

-- Bound from the host executable (dlopen(NULL)) through a TinyCC trampoline.
#[extern]
fn getpid() -> i32

#[extern]
fn abs(x c.c_int) -> c.c_int

print(abs(-7))
print(getpid() > 0)
```

macOS:

```
7
true
```

Linux(alpine, musl 정적 바이너리), 종료 코드 1:

```
panic: Calling an extern function requires FFI, which this build disables (-Dffi=false).

/w/ffi.cy:10:7 main:
print(abs(-7))
      ^
```

차이의 원인은 플랫폼이 아니라 빌드 기본값이다. `build.zig:398`이 musl과 wasm 대상의 FFI를 끈다. 선언은 컴파일되고 호출이 런타임 panic이라는 점에 주의한다. 라이브러리 기본 빌드(`zig build lib`)도 FFI가 꺼져 있어 C 호스트에서 같은 스크립트가 같은 panic이다(실험 `lib_ffi.c`, 두 플랫폼 같음). 반면 `use math` 뒤 `math.acos(1.0)`은 라이브러리에서도 `0.0`을 낸다. builtin 모듈의 extern 함수에는 FFI 없이 도는 경로가 있다(실행 확인, 그 경로의 코드는 따로 읽지 않았다). 처음 쓴 판의 `fn abs(x c_int)`는 'Could not find the symbol `c_int`.'였다. C 타입 별칭은 `c` 모듈 안에 있다.

### E3. 지연 본문의 효과 (`p1.cy`, `p2.cy`)

`p1.cy`는 `print(1)`, `p2.cy`는 `use os` + `print(1)`이다. `cyber compile`의 덤프에서 함수 머리(`--N \``)를 셌다.

| | macOS | Linux |
|---|---|---|
| `print(1)` | 111 | 111 |
| `use os` + `print(1)` | 168 | 169 |

0.5.10 릴리스 노트의 "`use os` + `print(1)`이 컴파일하던 함수 696개가 168개"와 macOS 값이 같다. Linux의 1개 차이는 `#[cond=meta.system() == ...]` 뒤의 플랫폼 모듈(`os.linux.cy`와 `os.macos.cy`)이 다르기 때문으로 읽힌다(차이 나는 함수 이름은 확인하지 않았다).

### E4. 신뢰하지 않는 스크립트의 정책 (`host_policy.c`)

호스트는 resolver 허용 표(`core`, `math`, `json`, `regex`, `time`), `persist_main`, 세 deny를 켜고 한 VM에서 턴을 이어 간다. 핵심 부분:

```c
static const char* allowed[] = { "core", "math", "json", "regex", "time" };

bool resolver(CLVM* vm, CLResolverParams p, size_t* out_len) {
    if (eq(p.curUri, "main")) {
        bool ok = false;
        for (size_t i = 0; i < sizeof allowed / sizeof *allowed; i++) ok |= eq(p.uri, allowed[i]);
        if (!ok) {
            char msg[96];
            int n = snprintf(msg, sizeof msg, "Module `%.*s` is not on the allowlist of this host.", (int)p.uri.len, p.uri.ptr);
            clReportApiError(vm, (CLBytes){ msg, (size_t)n });
            return false;
        }
    }
    return cl_default_resolver(vm, p, out_len);
}
...
    cfg = clDefaultEvalConfig();
    cfg.persist_main = true;
    cfg.deny_raw_ptrs = true;
    cfg.deny_spawn = true;
    cfg.deny_ffi = true;

    turn(vm, "prelude", "use math\nx := 40\n");
    turn(vm, "use os", "use os\n");
    turn(vm, "use c", "use c\n");
    turn(vm, "extern", "#[extern] fn getpid() -> i32\n");
    turn(vm, "raw ptr", "p := as[Ptr[int]] 8\n");
    turn(vm, "alloc", "q := alloc(int)\n");
    turn(vm, "spawn", "fn f() -> int:\n    return 1\nfut := spawn f()\n");
    turn(vm, "session", "print(x + 2)\nprint(math.sqrt(16.0))\n");
    printf("validate(x)=%d before the panic\n", cl_vm_validate(vm, CL_BYTES("y := x\n")));
    turn(vm, "panic", "a := []int{1}\nprint(a[3])\n");
    turn(vm, "after panic", "print(math.pi > 3.0)\n");
    cl_vm_set_error_recovery(vm, true);
    turn(vm, "recovery", "print(1 + 'x')\nprint(undefined_name)\nprint(true + 1)\n");
    cl_vm_set_error_recovery(vm, false);
    printf("validate(x)=%d after the panic\n", cl_vm_validate(vm, CL_BYTES("y := x\n")));
```

macOS · Linux 출력(diff 없음):

```
[prelude] Success
[use os] CompileError kind=2 has_loc=0 line=0 col=0 len=0
  msg: Module `os` is not on the allowlist of this host.
[use c] CompileError kind=2 has_loc=0 line=0 col=0 len=0
  msg: Module `c` is not on the allowlist of this host.
[extern] CompileError kind=2 has_loc=1 line=0 col=2 len=1
  msg: `#[extern]` is not allowed. The host disabled C FFI for this script (`deny_ffi`).
[raw ptr] CompileError kind=2 has_loc=1 line=0 col=5 len=14
  msg: Raw pointer type `Ptr[int]` is not allowed. The host disabled raw pointers for this script (`deny_raw_ptrs`).
[alloc] CompileError kind=2 has_loc=1 line=0 col=5 len=10
  msg: Raw pointer type `Ptr[int]` is not allowed. The host disabled raw pointers for this script (`deny_raw_ptrs`).
[spawn] CompileError kind=2 has_loc=1 line=2 col=7 len=9
  msg: `spawn` is not allowed. The host disabled threads for this script (`deny_spawn`). Use `fiber` or a `scope` block for concurrent work.
  out: 42
  out: 4.0
[session] Success
validate(x)=0 before the panic
[panic] PanicError
  panic: Out of bounds index: 3

core:201:5 panic_oob:
    panic('Out of bounds index: %{x}')
    ^
core:1618:9 Slice.@index_addr:
        panic_oob(idx)
        ^
main:2:7 main:
print(a[3])
      ^
  out: true
[after panic] Success
[recovery] CompileError kind=2 has_loc=1 line=0 col=6 len=1
  msg: Expected type `str`, got `int`.
  report 1: 1:6 Undeclared variable `undefined_name`.
  report 2: 2:6 Can not find the symbol `+` for `bool`.
validate(x)=2 after the panic
CompileError: Undeclared variable `x`.

main:1:6:
y := x
     ^
```

읽을 점.

- 거부 여섯 개 뒤에도 `x`(40)와 `use math`가 살아 있다(`[session]`). 컴파일 오류는 세션을 지운다는 0.4.2의 상태(F-04 · F-131)가 고쳐졌다.
- panic 뒤에는 선언(`use math`)은 남고 지역 `x`는 사라진다(`validate(x)`가 0에서 2로). 4.2절 표의 실행 확인이다.
- `alloc(int)`는 타입 이름을 쓰지 않았는데도 막힌다. 결과 타입을 보는 검사라서다.
- 오류 복구를 켜면 세 문장의 오류가 한 번에 온다. 첫 오류(`1 + 'x'`)의 문구가 "`str`을 기대했는데 `int`"인 것은 `+`가 `str` 쪽 오버로드로 맞춰진 결과로 보이지만 확인하지 않았다.
- resolver 거부(`use os`, `use c`)에는 위치가 없다(`has_loc=0`, 4.4절).
- 허용 표에서 `core`를 빼고 돌린 첫 판은 모든 턴이 'Module `core` is not on the allowlist of this host.'(`has_loc=0`)와 "reset pending"으로 끝났다(4.4절).

### E5. `#[bind]`, 오류 집합 경계, cleanup, 네 가지 한도 (`host_bind.c`)

호스트 모듈 `host`의 소스와 함수:

```c
        res->src = CL_BYTES(
            "type Err error:\n    case Busy\n    case Denied\n"
            "#[bind] fn check(name str) -> Err\n"
            "#[bind] fn open() -> int\n"
            "#[bind] fn close(h int)\n"
            "#[bind] fn wait_long() -> int\n");

CLRet check(CLThread* t) {          // "gone"이면 집합 밖 이름 Gone
    int64_t* ret = cl_thread_ret(t, sizeof(int64_t));
    CLstr s = cl_thread_str(t);
    ...
    *ret = cl_error(cl_thread_vm(t), CL_BYTES((char*)name));
    cl_str_deinit(t, &s);           // 값으로 받은 str은 피호출자 소유
    return CL_RET_OK;
}
CLRet open_(CLThread* t) { ...; open_handles++; *ret = (int64_t)cl_vm_add_cleanup(cl_thread_vm(t), close_handle, NULL); ... }
CLRet close_(CLThread* t) {
    int64_t h = cl_thread_int(t);
    cl_thread_ret(t, 0);            // 반환 슬롯을 매개변수 뒤에 받아도 된다 (F-133)
    cl_vm_remove_cleanup(cl_thread_vm(t), (uint64_t)h); open_handles--; ...
}
CLRet wait_long(CLThread* t) {      // 최대 5초 막히되 중단 flag를 본다
    ...
    while (!cl_thread_interrupted(t) && ms < 5000) { usleep(1000); ms++; }
    ...
}
```

스크립트는 `describe(e host.Err)`가 `else` 없는 `switch`로 두 이름만 다룬다. 그 뒤 cleanup, `cl_vm_set_fuel(vm, 100000)` 아래의 무한 루프, 50 ms 뒤 다른 pthread가 `cl_vm_interrupt`를 부르는 `wait_long()`, 64 KiB 스택 상한 아래의 무한 재귀, `cl_vm_memory_used + 4 MiB` 한도 아래의 배열 증가를 차례로 돌린다. macOS · Linux 출력(diff 없음):

```
  out: busy
  out: denied
[in set] Success
[out of set, direct call] PanicError
  panic: Native function `host.check` returned `error.Gone`, which is not in `host.Err`.
[cleanup on success] Success
  open handles: 0
  cleanup: handle closed by the VM
[cleanup on panic] PanicError
  panic: Out of bounds index: 2
  open handles: 0
[fuel] InterruptError
[interrupt in a host call] InterruptError
[stack] PanicError
  panic: Stack overflow. The stack limit is 65536 bytes.
[memory] PanicError
  panic: OutOfMemory
  out: still alive
[after limits] Success
live objects: 0
```

- 직접 호출의 집합 밖 이름은 `CHK_ERR_SET`이 panic으로 바꾼다. 호스트 프로세스는 산다.
- panic sweep에서 스크립트 값의 소멸자는 불리지 않지만 `cl_vm_add_cleanup`의 콜백은 불린다(`cleanup: handle closed by the VM`). 정상 경로에서는 호스트가 `cl_vm_remove_cleanup`으로 등록을 지운다.
- 호스트 함수 안에서 막혀 있던 `wait_long`은 `cl_thread_interrupted`를 보고 돌아왔고, 다음 checkpoint에서 eval이 `CL_ERROR_INTERRUPT`로 끝났다.
- 네 한도 뒤에도 같은 VM이 다음 eval을 받고, 살아 있는 객체가 0이다.

### E6. 함수 값을 거친 `#[bind]` 호출의 오류 집합 (`probe_fv.c`)

같은 `host.check`를 함수 값으로 부른다. 별도 프로세스로 케이스 하나씩 돌렸다.

```cy
-- [1]
use host
f := host.check
print(f('gone'))

-- [3]
use host
fn d(e host.Err) -> str:
    switch e:
        case .Busy: return 'busy'
        case .Denied: return 'denied'
f := host.check
print(d(f('gone')))
```

macOS:

```
  out: error.Gone
[1] Success
rc=0
thread 28197531 panic: integer does not fit in destination type
Cannot print stack trace: stack tracing is disabled
rc=134
```

Linux는 스레드 번호(`thread 11`)와 셸의 `Aborted` 줄만 다르다. [1]에서 `host.Err` 타입의 값이 집합 밖 이름 `error.Gone`을 들고 성공한다(검사 없음). [3]에서 그 값이 `else` 없는 `switch`에 닿으면 ReleaseSafe 라이브러리의 Zig 안전 검사가 호스트 프로세스를 abort시킨다(SIGABRT, 종료 코드 134). 같은 케이스를 한 호스트 프로그램 안에서 다른 eval들과 이어 돌렸을 때는 abort 대신 멈춰서(120초 제한 초과) 프로그램을 강제로 끝냈다. 어느 쪽이든 "호스트가 집합의 이름만 준다"는 문서의 전제가 깨지면 결과는 스크립트의 panic이 아니라 호스트의 사망이다. 4.3절의 구멍이고, 8절의 연구 과제다.

### E7. `meta.load`의 파일 읽기 (`meta_load.cy`, `lib_meta.c`)

```cy
use meta
const s = meta.load('/etc/hosts')
print(s.len() > 0)
```

CLI(macOS · Linux 같음): `true`. 라이브러리 호스트에서 세 deny를 모두 켜고 uri `main`으로 eval하면:

```
CompileError
CompileError: Cannot determine root path.

main:2:11:
const s = meta.load('/etc/hosts')
          ^~~~~~~~~~~~~~~~~~~~~~~
```

같은 호스트에서 uri만 `/tmp/turn.cy`로 바꾸면(`print(s.starts_with('#') or s.starts_with('127'))`를 더한 판):

```
  out: true
  out: true
Success
```

macOS · Linux 같음. 컴파일 타임 파일 읽기는 세 deny 어느 것의 대상도 아니다. 허용 표에서 `meta`를 막아야 한다.

### E8. host future + 자는 fiber, 그리고 `cl_mod_lazy_bodies` (`host_await_lazy.c`)

앞부분은 07장의 메커니즘을 호스트 루프로 본다. `scope` 안에서 fiber 하나는 `host.ask(6).await()`, 다른 하나는 `time.sleep(20 ms)`를 한다. 호스트 루프:

```c
    while (code == CL_AWAIT) {
        rounds++;
        size_t pending = cl_vm_pending_futures(vm, NULL, 0);
        int64_t next = cl_vm_next_timer(vm);
        printf(...);
        if (next > 0) {
            sleep_ns(next + 1000000);        // the fiber that sleeps goes on first
        } else {
            CLFuture* f = cl_vm_pending_future(vm);
            int64_t v = (int64_t)cl_future_tag(f) * 7;
            cl_future_complete(vm, f, &v);
        }
        code = cl_vm_resume(vm, &res);
    }
```

뒷부분은 호스트 모듈 `lib`(`good()`은 정상, `broken()`은 `return 'not an int'`)를 eager와 lazy로 싣고 `lib.good()`만 부른다. macOS · Linux 출력(diff 없음):

```
  CL_AWAIT #1: pending host futures=1, next timer <= 20 ms
  CL_AWAIT #2: pending host futures=1, next timer none
  out: slept
  out: answer 42
  -> Success
eager module:
  -> CompileError
  CompileError: Expected type `int`, got `str`.
lazy module:
  out: 1
  -> Success
lazy module, broken() reached:
  -> CompileError
  CompileError: Expected type `int`, got `str`.
lazy module, error recovery on (LSP mode):
  -> CompileError
  CompileError: Expected type `int`, got `str`.
```

첫 `CL_AWAIT`에서 timer는 pending 목록에 없고(VM이 완료한다) `cl_vm_next_timer`만 그것을 알린다. 호스트가 future를 완료하지 않고 timer까지 잔 뒤 resume하면 자는 fiber가 먼저 끝난다(`slept`가 먼저). 뒷부분은 4.9절의 의미론적 대가다. 같은 모듈 소스가 eager로는 컴파일 오류, lazy로는 성공이고, 닿거나 오류 복구 모드면 다시 오류다.

### E9. golden 테스트 파일과 CLI (`overflow_panic.cy`, `move_error.cy`)

behavior 케이스는 CLI 출력과 같은 텍스트를 파일 끝에 둔다.

```cy
type Buf:
    data []int

fn take(b Buf) -> int:
    return b.data.len()

b := Buf{data={1, 2}}
n := take(move b)
print(b.data.len())

--cytest: error
--CompileError: `b` was moved at 8:16. Borrow it with `&b` or clone it to use it here.
--
--@MainPath():9:7:
--print(b.data.len())
--      ^
```

CLI 출력(경로만 플랫폼마다 다름, Linux는 `/w/move_error.cy`):

```
CompileError: `b` was moved at 8:16. Borrow it with `&b` or clone it to use it here.

/private/tmp/claude-501/s/457574095766/scratchpad/ex/08/move_error.cy:9:7:
print(b.data.len())
      ^
```

`overflow_panic.cy`(`--cytest: panic`, 기대 머리 'panic: Integer overflow.', 꼬리는 `[trace]`)의 CLI 출력은 'panic: Integer overflow.'와 `add` · `main` 두 프레임이고 두 플랫폼에서 경로 외에 같다. 이 두 파일은 저장소에 등록하지 않았으므로 하네스로는 돌리지 않았다. CLI 출력이 하네스 비교 형식과 같은 텍스트라는 것만 보였다.

### E10. 도구 (`messy.cy`)

`cyber fmt messy.cy`는 `fn  f( a int,b int )->int :` 꼴을 `fn f(a int, b int) -> int:`로 다시 쓰고 바뀐 경로를 출력한다(두 플랫폼 같음). `cyber doc --api retry`는 내장 `api.json`에서 모듈 `retry`의 함수 7개 · 타입 2개를 시그니처와 doc 첫 줄로 찍는다.

## 7. 0.4.2 → 0.5.10: 무엇이 왜 바뀌었나

| 릴리스 | 바뀐 것 | 왜 |
|---|---|---|
| 0.4.4 | 첫 eval 실패 뒤 SIGSEGV(F-04), `cl_vm_validate`의 세션 삭제(F-05) 수정, `deny_raw_ptrs`(F-06), `cl_vm_set_stack_limit`(F-40) | 0.4.2 장 7.3절의 재현 버그. 에이전트 루프에서 호스트 사망 |
| 0.4.5 | `print` 콜백의 `t`(F-50), 헤더 · export 동기화와 "Every function declared in cyber.h is exported." 테스트(F-51), 요약의 ANSI 제거와 `cl_vm_compile_error`(F-52), `cl_vm_set_memory_limit` · `cl_vm_init_mem`(F-41), 컴파일러의 할당 실패를 오류로 | 헤더가 유일한 계약인데 Zig 빌드가 틀린 선언을 잡지 못했다(`project_capi_header_sync.md`) |
| 0.4.6 · 0.4.7 | `cl_vm_format`, `cyber fmt` 동작(F-33), CLI도 표준 모듈 소스 내장 | 도구와 배포의 단일화 |
| 0.4.8 · 0.4.9 | `CL_AWAIT`, `cl_future_*`, `cl_vm_resume` · `abandon` · `pending_futures`, 결과 값의 VM 소유와 `cl_vm_release_result` | 호스트가 VM 밖에서 기다릴 길(0.4.2 장: "`CL_AWAIT`는 반환되지만 재개 API는 없다") |
| 0.4.10 | `cyber-lsp`, `cl_vm_set_error_recovery`, `CLReport`, 심볼 조회 API | LSP를 컴파일러 재사용으로 |
| 0.4.11 | `deny_spawn`, `cl_vm_reset_pending`, `build.zig.zon` 의존, `cl_thread_ret` 순서 무관(F-133 · F-137), 컴파일 오류는 세션 유지(F-131) | tars-agent M0 요청서 |
| 0.4.12 | `json` · `toon` · `regex` · `peg` · `time`의 `cl_mod_bind_*`, 기본 loader가 싣는다 | 표준 모듈 확장(비교 검토 결정 문서) |
| 0.4.13 · 0.4.14 | 허용 표는 resolver로, 컴파일러 내부 조회는 resolver를 부르지 않음, 거부 문구에 모듈 이름, `docs/api.json`을 패키지에 | loader로는 허용 표를 만들 수 없다(`project_embedding_module_allowlist.md`) |
| 0.4.15 · 0.4.16 | `cl_vm_symbol_hints`, 구문 · 선언 오류도 여러 개 | LSP |
| 0.4.19 | C 백엔드 삭제, `CLBackend`에서 `CL_TCC` · `CL_CC`, `CLEvalConfig.spawn_exe` 삭제(깨지는 변경) | 어떤 스크립트도 컴파일하지 못하던 백엔드(F-195) |
| 0.4.21 | `cl_thread_interrupted`, `cl_vm_add_cleanup`, interrupt가 `os.cmd` · 빈 `while:`에 닿음(F-208 ~ F-210) | panic sweep에서 호스트 자원이 샜다 |
| 0.4.23 | `deny_ffi`, 할당 실패에 `NULL` · 빈 값 + `panic: OutOfMemory` | 허용 표 + `deny_raw_ptrs`로 남던 구멍이 `#[extern]`(`project_deny_ffi.md`) |
| 0.5.1 | `random`과 `cl_mod_bind_random` | |
| 0.5.7 | `#[bind]`의 오류 집합 경계 검사(`CHK_ERR_SET`), `CLReport.fix_title`, `CL_HINT_SWITCH_ELSE` | typed error set이 호스트 경계에서 거짓말을 할 수 있다 |
| 0.5.9 | `net` · `http`(CLI 전용) | |
| 0.5.10 | `retry`와 `cl_mod_bind_retry`, timer의 VM 내 처리와 `cl_vm_next_timer`, 지연 본문과 `cl_mod_lazy_bodies` | 시작 비용 퇴행(`project_startup_compile_cost.md`) |

0.4.2 장의 발견을 지금 상태로 다시 본다.

| 0.4.2 장의 항목 | 지금 |
|---|---|
| 첫 eval 컴파일 실패 뒤 SIGSEGV | 0.4.4(`f5f2d241`, F-04)에서 고침. E4의 거부 턴들이 그 뒤를 보인다 |
| `cl_vm_validate`가 세션 삭제 · SIGBUS | 0.4.4(`707b03e1`, F-05)에서 고침. E4의 `validate(x)=0` |
| print 콜백의 `t`가 VM 포인터 | 0.4.5(`85a0f229`, F-50)에서 고침 |
| 헤더의 없는 함수 · 틀린 시그니처 · 죽은 매크로 | 0.4.5(F-51)에서 고침, 테스트가 지킨다 |
| 요약의 ANSI, 구조화된 위치 없음 | 0.4.5(F-52)에서 고침 |
| 오류 복구 없음(F-78) | 0.4.10 ~ 0.4.16에 `cl_vm_set_error_recovery`(기본 꺼짐). E4 `recovery` |
| `cl_thread_ret`을 먼저 불러야 함 | 0.4.11(F-133 · F-137)에서 순서 무관. E5 `close_` |
| `CL_AWAIT` 재개 API 없음 | 0.4.8에서 `cl_vm_resume` |
| 메모리 한도 · C 할당자 훅 없음(F-41) | 0.4.5에서 추가. E5 `memory` |
| 안전 모드 없음 | `deny_*` 셋과 resolver 허용 표. 프로세스 격리는 여전히 없음 |
| `meta.load`는 호출 불가 | 지금은 호출된다. E7(새 구멍) |
| behavior 테스트 수작업 목록 | 그대로. 1,249개 파일 모두 등록됨 |
| `sema_type.zig`의 'Custom type requires a @host attribute.' 문구, `capi.zig`의 `clGetType` 등 낡은 참조, `docs/build.md`의 `test-trace` | `rg`로 찾을 수 없음(정리됨) |
| `bind_module.c`의 `inject_module.c` 참조 | 남아 있음(`examples/libcyber/bind_module.c:7`) |

## 8. 열린 문제 · 건전성 구멍 · 미완 지점

1. 권한 모델의 완전성. 지금의 권한은 eval 설정 flag 셋과 모듈 이름 표다. 새 표준 모듈이 생길 때마다 표면이 넓어지고(`net`, `http`, `os.cmd`), 호스트는 표를 갱신해야 한다(0.5.1 · 0.5.10 릴리스 노트가 "허용 표를 쓰는 호스트는 `random` · `retry`를 더해야 한다"고 적은 것이 그 비용이다). object-capability 쪽으로 가려면 파일 · 프로세스 권한이 값(`fs: Fs`)으로 전달되고 그 값이 typed error set처럼 시그니처에 나타나야 한다. 이것은 `project_error_sets.md`가 다음 과제로 남긴 effect의 R 채널(context)과 같은 문제다. 질문: R 채널을 "capability 값의 집합"으로 정의하면 `deny_*` flag를 없앨 수 있는가, 그리고 그때 `meta.load` 같은 컴파일 타임 효과는 어떤 채널에 속하는가.
2. 신뢰 판정의 이원화. `is_std_module_uri`(이름)와 `is_builtin`(bind 함수의 표시)이 다른 집합이다(`retry`). 하나로 합치고, 이름이 아니라 loader 결과의 신뢰 flag로 정하는 안을 결정 문서들이 이미 적었다(`project_deny_raw_ptrs.md`, `project_deny_ffi.md` "남은 것").
3. FFI 경계의 동적 검사 범위. `CHK_ERR_SET`이 직접 호출에만 있다. 함수 값 · trait 경로에 같은 검사를 넣는 비용(간접 호출마다 함수 서명 조회)과, 검사 없이 `switch`가 집합 밖 값을 만났을 때 panic으로 떨어지게 하는 비용(모든 `switch`의 기본 분기) 가운데 무엇이 싼가. 지금은 둘 다 없어 호스트가 abort한다(E6).
4. 같은 주소 공간. 언어 검사와 런타임의 정확성이 유일한 경계다. 런타임 안쪽 `catch fatal()`이 남아 있다(`project_capi_alloc_failure.md` "남은 것"). 프로세스 분리(tars-agent가 스크립트 VM을 별도 프로세스로 두는 안)와 Wasm 대상(`wasm32-wasi` 라이브러리, 0.4.19)이 하드웨어 경계를 주는 두 길이다.
5. 컴파일 결과의 캐시. 지연 본문 다음 단계로 core · std의 파싱 · sema 결과를 직렬화할 수 있는가. 바이트코드가 호스트 함수 포인터를 즉시값으로 품고(4.3절), 템플릿 인스턴스와 cte 값이 sema 상태에 흩어져 있어 캐시 키에 컴파일 옵션(`deny_*`, 플랫폼 `#[cond]`)과 호스트 바인딩 표가 함께 들어가야 한다. V8 snapshot은 힙 전체를 직렬화하고 외부 참조 표로 함수 포인터를 다시 붙인다. 같은 방식이 Cyber의 `CALL_HOST` 즉시값에 적용되는지가 첫 질문이다.
6. 지연 본문의 비단조성. 호스트 모듈을 lazy로 싣느냐에 따라 컴파일 성공 여부가 달라진다(E8). 표준 모듈은 "모든 본문이 컴파일된다" 테스트로 막지만 호스트 모듈에는 그런 테스트가 강제되지 않는다. 호스트 모듈에도 오류 복구 모드 검사를 권하는 것이 문서의 답이다(`docs/docs.md` "Checking bodies on use.").
7. 생성적 테스트. 지금의 불변식(객체 0, refcount 0, 누수 블록 0)은 사람이 쓴 1,250개 프로그램에 걸린다. borrow checking의 건전성을 겨냥하려면 Csmith처럼 무작위 프로그램을 만들고 ASan 빌드 VM으로 돌리는 생성기가 필요하다. 문법이 들여쓰기 기반이고 타입 규칙이 커서 "검사를 통과하는 무작위 프로그램"을 만드는 것 자체가 과제다.
8. ABI 진화. `CLEvalConfig`에 필드가 붙을 때마다 호스트 재컴파일이 필요하다. 1.0 뒤에는 크기 필드나 setter 함수(`cl_vm_set_deny_ffi`) 같은 확장 가능한 형태가 필요하다. `CLBackend`에 남은 `CL_JIT` · `CL_LLVM`은 구현이 없다.
9. `use` 거부 오류의 위치. resolver가 거부한 `use`가 `has_loc=0`이다(E4). LLM 피드백과 LSP 진단에 줄이 없다.

## 9. 이해도 확인 Q&A

Q1. Lua C API는 가상 스택으로 값을 넘기는데 Cyber는 왜 그러지 않는가. 그 선택이 호스트 쪽 오류의 종류를 어떻게 바꾸는가.

A. Cyber의 값은 태그 없는 정적 타입 슬롯이고, 호스트 함수의 인자는 `#[bind]` 선언이 정한 크기 순서대로 프레임에 놓인다(`CALL_HOST`가 `fp_end = stack + base + 4`). 가상 스택은 값마다 타입 태그가 있어야 의미가 있는데 Cyber에는 그 태그가 없다. 그래서 호스트는 선언 순서대로 `cl_thread_*`를 부른다. Lua에서 호스트 실수는 `lua_tointeger`가 0을 돌려주는 식의 동적 실패로 드러나지만, Cyber에서는 다른 매개변수의 바이트를 조용히 읽는다(헤더가 명시). 대신 경계 비용이 없다(슬롯을 그대로 읽는다). 경계 타입의 정본이 C 코드가 아니라 Cyber 선언 문자열이라는 점이 Wasm component model(WIT에서 양쪽을 생성)과의 차이다.

Q2. 허용 표를 loader가 아니라 resolver로 만들어야 하는 이유를 두 가지 들고, resolver 방식에도 남는 함정 하나를 말하라.

A. loader는 모듈당 한 번, 이름만 받는다. `core`가 `meta`를 먼저 올리므로 스크립트의 `use meta`는 loader를 부르지 않고, `math`가 `c`를 가져오므로 `c`를 이름으로 막으면 `math`가 깨진다. resolver는 `use`마다 `curUri`를 받으므로 `main`의 `use`만 거를 수 있다. 함정: main의 암묵적 `core`도 `curUri = main`으로 resolver에 온다(`src/compiler.zig:946`). 표에 `core`가 없으면 첫 컴파일부터 실패하고 세션이 reset 대기가 된다(E4). 또 거부된 `use`의 오류에 위치가 없다.

Q3. `deny_raw_ptrs`가 역참조 · 인덱스 · 캐스트를 막지 않고 "결과 타입"을 보는 이유는 무엇이고, 이 설계가 놓치는 경로는 무엇인가.

A. 위험한 연산을 하나씩 막으면 새 연산이나 추론 경로(`alloc(int)`, `StaticMap.get`의 `?Ptr[V]`)가 생길 때마다 구멍이 난다. 값 자체가 사용자 chunk에서 생길 수 없으면 역참조할 대상이 없다. 판정은 노드의 chunk로 해 core 제네릭 본문은 면제된다. 놓치는 경로: 컴파일 타임 평가(`cte`)가 `semaExpr`를 거치지 않는 경우(결정 문서가 확인하지 않음이라 적음), 면제를 uri 이름으로 판정하므로 호스트가 그 이름으로 해석해 준 모듈, 그리고 raw 포인터 없이 닿는 다른 효과(`meta.load`, E7).

Q4. `#[bind] fn f() -> E`의 직접 호출과 함수 값 호출에서 집합 밖 이름이 각각 어떤 결과를 내는가. 왜 이 비대칭이 생겼고 어떻게 닫을 수 있는가.

A. 직접 호출은 `bc_gen`이 `chk_err_set`을 붙여 panic('Native function `host.check` returned `error.Gone`, which is not in `host.Err`.')이고 호스트는 산다. 함수 값 호출은 검사가 없어 값이 그대로 흐르고, `else` 없는 `switch`에 닿으면 호스트 프로세스가 abort한다(E6). 검사가 `pushCall` 직후, 피호출자를 정적으로 아는 자리에만 있기 때문이다. 닫는 길은 (a) 함수 값 · trait 호출에서 피호출자가 host 함수인지 런타임에 보고 검사, (b) host 함수를 값으로 만들 때 검사하는 래퍼(thunk)를 만들기, (c) `switch`의 기본 분기를 panic으로. (b)가 직접 호출에 비용을 더하지 않는 쪽이고, Findler · Felleisen의 higher-order contract가 함수 값에 쓰는 wrapper와 같은 해법이다.

Q5. 0.5.10의 지연 본문은 Zig의 lazy analysis와 무엇이 같고 무엇이 다른가. 다른 점이 왜 필요했는가.

A. 같은 점: 참조된 함수만 sema · 코드 생성한다. 다른 점: Zig는 모든 소스를 지연하지만 Cyber는 builtin · 표준 모듈(과 `cl_mod_lazy_bodies`를 부른 호스트 모듈)만 지연하고 사용자 소스는 전부 검사한다. 쓰지 않는 함수의 오류도 사용자(와 LLM)에게 보여야 하고, 표준 모듈은 "모든 본문이 컴파일된다" 테스트가 대신 지킨다. 또 vtable이 IR에 없어서 trait 구현은 `resolveImplFuncs`가, 런타임이 이름으로 찾는 `@` hook은 언제나 검사하는 예외가 필요했다. 오류 복구 모드는 지연하지 않으므로 LSP는 이 개선을 받지 않는다.

Q6. panic 뒤 `persist_main` 세션에서 지역 변수는 사라지고 선언은 남는다. 이것이 메모리 모델의 어떤 결정에서 나오며, 호스트 자원에는 어떤 문제를 남기는가.

A. panic은 unwind하며 소멸자를 부르지 않고 eval의 힙을 통째로 쓸어 낸다(05장). 지역 슬롯이 가리키던 힙이 사라지므로 지역을 살릴 수 없다. 선언(함수, 타입, `use`)은 컴파일러 상태라 남는다. 소멸자가 불리지 않으므로 스크립트 값이 대신하던 호스트 자원(파일, 자식 프로세스)이 샌다. 0.4.21의 `cl_vm_add_cleanup`이 sweep 때 한 번 부를 콜백 표로 이를 보완한다(E5).

Q7. behavior 테스트의 "끝에 객체 0, refcount 합 0, 새는 블록 0" 불변식은 borrow checker의 어떤 오류를 잡고 어떤 오류를 잡지 못하는가.

A. 잡는 것: 놓친 release(누수), 이중 release(refcount 음수 · 해제된 객체 접근이 trace 빌드에서 panic), 놓친 move로 인한 복사 누수, 케이스마다 할당 위치까지. 잡지 못하는 것: 해제된 메모리를 읽었지만 값이 우연히 맞는 경우(ASan이 아님), 테스트가 실행하지 않는 경로, borrow checking이 거부해야 했는데 통과시킨 프로그램이 런타임에 우연히 무해한 경우. 그래서 남은 과제가 생성적 테스트와 ASan 빌드다(8절 7).

Q8. `cl_vm_next_timer`가 생긴 뒤 호스트 루프는 "resume 뒤 다시 읽는다"를 지켜야 한다. 이 계약이 왜 API 문서에 올라갔는가.

A. timer는 VM이 완료하고 pending 목록에 없다. 호스트 future와 timer를 함께 기다리는 eval은 `CL_AWAIT`로 나오고, 호스트는 다음 timer 시각까지는 resume해야 자는 fiber가 이어 간다. Windows CI 러너에서 호스트의 sleep이 VM 시계보다 몇 ms 일찍 끝나 resume 시점에 timer가 아직 due가 아니었고, 한 번만 자는 테스트가 실패했다. 그래서 "resume 뒤 `CL_AWAIT`면 `cl_vm_next_timer`를 다시 읽는 루프"가 계약이 됐다(0.5.10, `src/lib_test/await.zig:333-340`). 플랫폼의 시계 차이가 API 수준의 규칙이 된 사례다.

Q9. `regex`는 매칭 루프를 Zig로, 파서와 컴파일러를 Cyber로 나눴다. 이 나눔의 근거와 경계 설계(무엇이 경계를 넘는가)를 설명하라.

A. 근거는 측정이다. PikeVM 단계를 VM에서 돌리면 1 MB · 스레드 4개에 약 160 ms라 로그 크기 입력에 느렸다(`project_std_regex.md` 결정 3). 입력 크기에 비례하는 바이트 루프만 Zig로, 패턴 크기에 비례하는 파싱 · 검사 · 코드 생성은 Cyber로 둔다. 경계를 넘는 것은 `[]int` 하나(머리, 리터럴 접두사, 집합, 명령)와 입력 문자열이고, Zig 쪽은 상태 없이 호출마다 작업 메모리를 잡고 놓으며 일정 단계마다 interrupt flag를 본다. `Regex`의 필드가 private이라 사용자가 프로그램을 지어내 Zig 루프에 넘길 수 없다. 이 마지막 점이 경계의 안전을 지키는 장치다.

Q10. Cyber의 권한 장치를 "sandbox"나 "capability-based"라고 부르면 안 되는 이유는 무엇인가.

A. sandbox는 보통 프로세스나 주소 공간의 격리를 뜻하는데 스크립트는 호스트와 같은 주소 공간에서 돈다. capability는 권한이 위조 불가능한 값으로 전달되는 것인데 Cyber의 권한은 VM 설정 flag와 모듈 이름 표이고 스크립트 안에서 값으로 흐르지 않는다. 정확한 이름은 "컴파일 타임 표면 축소(deny-list) + import allowlist"다.

## 10. 참고

논문 · 문서.

- J. K. Ousterhout, "Tcl: An Embeddable Command Language", USENIX Winter Conference, 1990.
- R. Ierusalimschy, L. H. de Figueiredo, W. Celes, "Lua: An Extensible Extension Language", Software: Practice and Experience 26(6), 1996.
- R. Ierusalimschy, L. H. de Figueiredo, W. Celes, "Passing a Language through the Eye of a Needle", ACM Queue 9(5), 2011; CACM 54(7), 2011.
- J. B. Dennis, E. C. Van Horn, "Programming Semantics for Multiprogrammed Computations", CACM 9(3), 1966.
- M. S. Miller, "Robust Composition: Towards a Unified Approach to Access Control and Concurrency Control", PhD thesis, Johns Hopkins University, 2006.
- K. Thompson, "Regular Expression Search Algorithm", CACM 11(6), 1968.
- R. Cox, "Regular Expression Matching: the Virtual Machine Approach", 2009(웹 문서).
- B. Ford, "Parsing Expression Grammars: A Recognition-Based Syntactic Foundation", POPL 2004.
- R. Ierusalimschy, "A Text Pattern-Matching Tool Based on Parsing Expression Grammars", Software: Practice and Experience 39(3), 2009.
- R. B. Findler, M. Felleisen, "Contracts for Higher-Order Functions", ICFP 2002.
- J. G. Siek, W. Taha, "Gradual Typing for Functional Languages", Scheme and Functional Programming Workshop, 2006.
- W. M. McKeeman, "Differential Testing for Software", Digital Technical Journal 10(1), 1998.
- B. P. Miller, L. Fredriksen, B. So, "An Empirical Study of the Reliability of UNIX Utilities", CACM 33(12), 1990.
- X. Yang, Y. Chen, E. Eide, J. Regehr, "Finding and Understanding Bugs in C Compilers", PLDI 2011.
- E. Czaplicki, "Compiler Errors for Humans", Elm 블로그, 2015-06-30.
- Rust RFC 1644, "Default and expanded errors for rustc".

저장소.

- 계약: `src/include/cyber.h`, `docs/docs.md` "libcyber." 절(`:8399` 이하), `docs/history/embedding_cli.md`.
- 결정: `docs/decisions/project_embedding_agent_loop.md`, `project_embedding_module_allowlist.md`, `project_deny_raw_ptrs.md`, `project_deny_ffi.md`, `project_capi_header_sync.md`, `project_capi_alloc_failure.md`, `project_compile_alloc_failure.md`, `project_c_mem_funcs.md`, `project_memory_limit.md`, `project_stack_limit.md`, `project_vm_interrupt.md`, `project_vm_validate.md`, `project_session_methods.md`, `project_compile_error_report.md`, `project_startup_compile_cost.md`, `project_test_leak_checks.md`, `project_std_regex.md`, `project_std_peg.md`, `project_std_random.md`, `project_std_time.md`, `project_std_path.md`, `project_std_json_toon.md`, `project_net.md`, `project_os_cmd.md`, `project_merge_sort.md`, `project_cli_doc.md`, `project_repl_*.md`, `project_fmt.md`.
- 설계: `docs/specs/2026-11-12-lsp-design.md`.
- 릴리스: `docs/releases/0.4.4.md` · `0.4.5.md` · `0.4.8.md` · `0.4.9.md` · `0.4.10.md` · `0.4.11.md` · `0.4.13.md` · `0.4.14.md` · `0.4.19.md` · `0.4.21.md` · `0.4.23.md` · `0.5.7.md` · `0.5.10.md`.
- 예제 · 테스트: `examples/libcyber/*.c`, `src/lib_test/*.zig`, `src/behavior_test.zig`, `src/test/setup.zig`, `src/tools/verify.sh`, `src/tools/alloc_fuzz/`.
- 관련 장: [05 VM 런타임](05-vm-runtime.md), [06 ownership · borrow](06-memory-ownership.md), [07 코루틴과 동시성](07-coroutines-concurrency.md), [09 에이전트 루프와 로드맵](09-agent-loop-and-roadmap.md), [10 발견 표](10-findings-register.md).
