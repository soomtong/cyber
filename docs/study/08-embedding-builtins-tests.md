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

> 기준: 커밋 `adade453`(Release 0.5.13, 2026-12-22). 줄 번호는 모두 이 커밋 기준이다. 옛 판은 `c2e4dbd0`(0.5.10)
> 기준이었다.
> 대상 소스: `src/include/cyber.h`, `src/lib.zig`, `src/capi.zig`, `src/compiler.zig`(로더 · resolver),
> `src/sema_resolve.zig` · `src/sema_expr.zig` · `src/sema_func.zig`(`#[bind]` · deny 검사),
> `src/mir_bc.zig` · `src/bc_emit.zig` · `src/vm.c` · `src/vm.zig`(`CALL_HOST` · `CHK_ERR_SET`), `src/builtins/*`,
> `src/std/*`, `src/cli.zig`, `src/lsp/`, `build.zig`, `build.zig.zon`,
> `src/behavior_test.zig`, `src/test/setup.zig`, `src/test_runner.zig`, `src/unit_test_runner.zig`, `src/lib_test/*`,
> `src/tools/verify.sh`, `.github/workflows/pr-build.yml`.
> 실행 확인: macOS aarch64의 CLI(`zig build cli -Doptimize=ReleaseSafe`)와
> 라이브러리(`zig build lib -Doptimize=ReleaseSafe`). 둘 다 `adade453`에서 빌드했고 C 호스트는 `zig cc`로 링크했다.
> CLI 실험(E1 ~ E3, E7의 CLI 쪽, E9)은 Linux aarch64(musl, 정적, docker `alpine`) CLI로도 다시 돌렸다. C 호스트 실험(E4
> ~ E8)의 Linux 실행은 0.5.10 판의 기록이고 0.5.13에서 다시 돌리지 않았다.
> `예제로 보기`의 예제는 배포된 0.5.13 Linux x86_64(glibc) 바이너리와 `adade453`의 `libcyber.a`로 돌렸다.
> 본문에서 "실행 확인"은 0.5.13 바이너리로 돌린 것, "회귀 시험 확인"은 시험이 `adade453`에 있고 그 커밋의
> `zig build behavior-test` · `lib-test`가 통과한 것, "코드 판독"은 소스만 읽은 것이다.
> 선행: [05 VM 런타임](05-vm-runtime.md)(checkpoint · fuel), [06 ownership · borrow](06-memory-ownership.md)(인자 소유
> 규약), [07 코루틴과 동시성](07-coroutines-concurrency.md)(`CL_AWAIT`, timer).

## 1. 한줄 요약

Cyber는 Lua 계열의 "프로세스 안 인터프리터 + C API"로 임베딩된다. 다만 값이 타입이 정해진 8바이트 슬롯이라, Lua의 가상
스택 대신 "선언(`#[bind]`)이 정한 슬롯 배치를 호스트가 순서대로 읽는" 규약을 쓴다. 신뢰하지 않는 스크립트의 권한은
프로세스 격리가 아니라 컴파일 타임 거부(`deny_raw_ptrs` · `deny_spawn` · `deny_ffi`)와 resolver 허용 표로 줄인다. 표준
라이브러리는 같은 `#[bind]` 규약 위에 Cyber 소스로 쓰여 실행 파일에 내장된다. 실행할 때마다 소스에서 컴파일되지만,
0.5.10부터는 닿은 함수 본문만 검사하고 생성한다. 건전성은 증명하지 않는다. 대신 기대 출력, 기대 오류, 누수 0 불변식을
가진 1,739개 behavior 케이스와 할당 실패 퍼즈, 세 OS의 CI로 구멍을 좁혀 간다.

## 2. 이 장이 다루는 설계 문제

임베딩 언어는 네 가지 경계를 설계해야 한다.

1. 값의 경계. 호스트와 스크립트가 값을 어떻게 주고받고, ownership은 누가 갖는가. Lua는 가상 스택에 동적 값을
   push/pop하고 GC가 lifetime을 관리하며, 호스트가 오래 붙들 값은 registry에 넣는다. CPython C API는 `PyObject*`와 수동
   참조 계수(new/borrowed reference 규약)를 쓴다. QuickJS는 `JSValue`와 `JS_FreeValue`를 쓰고, V8은 `HandleScope` 안의
   `Local<T>`와 `Persistent<T>`를 쓴다. 이들은 모두 게스트의 값이 동적 타입이다. 경계의 한쪽이라도 정적 타입이면 타입
   정보가 경계 어디에 실리는가가 문제가 된다.
   - 호스트만 정적인 경우에는 호스트 언어의 타입에서 변환 코드를 만든다. mlua는 `FromLua`/`IntoLua` trait를 쓰고, Rhai의
     `register_fn`은 Rust 함수 서명에서 `Dynamic` 변환을 끌어낸다. Lua와 Rhai 자체는 동적 타입이다.
   - 게스트가 정적인 경우에는 양쪽이 공유하는 인터페이스 기술이 정본이 된다(Wasm component model의 WIT).
2. 오류와 대기의 경계. 스크립트의 실패(컴파일 오류, panic, 중단)를 호스트에 어떻게 알리고, 호스트의 느린 작업(사용자
   승인, 네트워크)을 스크립트가 어떻게 기다리는가. Lua는 `lua_yield`/`lua_resume`으로 코루틴을 C 경계 밖으로 내보내지만,
   C 함수 안에서는 continuation 함수(`lua_yieldk`, 5.2)가 필요하다. JS 엔진은 promise job을 queue에 쌓고, 그 queue를
   비우는 시점을 호스트와 나눈다. QuickJS에서는 호스트가 `JS_ExecutePendingJob`을 부른다. V8은 기본
   정책(`MicrotasksPolicy::kAuto`)에서 script call depth가 0으로 돌아올 때 microtask queue를 스스로 비운다. 다만 timer ·
   I/O 같은 macrotask의 event loop는 embedder가 돌린다.
3. 권한의 경계. 신뢰하지 않는 코드가 할 수 있는 일을 무엇으로 제한하는가. 선택지는 다음과 같다.
   - (a) 프로세스 · 주소 공간 격리: Wasm 선형 메모리, V8 isolate를 별도 프로세스에 두는 것.
   - (b) 런타임 권한 검사: Deno의 `--allow-read` 등 flag.
   - (c) capability 전달: WASI, object-capability.
   - (d) 언어 표면 축소: Lua에서 `io` · `os` 라이브러리를 열지 않는 것.
4. 자원의 경계. 시간(fuel, interrupt), 스택, 메모리의 상한을 어떻게 두고 할당 실패를 어떻게 다루는가. Wasmtime은 fuel과
   epoch interruption, `ResourceLimiter`를 둔다. Lua는 `lua_Alloc` 하나로 할당을 호스트에 넘기고, mlua는 그 위에 메모리
   한도를 얹는다. V8은 `TerminateExecution`을 다른 스레드에서 부른다.

여기에 언어 쪽 문제가 둘 더 붙는다. 첫째, 표준 라이브러리를 그 언어 자신으로 쓸 때(dogfooding) 실행할 때마다 드는 컴파일
비용을 어떻게 줄이는가. V8 startup snapshot, Lua의 precompiled chunk, Python의 `.pyc`가 이 문제를 다룬다. 둘째, 증명
없는 언어 구현에서 건전성의 회귀를 무엇으로 막는가. golden test, differential testing, fuzzing, Rust의 ui/compile-fail
테스트가 이 문제를 다룬다.

## 3. 이론적 배경과 계보

임베딩 언어. Ousterhout의 Tcl("Tcl: An Embeddable Command Language", USENIX Winter 1990)은 응용 프로그램마다 따로 만들던
명령 언어를 라이브러리 하나로 묶자는 제안이었고, 호스트가 C 함수를 명령으로 등록하는 모양을 정했다. Ierusalimschy · de
Figueiredo · Celes의 Lua("Lua: An Extensible Extension Language", Software: Practice and Experience 26(6), 1996)는
그것을 가상 스택 기반 C API로 다듬었다. "Passing a Language through the Eye of a Needle"(ACM Queue 9(5), 2011; CACM
54(7), 2011에 재수록)은 C API가 GC 경계, 오류(`longjmp`), 코루틴과 맞물리는 방식을 정리했다.

Cyber의 C API(`cyber.h`)는 이 계보에 있지만 가상 스택을 두지 않는다. 값이 정적 타입 슬롯이라, 호스트 함수의 인자는
선언이 정한 순서와 크기로 프레임에 놓인다. 호스트는 그것을 `cl_thread_int` · `cl_thread_str` 등으로 차례로
읽는다(4.3절). lifetime은 GC가 아니라 컴파일러가 넣는 retain/release와 06장의 소유 규약이 정하고, 호스트가 그 규약을
지킨다.

capability. Dennis & Van Horn("Programming Semantics for Multiprogrammed Computations", CACM 9(3), 1966)은
capability라는 말을 들였다. computation마다 C-list(capability list)가 있고, 그 항목 하나가 객체를 가리키는 포인터와 그
객체에 허용된 동작의 표시를 함께 담는다. C-list는 supervisor만 고칠 수 있으므로 프로그램이 항목을 지어낼 수 없다. 뒤의
문헌이 이것을 "위조 불가능한 토큰"으로 요약한다. Miller의 박사 논문("Robust Composition", Johns Hopkins University,
2006)은 이것을 언어 수준의 object-capability 모델로 옮겼다. 참조를 가진 것만 권한을 갖고, ambient authority(전역에서
누구나 닿는 권한)를 없앤다는 규칙이다.

현대의 사례는 WASI다. preview 1은 호스트가 미리 열어 준 디렉터리의 file descriptor에서만 경로를 풀 수 있게 했다. WASI
0.2(2024-01, component model 위로 옮김)는 WIT의 import와 resource handle로 같은 것을 표현한다. 반대 방향의 사례는 Deno의
`--allow-read` 계열 flag다. 권한이 값이 아니라 프로세스(또는 권한을 줄여 띄운 Worker) 단위의 설정이고 런타임 op이 그것을
검사하므로, 그 안의 모든 코드에 ambient하다.

Cyber는 이 가운데 capability를 고르지 않았다. 권한은 VM의 eval 설정 flag(`deny_*`)와 resolver가 거르는 모듈 이름 표로
정해지고, 스크립트 안에서 권한이 값으로 전달되지 않는다. 따라서 이 장은 Cyber의 장치를 "capability-based"나
"sandbox"라고 부르지 않는다. 스크립트는 호스트와 같은 주소 공간에서 돌고, 장치는 컴파일 타임에 표면을 깎는 deny-list와
import allowlist의 혼합이다(4.5절).

FFI. 외부 함수를 부르는 방식은 둘이다. 하나는 libffi처럼 런타임에 호출 규약을 해석하는 방식이고, 다른 하나는 서명마다
접착 코드(trampoline)를 미리 또는 그때 컴파일하는 방식이다. Cyber는 후자를 TinyCC(`libtcc`)로 한다. `#[extern]` 선언을
모아 C 소스를 만들고 메모리에서 컴파일해 묶는다(`src/cgen.zig`의 FFI 쪽, `src/builtins/c.zig`). 0.4.19에 C
백엔드(`-tcc`, `-cc`)를 지울 때 이 부분만 남겼다(`docs/releases/0.4.19.md` "C 백엔드를 삭제했다").

0.5.11은 여기에 첫째 방식의 변형을 더했다. 흔한 서명(정수 · `bool` · 포인터 · `float` 인자 8개까지, `float`이 끼면
3개까지)은 실행 파일에 미리 들어 있는 고정 trampoline 풀로 부른다(`src/builtins/ffi_tramp.zig`). 풀의 슬롯마다 C 함수
주소와 인자 넓히기 규칙을 적는다. 그 밖의 서명(구조체 값, `f32`, 가변 인자, C가 부르는 본문 있는 extern, extern 함수
포인터)만 TinyCC로 간다(`src/builtins/c.zig:293-333`). 표준 모듈이 쓰는 서명은 모두 trampoline이라 보통의 스크립트는
TinyCC를 띄우지 않는다(`docs/releases/0.5.11.md` "extern 바인딩의 시작 비용").

표준 라이브러리 알고리즘. `regex`는 Thompson의 NFA 시뮬레이션("Regular Expression Search Algorithm", CACM 11(6), 1968)을
캡처 슬롯과 스레드 우선순위로 확장한 Pike VM이다. 이 이름은 Cox가 "Regular Expression Matching: the Virtual Machine
Approach"(2009, 웹 문서)에서 Rob Pike의 구현에 붙여 쓴 것이다. 검색 한 번이 O(m · n)이고, 그 상한을 지키려고
backreference와 look-around를 받지 않는다. Cox의 글은 Pike VM에 backreference를 얹을 수는 있지만, 같은 pc의 스레드를
합치는 가지치기가 깨져 상태 수가 지수로 는다고 적는다.

`peg`는 Ford의 PEG("Parsing Expression Grammars: A Recognition-Based Syntactic Foundation", POPL 2004)를 Ierusalimschy의
LPeg parsing machine("A Text Pattern-Matching Tool Based on Parsing Expression Grammars", SP&E 39(3), 2009)으로
실행한다. 정렬은 안정 merge sort(0.5.3, `docs/decisions/project_merge_sort.md`)이고, `Map`의 문자열 해시는
Wyhash다(`project_map_str_hash.md`).

테스트. golden(snapshot) 테스트는 기대 출력을 파일로 고정해 비교하는 관행이다. McKeeman("Differential Testing for
Software", Digital Technical Journal 10(1), 1998)은 같은 명세의 구현 여럿을 같은 입력에 돌려 차이를 버그 후보로 삼는
방법을 정리했다. Miller · Fredriksen · So("An Empirical Study of the Reliability of UNIX Utilities", CACM 33(12),
1990)는 무작위 입력으로 유틸리티를 죽이는 fuzzing을 처음 체계적으로 보고했다. Yang · Chen · Eide · Regehr("Finding and
Understanding Bugs in C Compilers", PLDI 2011, Csmith)는 이 둘을 결합해 컴파일러를 겨냥했다.

Cyber는 golden 테스트(`--cytest: pass|error|panic`)를 주력으로 한다. 할당 실패 퍼즈와 `regex` · `peg` · `time`의
differential fuzz(Python · 기준 구현과 비교, `src/tools/*_fuzz_*`)는 보조다. 그리고 "케이스가 끝났을 때 살아 있는 객체
0, 새는 블록 0"이라는 불변식을 모든 케이스에 건다(4.11절).

진단. Czaplicki의 "Compiler Errors for Humans"(Elm 블로그, 2015)와 Rust RFC 1644("Default and expanded errors for
rustc")는 오류 문구가 무엇이 틀렸는지만이 아니라 어떻게 고치는지를 말해야 한다는 전통을 만들었다. Cyber는 0.4.11 ·
0.4.12에서 같은 정책을 들였다. 4.5절의 deny 문구가 대안을 말하는 것이 그 예다. 다만 문구의 독자가 사람만이 아니라
LLM이라는 점이 다르다(09장).

이 계보들에서 Cyber가 고른 자리를 2절의 경계에 맞춰 놓으면 이렇다. 4절은 이 순서로 구현을 따라간다.

- 값의 경계에서는 Lua의 가상 스택과 동적 태그를 버리고 선언이 정한 슬롯 배치를 골랐다. 얻은 것은 변환 없는 경계이고 잃은
  것은 경계의 타입 검사다(4.3절).
- 권한의 경계에서는 주소 공간 격리와 capability 전달을 버리고 컴파일 타임 표면 축소와 import allowlist를 골랐다. 구현이
  작고 런타임 비용이 없다. 대신 표면이 늘 때마다 표와 검사를 사람이 넓혀야 하고, 빠진 자리가 곧 구멍이다. 4.5절의
  `meta.load`는 0.5.10까지 그런 구멍이었고 0.5.11이 닫았다.
- 표준 라이브러리에서는 snapshot과 바이트코드 캐시를 버리고 내장 소스와 지연 본문을 골랐다. 직렬화 형식 없이 시작 비용을
  줄이지만, "닿지 않은 본문은 검사하지 않는다"는 비단조성을 떠안았다(4.9절).
- 건전성에서는 증명 대신 golden 테스트와 누수 0 불변식을 골랐다. 그것이 닿지 않는 범위가 8절의 과제다.

## 4. Cyber의 메커니즘

### 4.1 전체 그림

```
 호스트 (C / Zig)                                  libcyber
 ───────────────                                  ────────────────────────────────────────────────────
 cl_vm_init / initx / init_mem ─────────────────▶ VM.init: Compiler, main Thread, 심볼 표   (src/lib.zig:25-84)
 cl_vm_set_resolver / loader / printer ─────────▶ 함수 포인터 저장
 cl_vm_set_fuel / stack_limit / memory_limit ──▶ Thread.c.fuel, 스택 상한, MemAccount 한도
 cl_vm_evalx(uri, src, CLEvalConfig, &res) ─────▶ VM.eval
                                                    ├ resolver("core", curUri=main)          (src/compiler.zig:1030)
                                                    ├ loader(mod, uri) -> 소스 + cl_mod_add_func 표
                                                    ├ parse → sema(deny 검사 · #[bind] 연결) → 트리 IR → MIR → 바이트코드
                                                    └ execBytecode (src/vm.c)
 CLRet host_fn(CLThread*) ◀──────────────────────── CALL_HOST                                (src/vm.c:998)
 CL_AWAIT ◀─────────────────────────────────────── 미완료 Future를 root가 await               (07장)
 cl_vm_resume / abandon / next_timer / wait ────▶ 멈춘 eval 이어 가기
 cl_vm_compile_error / compile_report ◀──────────── 구조화된 컴파일 오류(오류 복구 시 여러 개)
 cl_vm_interrupt (아무 스레드) ─────────────────▶ *t->c.interrupt = 1 → 다음 CHECKPOINT
```

공개 표면은 `cyber.h`의 함수 선언 166개다(`rg`로 센 값. 0.4.2 장은 113개, 0.5.10은 154개였다). 0.5.10 뒤에 늘어난 것은
12개다.

- 새 표준 모듈의 `cl_mod_bind_*` 9개(`encoding` · `hash` · `url` · `term` · `glob` · `csv` · `binary` · `compress` ·
  `toml`)
- `cl_vm_wait` · `cl_mod_std`(0.5.11)
- `cl_thread_add_cleanup`(0.5.13)

결과 코드는 일곱 가지다: `CL_SUCCESS`, `CL_AWAIT`, `CL_ERROR_COMPILE`, `CL_ERROR_PANIC`, `CL_ERROR_UNKNOWN`,
`CL_ERROR_INTERRUPT`, `CL_ERROR_SUSPENDED`(`src/include/cyber.h:42-52`). Zig 쪽 오류를 이 코드로 바꾸는 표는
`src/lib.zig:303-315`의 `evalResultCode` 하나다.

```zig
// src/lib.zig:331-339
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

`src/capi.zig`는 C 쪽이 아니라 Zig 쪽의 얇은 래퍼다(`src/capi.zig`, 505줄). `@cImport`한 `cyber.h`(`cyber_c`)의 타입을
Zig 이름으로 다시 내보낸다(`C.EvalConfig`, `C.BindFunc`). CLI, LSP, 테스트 하네스가 Zig에서 C API를 부를 때 이것을 쓴다.
즉 Cyber 자신의 도구들이 C ABI의 첫 사용자다(4.10절).

Zig 쪽에 미러 구조체가 없으므로 헤더의 구조체 배치가 곧 ABI다. `CLEvalConfig` 끝에 `deny_spawn`(0.4.11),
`deny_ffi`(0.4.23)가 붙을 때마다 릴리스 노트는 "호스트는 다시 컴파일해야 한다"고 적었다. 1.0 전이라 깨지는 변경을
허용하는 정책이다. 버전 필드나 크기 필드로 구조체를 확장 가능하게 만드는 Win32 · Vulkan식 장치(`cbSize`,
`sType`/`pNext`)는 없다. 0.5.11 ~ 0.5.13은 함수만 더했고 `CLEvalConfig`의 배치는 0.5.10과 같다(`cyber.h:285-308`).

### 4.2 VM 수명과 세션

VM을 만드는 함수는 셋이다.

- `cl_vm_init`: malloc을 쓴다.
- `cl_vm_initx(CLAllocator)`: Zig `std.mem.Allocator` 배치의 할당자를 받는다.
- `cl_vm_init_mem(CLMemFuncs)`: C 호스트의 `alloc(ctx, size, align)` · `free(ctx, ptr, size, align)`을
  받는다(`src/include/cyber.h:355`).

`free`는 할당 때의 크기와 정렬을 돌려받는다. Zig 할당자 인터페이스가 이미 그 둘을 쥐고 있어 비용이 없기 때문이다. 그래서
호스트는 블록 머리에 크기를 적지 않고 크기별 풀을 만들 수 있다(`docs/decisions/project_c_mem_funcs.md` 결정 2).
`realloc`은 두지 않았다.

세 함수 모두 할당에 실패하면 `NULL`을 돌려주고, 그때까지 받은 블록을 모두 돌려준다(0.4.23,
`project_capi_alloc_failure.md`). Lua의 `lua_newstate`가 메모리 부족에 `NULL`을 돌려주는 것과 같은 선택이다(5.2 매뉴얼).
결정 문서는 QuickJS의 `JS_NewRuntime`과 wasmtime C API의 생성 함수도 같다고 적었으나, 이 장에서는 그 둘의 원문을
확인하지 못했다.

같은 VM에서 eval을 반복하면 core와 이미 올라온 모듈 chunk는 재사용되고 main chunk만 새로 만든다. 상태를 보존할지는
`CLEvalConfig.persist_main`이 정한다. 켜면 main의 지역 변수, 함수, `use`가 다음 eval로 넘어간다. 헤더가 적은 세션 규칙은
다음과 같다(0.5.10과 같다). 6절의 `host_policy` 실험이 이를 실행으로 보인다.

| 사건 | 지역 변수 | 선언 · `use` | 근거 |
|---|---|---|---|
| 뒤 eval의 컴파일 오류 | 유지 | 유지 | `cyber.h:441-446` `cl_vm_reset_pending` 주석, 0.4.11 F-131 |
| panic · interrupt · `cl_vm_abandon` | 버림 | 유지 | `docs/docs.md` "Session reset." |
| VM의 첫 컴파일(reset 뒤의 첫 컴파일 포함) 실패, 컴파일러 안의 할당 실패, main 지역 변수를 다음 eval로 옮기다 난 할당 실패 | 버림 | 버림(reset 대기) | `cl_vm_reset_pending`이 true |
| `cl_vm_compile` | 버림 | 버림(먼저 reset) | `cyber.h` `cl_vm_compile` 주석 |
| `cl_vm_validate` | 보임, 남기지 않음 | 보임, 남기지 않음 | `project_vm_validate.md`(0.4.4, F-05) |

힙 값을 담은 전역 변수는 이 표에 들지 않는다. 0.5.13은 `persist_main`에서도 eval이 끝날 때마다 전역 변수를 소멸하므로,
다음 eval이 그 값을 쓰면 use-after-free다(10장 N-134, 0.5.13 뒤 고침). 고친 뒤에는 세션이 끝날 때까지 살고, panic은 지역
변수처럼 그 값을 버린다.

`cl_vm_reset_pending`(0.4.11)은 "지금 세션이 날아갔는가"를 호스트가 물을 수 있게 한 것이다. 이것이 없으면 호스트는
LLM에게 "앞 턴의 변수가 사라졌다"고 알릴 수 없었다.

panic이 지역 변수를 버리는 것은 설계 결정이다. panic은 힙을 통째로 쓸어 내므로(05장, `freeHeapPages`) 그 힙을 가리키던
지역 슬롯을 살릴 수 없다. 그 sweep에서는 `@deinit`이 불리지 않으므로 호스트 쪽 자원은 따로 등록한다.
`cl_vm_add_cleanup`(0.4.21)을 쓰고, spawn 스레드의 값이면 `cl_thread_add_cleanup`(0.5.13)을 쓴다(4.7절).

결과 값은 `fn main() -> T`의 반환 값이거나, `persist_main` eval의 마지막 맨 표현식이다(`cyber.h:448-460`). 값은 VM이
소유하고 다음 eval · reset · deinit · `cl_vm_release_result`까지 유효하다(0.4.9). 0.4.2 장이 "마지막 표현식은 값이
아니다"라고 적은 문제(F-52)는 0.4.x에서 이 두 경로로 정리됐다.

#### 예제로 보기: 최소 호스트와 세션 규칙

위 표의 두 행(뒤 eval의 컴파일 오류, panic)과 결과 값을 파일 하나로 확인한다. 이 장의 C 예제는 모두 완결된 파일이고 다음
명령으로 만든다. `<lib>`는 `zig build lib -Doptimize=ReleaseSafe --prefix <lib>`의 산출물이다.

```sh
zig cc -O1 -o x08_host_min x08_host_min.c -I<lib>/include <lib>/lib/libcyber.a
```

`examples/libcyber/*.c`의 머리 주석은 "any C compiler"라고 적지만, 이 절을 돌린 Linux x86_64의 `libcyber.a`를 `gcc`로
링크하면 'undefined reference to `__zig_probe_stack`'로 실패했다. 그 심볼은 Zig의 compiler_rt에 있고 `zig cc`는 그것을
스스로 링크한다.

```c
// x08_host_min.c
#include <stdio.h>
#include <stdint.h>
#include <stdbool.h>
#include "cyber.h"

static void printer(CLThread* t, CLBytes s) {
    (void)t;
    fwrite(s.ptr, 1, s.len, stdout);
}

static void turn(CLVM* vm, CLEvalConfig cfg, char* src) {
    CLEvalResult res;
    CLResultCode code = cl_vm_evalx(vm, CL_BYTES("main"), CL_BYTES(src), cfg, &res);
    CLBytes name = clResultName(code);
    printf("[%.*s] ", (int)name.len, name.ptr);
    if (code == CL_SUCCESS) {
        if (res.res_t == CL_TYPE_I64) {
            printf("value = %lld\n", (long long)*(int64_t*)res.res);
        } else {
            printf("%s\n", res.res_t == CL_TYPE_VOID ? "no value" : "a value of another type");
        }
    } else if (code == CL_ERROR_COMPILE) {
        CLCompileError e;
        cl_vm_compile_error(vm, &e);
        printf("%u:%u+%u %.*s\n", e.line + 1, e.col + 1, e.len, (int)e.msg.len, e.msg.ptr);
    } else {
        CLBytes s = cl_thread_panic_summary(cl_vm_main_thread(vm));
        printf("%.*s", (int)s.len, s.ptr);
        cl_vm_freeb(vm, s);
    }
}

int main(void) {
    CLVM* vm = cl_vm_init();
    if (vm == NULL) return 1;
    cl_vm_set_printer(vm, printer);
    CLEvalConfig cfg = clDefaultEvalConfig();
    cfg.persist_main = true;

    turn(vm, cfg, "x := 40\nfn twice(n int) -> int:\n    return n * 2\n");
    turn(vm, cfg, "x + 2");                      // a bare last expression is the value
    turn(vm, cfg, "y := x\nprint(x.length)\n");  // a compile error keeps the session
    turn(vm, cfg, "x\n");
    turn(vm, cfg, "x = 7\npanic('boom')\n");     // a panic drops the locals
    turn(vm, cfg, "x\n");
    turn(vm, cfg, "twice(21)\n");                // and keeps the declarations
    cl_vm_release_result(vm);
    printf("live objects: %zu\n", cl_thread_count_objects(cl_vm_main_thread(vm)));
    cl_vm_deinit(vm);
    return 0;
}
```

```
[Success] no value
[Success] value = 42
[CompileError] 2:9+6 Field `length` does not exist in `int`.
[Success] value = 40
[PanicError] panic: boom

main:2:1 main:
panic('boom')
^
[CompileError] 1:1+1 Undeclared variable `x`.
[Success] value = 42
live objects: 0
exit=0
```

턴마다 상태가 이렇게 움직인다.

| 턴 | 결과 | 지역 변수 `x` | 함수 `twice` |
|---|---|---|---|
| 1 `x := 40`, `fn twice` | Success | 40, `copyMainLocalSaves`가 VM 버퍼로 옮김 | 등록 |
| 2 `x + 2` | 값 42 | 40 | |
| 3 `y := x`, `x.length` | 컴파일 오류, 실행 전 | 40 | |
| 4 `x` | 값 40 | 40 | |
| 5 `x = 7`, `panic` | panic, `x = 7`은 실행됨 | 없음 | 남음 |
| 6 `x` | 'Undeclared variable `x`.' | 없음 | 남음 |
| 7 `twice(21)` | 값 42 | 없음 | 남음 |

3턴과 5턴의 차이가 세션 규칙의 뼈대다. 3턴에서는 `y := x`가 앞줄에 있어도 아무것도 실행되지 않았다. 컴파일이 eval 전체에
대해 먼저 끝나므로 "반쯤 실행된 컴파일 오류"가 없다. 5턴은 이미 돌던 프로그램의 실패다. 힙이 통째로 비워지므로 `x`를
40으로 되돌리지 않고 변수를 없앤다. 실패한 턴을 트랜잭션처럼 되감는 설계(앞 값의 복사본을 두고 panic에 복원)도
가능하지만, 턴마다 지역 변수가 가리키는 힙까지 복사해야 한다.

C 쪽에서 볼 것은 셋이다.

- `CLCompileError`의 `line` · `col`은 0부터라 사람에게 보일 때 1을 더한다.
- `clResultName`의 문자열과 `CLCompileError.msg`는 빌린 것이고, `cl_thread_panic_summary`의 결과는 호스트가
  `cl_vm_freeb`로 놓는다.
- 결과 값의 타입은 `res_t`로만 알 수 있다. 태그 없는 슬롯이라, `CL_TYPE_I64`인지 보지 않고 `*(int64_t*)res.res`를 읽으면
  `str`의 포인터를 정수로 읽게 된다.

### 4.3 호스트 함수: `#[bind]`에서 `CALL_HOST`까지

경로의 골격은 0.4.2와 같고, 세 곳이 바뀌었다. 인자 읽기 순서, 오류 집합 검사, 할당 실패 표시다. 0.5.12부터 바이트코드는
트리 IR에서 바로 나오지 않고 MIR을 거친다(04장). 그래서 호출 명령을 내는 자리가 옛 `bc_gen.zig`(0.5.13에서 삭제)에서
`mir_bc.zig`의 `genCall`과 방출기 `bc_emit.zig`로 옮겨 갔다. 나오는 명령과 VM 쪽은 같다.

```
 loader 콜백                                 모듈 소스
 cl_mod_add_func(mod, "check", fn)          #[bind] fn check(name str) -> Err
   → chunk.host_funcs["check"]                 │ sema: resolveHostBindFunc (src/sema_resolve.zig:908)
                                               │   이름 = #[bind='..'] 문자열 또는 writeFuncName의 한정 이름
                                               │   host_funcs에 없으면 fallback_bind_func, 그것도 없으면
                                               │   'Failed to load the host function `check`. The host does not provide it.'
                                               ▼
                                            func.type = .hostFunc
                                               │ mir_bc.genCall (src/mir_bc.zig:2179) → bc_emit.pushCall (src/bc_emit.zig:1361-1370)
                                               ▼
                                            .call_host base, <함수 포인터 u48 즉시값>
                                            .chk_err_set ret, ...     ← 반환 타입이 닫힌 error set일 때만 (mir_bc.zig:2234-2248)
 ─────────────────────────────────────────────────────────────────────────────────────────
 실행: CASE(CALL_HOST) (src/vm.c:998-1050)
   fp = stack + base; stack[base..base+2] = {hostcallinfo, pc, stack}
   fp_end = stack + base + 4          ← 매개변수 읽기의 시작
   res = fn(t); stack = t->c.stack_ptr + fp_off   ← 호스트 함수가 VM을 다시 돌려 스택이 옮겨졌을 수 있다 (0.5.13, C 콜백)
   host_alloc_failed면 res = zHostCallResult(t, res)   ← 값 생성 실패를 panic으로 (0.4.23)
   RET_AWAIT / RET_FIBER_AWAIT / 0이 아니면 RES_PANIC
   호출 중에 interrupt · fuel 소진이 왔으면 결과를 쓰기 전에 RES_INTERRUPT (0.5.13)
```

```zig
// src/sema_resolve.zig:908-924
pub fn resolveHostBindFunc(c: *cy.Chunk, func: *cy.Func, host_attr: *ast.Attribute) !C.BindFunc {
    const src_c = c.compiler.chunks.items[func.src()];
    const host_name = try host_attr.getString();
    ...
    return src_c.host_funcs.get(bind_name) orelse {
        return src_c.fallback_bind_func orelse {
            return c.reportErrorFmt("Failed to load the host function `{}`. The host does not provide it.", &.{v(bind_name)}, @ptrCast(func.decl));
        };
    };
}
```

설계상 읽을 점.

- 호스트 함수 표는 선언된 chunk의 것이다(`func.src()`). main chunk는 loader를 거치지 않으므로 표가 비어 있다. 그래서
  스크립트가 `#[bind] fn foo()`를 써도 호스트 함수에 닿지 않는다. 이 언어의 FFI 권한 경계 가운데 구조적인 것은 표가 모듈
  단위라는 이 점이 유일하다.
- 함수 포인터가 바이트코드의 즉시값으로 박힌다(`setOpArgU48`). 그래서 바이트코드는 같은 프로세스 안에서만 의미가 있다.
  직렬화나 스냅샷을 하려면 이 점 하나만으로도 relocation 표가 필요하다(4.9절, 8절).
- 매개변수 읽기 순서. 0.4.2까지는 `cl_thread_ret`이 `fp_end`를 초기화했으므로 호스트가 반드시 그것부터 불러야 했다.
  0.4.11(F-133)에서 `CALL_HOST`가 직접 `fp_end = stack + base + 4`를 놓게 됐다(`src/vm.c:1014`). 0.4.11의 F-137은 함수
  값 · trait · union 경로를 같은 규칙으로 맞췄다(`src/thread.zig:1179-1188` `enterHostFrame`). 지금 규칙은
  "`cl_thread_ret`은 매개변수 앞이나 뒤 어디서나, 사이에서는 안 된다(그러면 읽기가 처음으로
  돌아간다)"다(`cyber.h:1015-1021`, `src/thread.zig:1038-1047`). `host_bind.c`의 `close_`가 매개변수를 먼저 읽고
  `cl_thread_ret(t, 0)`을 뒤에 부르는 예다.
- 타입 검사가 없다. 호스트가 선언과 다른 접근자를 쓰면 다른 매개변수의 바이트를 읽는다. 헤더가 이를 명시한다. Wasm
  component model은 WIT로 경계의 타입을 기계로 검사한다. 반면 Cyber의 경계 타입 정보는 소스 문자열(`#[bind]` 선언)에
  있고, 그 문자열과 C 코드를 맞추는 것은 사람의 책임이다.

소유 규약은 06장의 `ownOrManageArg`(`src/sema_func.zig`) 하나로 정해진다. 호출자가 빌려 주는 타입
(`Type.lentByCaller`: `^T`, 함수 값, `str`)은 호출자가 관리하고, 그 밖(`[]T`, 관리 필드가 있는 struct)은 복사본을
피호출자가 소유한다. 호스트 함수도 피호출자이므로 값으로 받은 `str`은 놓지 않고, `[]T`는 `cl_slice_deinit`로 놓는다.
`str`이 빌려 주는 타입이 된 것은 0.5.17 개발 중이다(`docs/decisions/project_param_borrow.md`). 그 전에는 `str`도
`cl_str_deinit`로 놓았다. 빌리기만 하려면 매개변수를 `[&]T`(span)로 선언한다.

CPython C API에서는 함수마다 문서가 인자와 반환을 borrowed reference · new(strong) reference · stolen reference 가운데
하나로 정하고, 호스트가 그 문서를 따른다. Cyber에서는 `#[bind]` 선언의 매개변수 타입이 같은 구분을 정한다. 정본이
문서에서 선언으로 옮겨 갔을 뿐 C 쪽을 검사하는 것은 없다. 그래서 잘못 쓰면 누수(놓지 않음)나 이중 해제(빌린 것을 놓음)가
되는 구조는 같다.

오류 집합의 경계 검사(0.5.7). Cyber의 typed error set은 런타임 표현이 그냥 `error` 값이다(02장). 닫힌 집합 `E`에 대한
`switch`가 모든 이름을 다루면 컴파일러는 `else`가 없어도 통과시킨다. 그런데 호스트 C 코드는 집합을 모른다. 그래서 반환
타입이 `E` 또는 `E!T`인 `#[bind]` 함수의 직접 호출 뒤에 `chk_err_set` 명령이 붙는다. 0.5.11부터는 함수 값 · 함수 union ·
trait를 거친 호출 뒤에도 붙는다.

```zig
// src/bc_emit.zig:504-524
/// A `#[bind]` function that returns an error set (`-> E`) or a result with one (`-> E!T`): the compiler trusts
/// the names of the set (`switch` without `else`), which the host code may not keep to. `chk_err_set` checks the
/// error after the call and panics for a name outside the set. A success only compares the tag.
pub fn push_chk_err_set(c: *Chunk, ret: Reg, func: *cy.Func, node: *ast.Node) !void {
    ...
    try c.pushFCode(.chk_err_set, &.{ ret, @intFromBool(is_result), 0, 0, 0 }, node);
    c.buf.setOpArgU48(start + 3, @intCast(@intFromPtr(func)));
}

/// `push_chk_err_set_dyn` for the result at `ret`.
pub fn push_chk_err_set_dyn_reg(c: *Chunk, ret: Reg, ret_t: *cy.Type, node: *ast.Node) !void {
    ...
    try c.pushFCode(.chk_err_set, &.{ ret, @as(u16, @intFromBool(is_result)) | 2, 0, 0, 0 }, node);
    c.buf.setOpArgU48(start + 3, @intCast(@intFromPtr(ret_t)));
}
```

붙이는 자리는 `mir_bc.zig`의 `genCall` 한 곳이다(`:2234-2248`).

- 피호출자가 정적으로 알려진 `.func`이면 `func.type == .hostFunc`일 때만 `push_chk_err_set`을 부른다.
- 함수 포인터(`.ptr`) · 함수 union(`.func_union`) · trait(`.trait`)이면 서명의 반환 타입으로
  `push_chk_err_set_dyn_reg`를 부른다. 피호출자가 host 함수인지 모르고 붙이므로, 반환이 닫힌 집합인 모든 간접 호출에
  명령 하나가 더해진다.

명령의 둘째 피연산자는 비트 둘을 쓴다. bit 0은 "결과 타입(`E!T`)"이라는 뜻이고, bit 1은 "값을 거친 호출이라 피연산자가
`*cy.Func`가 아니라 반환 `*cy.Type`"이라는 뜻이다.

`vm.c:2014-2028`의 `CHK_ERR_SET`은 `-> E!T`에서는 결과의 tag가 오류(0)일 때만, `-> E`에서는 언제나
`zCheckErrSet`(`src/vm.zig:1592-1604`)을 부른다. `E!T`의 성공 경로 비용은 비교 하나다. 다음 경우는 검사하지 않는다.

- 결과를 받는 자리가 없는 호출. `dest != null`일 때만 명령이 붙는다. 문장으로 쓴 `f('gone')`은 검사하지 않고
  `_ = f('gone')`은 검사한다. 뒤쪽은 E6의 [4]로 실행 확인했다.
- 다른 타입 안의 집합(`?E`, 필드)과 컴파일 타임 호출(`docs/releases/0.5.11.md`의 서술, 기록 인용).

이 검사의 계보는 타입 없는 쪽에서 온 값을 정적 타입 쪽 경계에서 런타임 검사로 지키는 연구들이다. Findler ·
Felleisen("Contracts for Higher-Order Functions", ICFP 2002)은 함수 값의 contract는 그 자리에서 검사할 수 없으므로
함수를 검사하는 wrapper로 감싸야 한다는 것을 보였다. Siek · Taha("Gradual Typing for Functional Languages", Scheme and
Functional Programming Workshop 2006)는 한 언어 안에서 dynamic 타입 `?`와 정적 타입이 만나는 자리에 컴파일러가 cast를
넣는 체계를 정식화했다. Cyber의 경우는 `?` 타입이 있는 gradual typing이 아니라 경계 contract 쪽이다. 타입 없는 외부 구성
요소(C 호스트)가 준 값을 선언된 타입에 맞춰 본다. 검사하는 것도 타입 전체가 아니라 error set의 소속 하나다.

0.5.10까지 검사는 직접 호출에만 있었다. 옛 `bc_gen.zig`의 조건이 `expr.func.type == .hostFunc`인 직접 호출 경로뿐이라,
함수 값 · trait를 거친 호출에는 `chk_err_set`이 생성되지 않았다. Findler · Felleisen이 다룬 higher-order 경우, 곧 값이
된 함수가 경계 검사를 벗어나는 경우가 그대로 구멍이었다. 집합 밖 이름이 `else` 없는 `switch`에 닿으면 Zig 안전 검사
'integer does not fit in destination type'으로 호스트 프로세스가 abort했다(10장 O-15, 0.5.10 판 E6의 기록).

0.5.11이 이것을 닫았다(`docs/releases/0.5.11.md` "함수 값으로 부른 `#[bind]`의 error set 검사"). 해법은 Findler ·
Felleisen식 wrapper(함수를 값으로 만들 때 검사하는 thunk로 감싸기)가 아니라 검사하는 호출 자리를 넓히는 쪽이다. 간접
호출의 서명이 닫힌 집합을 돌려주면 피호출자가 무엇이든 호출 뒤에 검사한다. 정적 타입 언어라 함수 값의 서명에 집합이 실려
있어 가능한 선택이다. 값마다 wrapper를 할당하지 않는 대신, Cyber 함수를 가리키는 함수 값 호출도 검사 명령 하나를 치른다.

panic 문구는 피호출자를 모르므로 이름 없이 'A native function called through a function value or a trait returned
`error.Gone`, which is not in `host.Err`.'다(`src/vm.zig:1620-1632`). `docs/docs.md`("`#[bind]` hooks.")도 이 문구로
바뀌었다. 6절 실험 E6이 0.5.13의 결과를 보인다.

#### 예제로 보기: 인자의 소유와 검사 없는 경계

"값으로 받은 `str`은 피호출자가 놓는다"는 규약을 어기면 무엇이 보이고, "타입 검사가 없다"는 경계에서 선언과 다르게
읽으면 무엇이 보이는가. 일부러 틀린 함수 둘(`size_leak`, `wrong`)로 본다.

```c
// x08_host_bind.c
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include <stdbool.h>
#include "cyber.h"

// `cyber.h` of 0.5.13 has no struct for `[&]T`. A span is two words, and `cl_thread_param` reads them by size.
// After 0.5.14: `CLSpan xs = cl_thread_span(t);`.
typedef struct IntSpan {
    int64_t* ptr;
    uint64_t len;
} IntSpan;

// Borrows the elements: a `[&]int` parameter is not released here.
static CLRet total(CLThread* t) {
    int64_t* ret = cl_thread_ret(t, sizeof(int64_t));
    IntSpan xs = *(IntSpan*)cl_thread_param(t, sizeof(IntSpan));
    int64_t sum = 0;
    for (uint64_t i = 0; i < xs.len; i++) sum += xs.ptr[i];
    *ret = sum;
    return CL_RET_OK;
}

// Before 0.5.17 the callee owned a by-value `str` and released it. Now the caller lends it, and this line is a double
// free.
static CLRet size_of(CLThread* t) {
    int64_t* ret = cl_thread_ret(t, sizeof(int64_t));
    CLstr s = cl_thread_str(t);
    *ret = (int64_t)cl_str_bytes(s).len;
    cl_str_deinit(t, &s);
    return CL_RET_OK;
}

// The same function without the release.
static CLRet size_leak(CLThread* t) {
    int64_t* ret = cl_thread_ret(t, sizeof(int64_t));
    CLstr s = cl_thread_str(t);
    *ret = (int64_t)cl_str_bytes(s).len;
    return CL_RET_OK;
}

// Declared `(ratio float) -> int` but read as an `int`: the bits of the float come through unchecked.
static CLRet wrong(CLThread* t) {
    int64_t* ret = cl_thread_ret(t, sizeof(int64_t));
    *ret = cl_thread_int(t);
    return CL_RET_OK;
}

// A host function fails the script, not the process.
static CLRet refuse(CLThread* t) {
    cl_thread_ret(t, 0);
    return cl_thread_ret_panic(t, CL_BYTES("host.refuse: not today"));
}

static bool loader(CLVM* vm, CLSym* mod, CLBytes uri, CLLoaderResult* out) {
    if (uri.len != 4 || memcmp(uri.ptr, "host", 4) != 0) return cl_default_loader(vm, mod, uri, out);
    cl_mod_add_func(mod, CL_BYTES("total"), CL_BIND_FUNC(total));
    cl_mod_add_func(mod, CL_BYTES("size_of"), CL_BIND_FUNC(size_of));
    cl_mod_add_func(mod, CL_BYTES("size_leak"), CL_BIND_FUNC(size_leak));
    cl_mod_add_func(mod, CL_BYTES("wrong"), CL_BIND_FUNC(wrong));
    cl_mod_add_func(mod, CL_BYTES("refuse"), CL_BIND_FUNC(refuse));
    out->src = CL_BYTES(
        "#[bind] fn total(xs [&]int) -> int\n"
        "#[bind] fn size_of(s str) -> int\n"
        "#[bind] fn size_leak(s str) -> int\n"
        "#[bind] fn wrong(ratio float) -> int\n"
        "#[bind] fn refuse()\n"
        "fn mean(xs [&]int) -> float:\n"
        "    return float(total(xs)) / float(xs.len())\n");
    out->manage_src = false;
    return true;
}

static void printer(CLThread* t, CLBytes s) {
    (void)t;
    fwrite(s.ptr, 1, s.len, stdout);
}

static void run(CLVM* vm, char* src) {
    CLEvalResult res;
    if (cl_vm_eval(vm, CL_BYTES(src), &res) != CL_SUCCESS) {
        CLBytes s = cl_vm_error_summary(vm);
        printf("%.*s", (int)s.len, s.ptr);
        cl_vm_freeb(vm, s);
    }
    cl_vm_release_result(vm);
    printf("-- live objects: %zu\n", cl_thread_count_objects(cl_vm_main_thread(vm)));
}

int main(void) {
    CLVM* vm = cl_vm_init();
    if (vm == NULL) return 1;
    cl_vm_set_printer(vm, printer);
    cl_vm_set_loader(vm, loader);

    run(vm, "use host\nxs := []int{1, 2, 4}\nprint(host.total(xs))\nprint(host.mean(xs))\n");
    run(vm, "use host\nn := 3\nprint(host.size_of('item %{n}'))\n");
    run(vm, "use host\nprint(host.wrong(1.0))\n");
    run(vm, "use host\nhost.refuse()\n");
    run(vm, "use host\nprint(host.total('abc'))\n");
    run(vm, "#[bind] fn total(xs [&]int) -> int\nprint(total({1}))\n");
    run(vm, "use host\nn := 3\nprint(host.size_leak('item %{n}'))\n");
    cl_vm_deinit(vm);
    return 0;
}
```

```
7
2.3333333333333335
-- live objects: 0
6
-- live objects: 0
4607182418800017408
-- live objects: 0
panic: host.refuse: not today

eval:2:1 main:
host.refuse()
^
-- live objects: 0
CompileError: Expected argument `[&]int`, found `str`, when calling `fn total([&]int) -> int`.

eval:2:18:
print(host.total('abc'))
                 ^~~~~
-- live objects: 0
CompileError: Failed to load the host function `total`. The host does not provide it.

eval:1:1:
#[bind] fn total(xs [&]int) -> int
^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
-- live objects: 0
6
panic: Reference cycle: 1 heap object is still alive after the program ended: `StrBuffer` x1. A cycle of `^T` references keeps it alive, and its `@deinit` did not run. Point back to a parent with an index or a key instead of a `^T`.

-- live objects: 0
exit=0
```

순서대로 읽는다.

- `total(xs)`: `[]int`를 `[&]int` 매개변수에 넘기면 컴파일러가 span을 빌려 준다. 호스트가 받는 것은 `{ptr, len}` 두
  워드이고 놓을 것이 없다. `cyber.h`에는 이 두 워드의 구조체도 접근자도 없다. `cl_thread_slice`는 값으로 받는 `[]T`(네
  워드 `CLSlice`)용이라, span에 쓰면 `ptr` 자리에서 길이를 읽는다. 이 예제의 첫 판이 그렇게 썼다가 segfault(종료 139)로
  끝났다. `src/std/*.zig`의 Zig 바인딩은 `t.param(cy.heap.Span)`을 쓰지만 C 호스트는 구조체를 직접 선언해야 했다. 0.5.14
  뒤에 `CLSpan`과 `cl_thread_span`이 생겼다(N-153).
- `mean`은 `#[bind]` 선언과 같은 모듈 소스에 쓴 보통 Cyber 함수다. 호스트는 C로 최소한만 묶고 나머지를 Cyber로 얹을 수
  있다.
- `wrong(1.0)`의 `4607182418800017408`은 `0x3FF0000000000000`, 곧 `1.0`의 IEEE 754 비트다. 선언은 `float`인데 C가
  `cl_thread_int`로 읽었고, 어느 쪽도 오류를 내지 않는다. Lua라면 `lua_tointeger`가 태그를 보고 1로 변환한다.
- 반대 방향의 검사는 있다. 스크립트가 `host.total('abc')`를 쓰면 `#[bind]` 선언에 대한 보통 타입 검사가 컴파일 오류를
  낸다. 경계에서 검사되는 것은 스크립트와 선언의 일치이지 선언과 C의 일치가 아니다.
- main에 쓴 `#[bind] fn total`은 'Failed to load the host function `total`. The host does not provide it.'다. 같은
  이름의 C 함수가 등록돼 있어도 `host` chunk의 표에 있을 뿐이고 main chunk의 표는 비어 있다(위 "호스트 함수 표는 선언된
  chunk의 것이다").
- (0.5.17 전의 동작. 지금은 `str`을 호출자가 놓으므로 `size_leak`이 맞고 `size_of`가 두 번 놓는다.) `size_leak`은
  값 `6`을 제대로 돌려준 뒤 eval이 panic으로 끝난다. 문구는 `^T` 순환을 말하지만 원인은 C 쪽의 빠진
  `cl_str_deinit`이다. `checkCycles`(`src/vm.zig:709`)는 "프로그램이 끝났는데 객체가 남았다"만 알고, 순환과 호스트의
  누수를 구별하지 못한다. 0.5.14 뒤에는 `StrBuffer`처럼 참조를 담지 않는 객체만 남으면 'Memory leak: ...'으로
  말한다(N-154). 그 검사는 `persist_main`이나 `single_run`에서는 돌지 않는다(같은 함수의 첫 줄, 코드 판독). 그래서 세션
  호스트가 같은 실수를 하면 누수가 조용히 쌓인다. 호스트 함수의 시험을 `persist_main` 없는 VM에서 한 번 돌리는 것이 이
  누수를 찾는 값싼 방법이다.

### 4.4 모듈 로더와 허용 표

모듈은 두 콜백으로 들어온다. resolver(`CLResolverFn`)는 `use`마다 불리고, 가져오는 쪽 `curUri`와 지정자 `uri`를 받아
해석된 uri를 돌려준다. loader(`CLModuleLoaderFn`)는 해석된 uri의 모듈이 처음 올라올 때 한 번 불려 소스와 호스트 함수
표를 채운다. 라이브러리 기본 loader는 24개 모듈을 안다. 0.5.10은 15개였고 0.5.11이 `encoding`부터 아홉을 더했다.

```zig
// src/compiler.zig:2500-2545 (발췌)
const mods = std.StaticStringMap(ModuleEntry).initComptime(.{
    .{"core", ...}, .{"meta", ...}, .{"math", ...}, .{"cy", ...}, .{"c", ...}, .{"io", ...}, .{"test", ...},
    .{"time", ...}, .{"json", ...}, .{"peg", ...}, .{"regex", ...}, .{"toon", ...}, .{"path", ...},
    .{"random", ...}, .{"retry", ...},
    .{"encoding", ...}, .{"hash", ...}, .{"url", ...}, .{"term", ...}, .{"glob", ...}, .{"csv", ...},
    .{"binary", ...}, .{"compress", ...}, .{"toml", ...},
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

CLI는 여기에 `libc`, `os`, `net`, `http`, `cli`와 플랫폼 모듈(`os.macos.cy` · `libc.macos.cy`, `os.linux.cy` ·
`libc.linux.cy`, `os.windows.cy` · `windows/*.cy`)을 더한다(`src/cli.zig:50-100`). 즉 파일 · 프로세스 · 네트워크는
라이브러리 기본 loader에 없다. 라이브러리 호스트가 이것을 주려면 자기 loader로 `os`를 싣고 그 결과를 스스로 책임진다.

CLI의 `os`는 bind 함수에서 `cl_mod_std`(0.5.11, `src/std/os.zig:59`)를 불러 자신을 표준 라이브러리로 표시한다. 그래야
`os.cy`가 core의 내부 함수(`@in_fiber`, `@await_fd`)를 부를 수 있다. `cl_mod_std`는 호스트가 싣는 모듈에도 열려 있지만,
그렇게 표시한 모듈은 core처럼 신뢰된다. `deny_spawn` · `deny_ffi` 검사를 면제받고, 그 모듈의 호출은 스크립트 코드를
돌리지 않는다고 가정된다(`cyber.h:1096-1101`).

기본 loader의 표와 실제로 실리는 모듈은 0.5.13에서 어긋나 있다. 새 모듈 가운데 `glob` · `hash` · `term`은 소스
첫머리에서 `use os`를 하는데(`src/std/glob.cy:2`, `hash.cy:2`, `term.cy:1`) 기본 loader에는 `os`가 없다. 그래서
라이브러리 호스트에서 `use hash`는 'Failed to load the module `os`.'로 실패한다. 오류 위치도 스크립트의 `use hash` 줄이
아니라 모듈 안(`hash:2:1`)이다(10장 N-145, `lib_plain.c`로 실행 확인. `use glob` · `use term`도 같다). `encoding` ·
`url` · `csv` · `binary` · `compress` · `toml` · `retry`는 실린다(실행 확인).

이 셋이 CLI 전용이라는 표시는 어디에도 없다. 헤더는 `cl_mod_bind_glob` · `cl_mod_bind_hash` · `cl_mod_bind_term`을 다른
모듈과 나란히 선언하고, 0.5.11 릴리스 노트는 "라이브러리 기본 로더가 새 모듈을 싣는다"고 적는다. lib 시험에도 이 셋을
가져오는 케이스가 없다.

허용 표를 loader가 아니라 resolver로 만드는 이유는 `docs/decisions/project_embedding_module_allowlist.md`(0.4.13 ·
0.4.14)가 적었다. loader는 모듈당 한 번, 이름만 받으므로 "누가 가져오는가"를 모른다. `core`가 `use meta`를 하므로
`meta`는 스크립트보다 먼저 올라온다. `math`가 `use c`를 하므로 이름으로 `c`를 막으면 `use math`가 깨진다. resolver는
`curUri`를 받으므로 "`curUri`가 `main`인 `use`만 표와 맞춘다"가 가능하다. 0.4.14는 컴파일러 자신의 내부
조회(`@initBindLib`의 `c`, `meta`)가 resolver를 부르지 않게 바꿔 이 규칙을 깔끔하게 만들었다.

한 가지 주의가 남는다. 허용 표에는 `core`가 있어야 한다. main chunk의 암묵적 `core` 가져오기도 resolver를
`curUri = main`으로 부르기 때문이다(`src/compiler.zig:1030`, `resolveModuleUriFrom(mainChunk, &buf, "core", null)`).
표에 `core`가 없으면 모든 eval이 'Module `core` is not on the allowlist ...'로 실패하고, VM의 첫 컴파일 실패이므로 reset
대기가 된다(6절 실험 E4의 `nocore` 실행, 실행 확인). lib 테스트(`src/lib_test/session.zig:960`)는 `core`를 허용한다.

0.5.10의 `docs/docs.md` "Allowing modules."는 이것을 말하지 않았다(10장 S-8). 0.5.13의 같은 절은 "The script's implicit
import of `core` also reaches the resolver, with `curUri` `main` and `uri` `core`: an allow list must contain `core`, or
every eval fails."라고 적는다(`docs/docs.md:10071`). 동작은 그대로이고 문서가 따라온 것이다.

resolver가 거부한 `use`의 컴파일 오류에는 위치가 없다(`has_loc = 0`, 실행 확인). `use`를 해석하는
`src/sema_resolve.zig:258`이 오류 위치로 `node.spec`(문자열 지정자 노드)을 넘기는데, `use os`처럼 이름 하나로 쓴
꼴에서는 그것이 null이다. 문자열 지정자 꼴(`use os 'os'`)은 위치가 붙는다(E4의 `[use os str]`,
`has_loc=1 line=0 col=7 len=4`, 실행 확인). `src/chunk.zig:751`의 `get_chunk_by_uri`와 `src/compiler.zig:1030`의 암묵적
`core`도 노드 없이 `resolveModuleUriFrom`(`src/compiler.zig:2547`)을 부른다. 그래서 LSP와 LLM 피드백이 줄을 가리키지
못한다(10장 S-10의 이 장 몫, 0.5.13에서도 열림).

CLI에서 없는 모듈을 이름으로 가져오는 경우(`use nosuch`)도 뿌리가 같다. 'The path `.../nosuch` does not exist.' 뒤에 줄
없이 `in <파일>`만 나온다(`nomod.cy`, 실행 확인). 라이브러리 기본 loader의 'Failed to load the module `nosuch`.'에는
위치가 있다(`eval:2:1`).

### 4.5 권한: 세 개의 deny와 허용 표

세 옵션은 0.4.4 ~ 0.4.23에 걸쳐 생겼다. 모두 `CLEvalConfig` · `CLCompileConfig`의 bool이고 기본은 false다. CLI는
의도적으로 열려 있어서 이 옵션들을 켜지 않는다.

| 옵션 | 막는 것 | 검사 위치 | 면제 판정 | 근거 |
|---|---|---|---|---|
| `deny_raw_ptrs`(0.4.4, F-06) | 결과 타입이 `Ptr[T]` · `PtrSpan[T]` · 그 option인 모든 식. 0.5.11부터 컴파일 타임 평가의 값도(N-41) | `sema_expr.check_raw_ptr` (`src/sema_expr.zig:978-999`, 부르는 곳 `:945`와 `src/cte.zig:1703`) | 노드의 chunk uri가 `is_std_module_uri` (`src/compiler.zig:2529`) | `project_deny_raw_ptrs.md` |
| `deny_spawn`(0.4.11) | `spawn` 호출, 0.5.13의 `s.spawn`(`scope_spawn_sym`) | `src/sema_func.zig:995`, 런타임 백스톱 `src/builtins/core.zig:2169` | `c.is_builtin`, `isBuiltinModuleNode` | 0.4.11 릴리스 노트 |
| `deny_ffi`(0.4.23) | `#[extern]` 함수 · 전역 변수 · 함수 타입, `use c`(별칭 포함), `cy.VM` 생성(런타임 panic), 0.5.11부터 `meta.load` | `src/sema_resolve.zig:259`(`use c`), `:775`(함수), `:1014`(전역 변수), `src/sema_type.zig:1522`(함수 타입), `src/builtins/cy.zig:81`, `src/builtins/meta.zig:583`(`meta.load`) | `isBuiltinModuleNode` (`src/sema_expr.zig:4407`) | `project_deny_ffi.md`, `project_meta_load_root.md` |

메커니즘의 공통점은 "값이 생기는 자리를 막는다"이다. `deny_raw_ptrs`는 역참조, 인덱스, 캐스트를 하나씩 막는 대신
`semaExpr`가 낸 결과 타입을 본다. 그래서 타입 이름을 쓰지 않고 추론으로 얻는 `alloc(int)`와 `StaticMap.get`의
`?Ptr[V]`도 걸린다. `deny_ffi`는 extern 선언 자체를 막아 builtin 모듈 밖에서 extern 함수가 생기지 않게 한다.

이것은 Rust의 `unsafe` 경계를 "crate 단위 flag"로 근사한 것과 비슷하다. `#![forbid(unsafe_code)]`는 crate의 표면에서
unsafe 블록을 없애고 의존성은 신뢰한다. 마찬가지로 Cyber는 builtin 모듈만 신뢰한다.

연구 과제는 면제 판정이 두 가지라는 점이다(10장 S-6, 0.5.13에서도 그대로다). `deny_raw_ptrs`는 chunk의 uri 이름이 기본
loader 표에 있는지를 본다(`is_std_module_uri`). `deny_spawn`, `deny_ffi`, intrinsic 사용 금지는 bind 함수가
`markBuiltinModule`(`src/builtins/core.zig:300-306`)로 켠 `is_builtin` flag를 본다.

둘은 같은 집합이 아니다. 표의 24개 가운데 `retry` · `url` · `glob` 셋은 bind 함수가 `markBuiltinModule`을 부르지
않는다(`src/std/retry.zig:5-8`, `url.zig`, `glob.zig`). 0.5.10에서는 `retry` 하나였다. 그래서 이 셋은
`deny_raw_ptrs`에서는 면제되지만 `deny_spawn`과 `deny_ffi`에서는 사용자 chunk다. 지금은 세 소스에 `Ptr` · `spawn` ·
`extern`이 없어 차이가 드러나지 않는다(코드 판독). 세 deny를 모두 켠 라이브러리 호스트에서 `retry.run`과 `url.parse`가
도는 것은 `deny_mods.cy`로 실행 확인했다.

`is_builtin`은 0.5.11부터 권한 밖의 일에도 쓰인다. 호출이 스크립트 코드를 돌리는지(borrow의 런타임 기록을 붙일지)와
`#[runs_script]` 표시를 쓸 수 있는지를 이 flag로 가른다(`src/sema_call.zig:679` · `:724` · `:777`,
`src/sema_resolve.zig:1499`). flag가 꺼진 `retry`는 그쪽에서 사용자 코드로 다뤄져 안전한 쪽으로 기운다.

uri 이름으로 판정하는 쪽은 반대다. 호스트 loader가 자기 모듈을 표의 이름(예: `json`)으로 해석해 주면 그 모듈이 면제된다.
이름 기반 신뢰는 capability가 아니라 ambient authority의 한 형태다. `cl_mod_std`(0.5.11)는 호스트가 `is_builtin`을 직접
켜는 길이다. 그래서 신뢰가 loader를 쓴 쪽의 선언에 달려 있다는 점을 헤더에 드러냈다.

매뉴얼이 나열한 표준 모듈 목록 둘은 모두 갱신 대상이다. `docs/docs.md` "Denying raw pointers."(`:10074`)의 목록은
`retry`까지 15개이고 0.5.11의 새 모듈 아홉이 빠져 있다(`is_std_module_uri`에는 24개가 다 있다). "Denying C
FFI."(`:10089`)의 목록은 `random`까지 14개에서 멈췄다. 여기에는 `is_builtin`인 새 모듈 일곱(`encoding` · `hash` · `term`
· `csv` · `binary` · `compress` · `toml`)이 없다.

0.5.10에는 세 옵션과 허용 표를 다 켜도 열려 있는 길이 둘 있었다. 0.5.11이 둘 다 닫았다.

- `meta.load(path)`(10장 O-14). 0.5.10에서는 컴파일 타임에 main 소스의 디렉터리를 기준으로 파일을 읽으면서 절대 경로를
  막지 않았다. 그래서 호스트가 `/tmp/turn.cy`처럼 경로꼴 uri로 eval하면 세 deny를 모두 켠 상태에서도 `/etc/hosts`를
  읽었다. 0.5.11은 검사 둘을 함께 걸었다(`src/builtins/meta.zig:577-630`, `docs/decisions/project_meta_load_root.md`).
  - `deny_ffi`가 켜져 있으면 builtin 모듈 밖의 `meta.load`는 컴파일 오류다('`meta.load` is not allowed. The host
    disabled C FFI for this script (`deny_ffi`), which also keeps it from reading files at compile time. Pass the file's
    contents to the script instead.'). 파일 읽기를 새 flag가 아니라 `deny_ffi`에 묶은 것은 "스크립트를 C에서 떼어 놓는
    호스트는 파일 시스템에서도 떼어 놓는다"는 판단이다.
  - deny와 무관하게 경로는 main 소스 디렉터리 아래여야 한다. 절대 경로, 위로 나가는 `..`(`pathStaysInside`), 밖을
    가리키는 심볼릭 링크(실제 경로 비교)는 '`meta.load` reads files under the directory of the main source. `/etc/hosts`
    leaves it. ...' 오류다. main uri가 절대 경로가 아니면(`main`, `scripts/turn.cy`) 'Cannot tell the directory of the
    main source.'다.

  6절 실험 E7이 이 분기 전부를 실행으로 보인다. 허용 표를 쓰는 호스트라면 여전히 `meta`를 표에서 빼는 것이 가장
  단순하다. docs.md "Allowing modules."도 그렇게 권한다.
- `#[bind]` 함수를 함수 값으로 부를 때 오류 집합을 검사하지 않던 경로(10장 O-15, 4.3절).

남은 길은 구문이 아니라 구조에 있다.

- 스크립트와 호스트는 같은 주소 공간을 쓴다. deny 옵션은 스크립트가 표준 라이브러리의 버그를 밟아 호스트를 죽이는 것을
  막지 못한다. 런타임 안쪽의 `catch fatal()`이 그런 버그의 예다(`project_capi_alloc_failure.md` "남은 것"). Wasmtime의
  선형 메모리처럼 하드웨어 경계를 쓰지 않는 이상, 안전은 언어 검사와 런타임 구현의 정확성에 그대로 기대고 있다.

#### 예제로 보기: 세 deny가 가르는 선

같은 소스를 옵션을 모두 끈 채로 한 번, 모두 켠 채로 한 번 컴파일만 해서, 무엇이 막히고 무엇이 그대로인지 나란히 본다.
E4가 거부되는 쪽만 보였다면 여기서는 통과하는 쪽이 요점이다.

```c
// x08_host_deny.c
#include <stdio.h>
#include <string.h>
#include <stdbool.h>
#include "cyber.h"

typedef struct Case { const char* name; char* src; } Case;

static Case cases[] = {
    {"list index", "xs := []int{1, 2}\nxs[0] = 5\n"},
    {"^int", "p := ^3\np.* += 1\n"},
    {"[]int slice", "xs := []int{1, 2}\ns := xs[1..]\n"},
    {"alloc(int)", "p := alloc(int)\nfree(p)\n"},
    {"infer from call", "xs := []int{1, 2}\np := xs[..].ptr\n"},
    {"fiber", "fn f():\n    pass\nfb := fiber f()\n_ = fb.resume()\n"},
    {"spawn", "fn f() -> int:\n    return 1\nfut := spawn f()\n"},
    {"extern unused", "use c\n#[extern] fn getpid() -> i32\n"},
    {"use math", "use math\n_ = math.sqrt(2.0)\n"},
};

// Compiles only. `cl_vm_compile` resets the VM first, so the cases do not see each other.
static void check(CLVM* vm, char* src, CLCompileConfig cfg, char* out, size_t cap) {
    if (cl_vm_compile(vm, CL_BYTES("main"), CL_BYTES(src), cfg) == CL_SUCCESS) {
        snprintf(out, cap, "ok");
        return;
    }
    CLCompileError e;
    cl_vm_compile_error(vm, &e);
    snprintf(out, cap, "%u:%u %.*s", e.line + 1, e.col + 1, (int)e.msg.len, e.msg.ptr);
}

int main(void) {
    CLVM* vm = cl_vm_init();
    if (vm == NULL) return 1;
    CLCompileConfig open = clDefaultCompileConfig();
    CLCompileConfig shut = open;
    shut.deny_raw_ptrs = true;
    shut.deny_spawn = true;
    shut.deny_ffi = true;
    for (size_t i = 0; i < sizeof cases / sizeof *cases; i++) {
        char a[512], b[512];
        check(vm, cases[i].src, open, a, sizeof a);
        check(vm, cases[i].src, shut, b, sizeof b);
        printf("%-16s open: %s\n%-16s shut: %s\n", cases[i].name, a, "", b);
    }
    cl_vm_deinit(vm);
    return 0;
}
```

```
list index       open: ok
                 shut: ok
^int             open: ok
                 shut: ok
[]int slice      open: ok
                 shut: ok
alloc(int)       open: ok
                 shut: 1:6 Raw pointer type `Ptr[int]` is not allowed. The host disabled raw pointers for this script (`deny_raw_ptrs`).
infer from call  open: ok
                 shut: 2:6 Raw pointer type `Ptr[int]` is not allowed. The host disabled raw pointers for this script (`deny_raw_ptrs`).
fiber            open: ok
                 shut: ok
spawn            open: ok
                 shut: 3:8 `spawn` is not allowed. The host disabled threads for this script (`deny_spawn`). Use `fiber` or a `scope` block for concurrent work.
extern unused    open: ok
                 shut: 1:1 The module `c` is not allowed. The host disabled C FFI for this script (`deny_ffi`).
use math         open: ok
                 shut: ok
exit=0
```

- 위의 세 줄은 메모리를 가리키는 값을 쓰지만 막히지 않는다. `xs[0] = 5`는 bounds 검사가 있는 명령이고, `^int` ·
  `[]int`는 refcount가 붙은 안전한 참조다. 막는 기준은 "포인터처럼 보이는 일"이 아니라 식의 결과 타입이
  `Ptr[T]`인지다(`check_raw_ptr`, `src/sema_expr.zig:978`). 그래서 이 구분이 저절로 나온다.
- `xs[..].ptr`에는 `Ptr`라는 글자가 없다. 그래도 필드의 타입이 `Ptr[int]`라 걸린다. 소스 텍스트를 훑는 필터라면 놓치는
  꼴이다.
- `fiber`는 통과하고 `spawn`만 막힌다. 한도와 호스트 함수가 기대하는 것은 "eval의 스레드 하나"이고 fiber는 그 스레드
  안에서 돈다.
- `extern unused`는 한 번도 부르지 않는 선언인데도 오류다. 여기서는 앞줄의 `use c`가 먼저 걸렸다. `use c`를 빼면 옵션을
  끈 쪽은 'An `#[extern]` function needs the `c` module. Add `use c`.', 켠 쪽은 '`#[extern]` is not allowed. ...'가
  된다.
- `use math`는 그 안에서 `c`를 가져오고 extern을 선언하지만 통과한다. 표준 모듈은 `isBuiltinModuleNode`로 면제되기
  때문이다. 이 면제를 받는 코드가 이 모델에서 신뢰하는 코드의 전부다.

### 4.6 컴파일 오류의 구조화와 오류 복구

컴파일 오류를 구조체로 받는 API는 세 버전에 걸쳐 늘었다.

- 0.4.5(F-52)는 요약 문자열에서 ANSI 색을 빼고(`cl_vm_set_error_color`로 켠다)
  `CLCompileError {kind, msg, uri, has_loc, line, col, len}`(`cl_vm_compile_error`)을 더했다.
- 0.4.10은 LSP를 위해 `cl_vm_set_error_recovery`와 `CLReport` · `cl_vm_compile_report_count/report/report_note`를
  더했다. `CLReport`에는 범위, 바이트 오프셋, note 사슬이 있다.
- 0.5.7은 `CLReport`에 quick fix(`fix_pos` · `fix_end_pos` · `fix_text` · `fix_title`)를 붙였다.

0.4.2 장이 "오류 복구 없음(F-78)"이라 적은 것은 0.4.10 ~ 0.4.16에 걸쳐 바뀌었다. 기본은 여전히 꺼져 있어 CLI와 기본
임베딩은 첫 오류에서 멈춘다. 켜면 실패한 문장을 빼고 본문을 다시 검사한다. 본문당 최대 10번이고, 오류가 난 선언은
건너뛰고 다음 선언으로 간다(`cyber.h:741-752`).

이 설계는 rustc나 Roslyn의 "오류 노드를 만들고 계속 가는" 복구와 다르다. Cyber의 sema는 첫 오류에서 Zig
오류(`error.CompileError`)로 빠져나온다. 복구 모드는 "그 문장을 빼고 본문을 처음부터 다시 검사"하는 재시도다. 문장
단위로 다시 실행하므로 구현이 작다. 대가는 둘이다. 하나는 본문 길이 × 오류 수의 재검사 비용이다. 다른 하나는 "지역
변수를 선언하지 못한 문장은 블록을 끝낸다"는 규칙이다. 이 규칙은 그 뒤의 사용이 연쇄 오류가 되지 않게 한다. 실험 E4의
`recovery`가 세 오류를 한 번에 받는다.

### 4.7 자원 한도, 중단, 정리

| 장치 | API | 메커니즘 | 근거 |
|---|---|---|---|
| fuel | `cl_vm_set_fuel` | `CHECKPOINT()`(루프 back edge · 호출)마다 `--t->c.fuel < 0`이면 `RES_INTERRUPT` (`src/vm.c:393-398`) | 0.4.2 이전부터, 05장 |
| interrupt | `cl_vm_interrupt`(아무 스레드) | 같은 매크로가 `*(volatile u8*)t->c.interrupt`를 본다 | `project_vm_interrupt.md` |
| 호스트 함수 안의 중단 | `cl_thread_interrupted`(0.4.21) | 오래 막히는 호스트 함수가 flag를 보고 일찍 돌아온다. 결과는 버려진다. 0.5.13부터 `CALL_HOST`가 호출 직후 interrupt · fuel을 다시 보아 결과를 쓰기 전에 멈춘다(`src/vm.c:1043-1049`) | `cyber.h:972-976` |
| stack | `cl_vm_set_stack_limit`(0.4.4) | 넘치면 'Stack overflow. The stack limit is N bytes.' panic | `project_stack_limit.md` |
| memory | `cl_vm_set_memory_limit`(0.4.5) | `MemAccount`가 VM의 모든 할당을 세고, 힙 · 스택이 자랄 때만 거부해 `panic: OutOfMemory` | `project_memory_limit.md` |
| 할당 실패 | 호스트 할당자가 `NULL` | 컴파일러 안이면 `CL_ERROR_COMPILE` + reset 대기, 스크립트면 panic, 뒷정리면 `CL_ERROR_UNKNOWN` | `project_compile_alloc_failure.md` |
| 호스트 자원 정리 | `cl_vm_add_cleanup`(0.4.21), `cl_thread_add_cleanup`(0.5.13) | panic · interrupt의 힙 sweep와 VM deinit 때 한 번 실행. `cl_thread_add_cleanup`은 값이 속한 스레드를 적어 두어 spawn 스레드가 panic할 때도 돈다(`src/vm.zig:541-549`의 `owner`) | `cyber.h:978-990` |

fuel과 interrupt가 같은 검사점을 쓰는 것은 Wasmtime의 fuel/epoch과 같은 구조다. 결정성은 Rhai의
`set_max_operations`(연산 수 상한)와 같다. 같은 스크립트는 같은 지점에서 멈춘다.

표준 라이브러리에서 Zig로 쓴 긴 루프(`regex` · `peg` 매칭)는 일정 단계마다 interrupt flag를 본다. flag가 서 있으면 "결과
없음"이 아닌 별도 코드(-1, -4)로 돌아와 Cyber 쪽 루프의 checkpoint에 맡긴다(`project_std_regex.md` "구현",
`project_std_peg.md` "구현"). 중단이 실패한 검색으로 보이지 않게 하는 장치다.

메모리 한도는 컴파일러와 호스트 함수의 할당을 세되 거부하지 않는다. 이것은 의도된 비대칭이다. 컴파일러를 임의 지점에서
멈추면 세션이 reset되므로(4.2절 표), 한도는 스크립트가 힙과 스택을 키우는 자리에서만 건다. 호스트가 "스크립트에
N바이트"를 주려면 한도를 `cl_vm_memory_used(vm) + N`으로 준다.

`cl_vm_add_cleanup`은 RAII의 소멸자가 panic sweep에서 불리지 않는 문제를 호스트 쪽 표로 보완한다. C++ 예외와 Rust의 기본
panic은 소멸자를 실행하고 Go의 panic은 defer를 실행한다. Cyber의 panic은 이들과 달리 unwind하지 않고 스레드 힙을 통째로
sweep한다(05장 3.6절).

가까운 선례는 Erlang process의 종료다. process가 죽으면 그 heap은 객체별 정리 없이 한 번에 버려지고, 바깥 자원(port)은
process에 묶인 소유 관계로 닫힌다. Cyber에는 그 묶음이 없어서 호스트 자원(열린 파일, 자식 프로세스)이 샜고,
`cl_vm_add_cleanup`의 표가 그 역할을 한다. 0.4.21은 `os.File`, 디렉터리, `os.cmd` 프로세스에 이 정리를 붙였다(F-210).

`cl_vm_add_cleanup`의 표는 VM에 하나라 main 스레드의 sweep에서만 돌았다. spawn 스레드가 panic하면 그 스레드가 연 자원은
VM이 끝날 때까지 남았다. 0.5.13의 `cl_thread_add_cleanup(t, fn, ctx)`은 등록에 스레드를 적어 그 스레드의 panic에서도
돌게 한다. 표준 모듈의 `os.Process`가 이것으로 옮겨 갔다(`src/std/os.zig:1079`). 스레드가 정상으로 끝날 때 남은 등록은
`cl_vm_add_cleanup`의 것처럼 VM에 남는다.

0.5.13은 C 콜백 안의 정지도 정의했다. C 콜백은 C가 부른, 본문 있는 `#[extern]` 함수다.

- 콜백 안에서 eval이 멈추는 경우(`cl_vm_interrupt`, fuel): C 프레임은 되감을 수 없으므로 콜백은 C에 0을 돌려주고 C는 그
  값으로 계속 돈다. C 함수가 돌아온 뒤 `CALL_HOST`가 결과를 쓰기 전에 eval을 멈춘다.
- 콜백 안에서 panic하는 경우: 보고를 찍고 프로세스를 종료 코드 1로 끝낸다. 임베딩 호스트도 프로세스가
  끝난다(`cyber.h:583-585`).

이것은 FFI를 켠 빌드에서만 닿는 경로다. `deny_ffi`를 켠 호스트의 스크립트는 `#[extern]`을 선언할 수 없어 닿지 않는다.
근거는 `docs/releases/0.5.13.md` "FFI"와 cli 시험 "A stop in a C callback returns zeroes to C and stops the eval when
the C call returns."의 회귀 시험 확인이다. 이 장에서 따로 실행하지 않았다.

#### 예제로 보기: 한도는 무엇을 세는가

네 한도가 모두 "멈춘다"는 것은 E5가 보였다. 여기서는 어디서 멈추는지를 센다. 스크립트가 마지막으로 찍은 수가 멈춘
자리다.

```c
// x08_host_limits.c
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include <stdbool.h>
#include "cyber.h"

// The last number that the script printed.
static char last[32];

static void printer(CLThread* t, CLBytes s) {
    (void)t;
    if (s.len > 0 && s.ptr[0] != '\n') snprintf(last, sizeof last, "%.*s", (int)s.len, s.ptr);
}

static void run(CLVM* vm, const char* label, char* src) {
    CLEvalResult res;
    strcpy(last, "-");
    CLResultCode code = cl_vm_eval(vm, CL_BYTES(src), &res);
    CLBytes name = clResultName(code);
    printf("%-23s %-14.*s last print: %s", label, (int)name.len, name.ptr, last);
    if (code != CL_SUCCESS) {
        CLBytes s = cl_thread_panic_summary(cl_vm_main_thread(vm));
        char* end = memchr(s.ptr, '\n', s.len);
        printf("  [%.*s]", (int)(end ? (size_t)(end - s.ptr) : s.len), s.ptr);
        cl_vm_freeb(vm, s);
    }
    printf("\n");
}

int main(void) {
    CLVM* vm = cl_vm_init();
    if (vm == NULL) return 1;
    cl_vm_set_printer(vm, printer);
    char* count = "i := 0\nwhile true:\n    i += 1\n    if i % 100 == 0:\n        print(i)\n";
    char* call = "fn step(n int) -> int:\n    return n + 1\ni := 0\nwhile true:\n    i = step(i)\n    if i % 100 == 0:\n        print(i)\n";
    char* rec = "fn depth(n int) -> int:\n    if n == 0:\n        return 0\n    return depth(n - 1) + 1\ni := 0\nwhile true:\n    i += 1\n    _ = depth(10)\n    if i % 100 == 0:\n        print(i)\n";
    char* deep = "fn down(n int) -> int:\n    if n % 1000 == 0:\n        print(n)\n    return down(n + 1) + 1\nprint(down(1))\n";
    char* grow = "xs := []str{}\nfor 1..1_000_000 |i|:\n    xs.append('item'.repeat(256))\n    if i % 1000 == 0:\n        print(i)\n";

    run(vm, "first eval", "print(1)\n");
    cl_vm_set_fuel(vm, 10000);
    run(vm, "fuel 10000, loop", count);
    run(vm, "fuel 10000, again", count);
    run(vm, "fuel 10000, small call", call);
    run(vm, "fuel 10000, depth(10)", rec);
    run(vm, "fuel 10000, straight", "x := 1\nprint(x + 1)\n");
    cl_vm_set_fuel(vm, 0);

    cl_vm_set_stack_limit(vm, 256 * 1024);
    run(vm, "stack 256 KiB", deep);
    cl_vm_set_stack_limit(vm, 512 * 1024);
    run(vm, "stack 512 KiB", deep);

    size_t before = cl_vm_memory_used(vm);
    cl_vm_set_memory_limit(vm, (int64_t)(before + 4 * 1024 * 1024));
    run(vm, "memory used + 4 MiB", grow);
    cl_vm_set_memory_limit(vm, (int64_t)(before + 8 * 1024 * 1024));
    run(vm, "memory used + 8 MiB", grow);
    run(vm, "after the limits", "print('ok')\n");
    printf("live objects: %zu\n", cl_thread_count_objects(cl_vm_main_thread(vm)));
    cl_vm_deinit(vm);
    return 0;
}
```

```
first eval              Success        last print: 1
fuel 10000, loop        InterruptError last print: 10000  [panic: Out of fuel.]
fuel 10000, again       InterruptError last print: 10000  [panic: Out of fuel.]
fuel 10000, small call  InterruptError last print: 10000  [panic: Out of fuel.]
fuel 10000, depth(10)   InterruptError last print: 1600  [panic: Out of fuel.]
fuel 10000, straight    Success        last print: 2
stack 256 KiB           PanicError     last print: 8000  [panic: Stack overflow. The stack limit is 262144 bytes.]
stack 512 KiB           PanicError     last print: 16000  [panic: Stack overflow. The stack limit is 524288 bytes.]
memory used + 4 MiB     PanicError     last print: 3000  [panic: OutOfMemory]
memory used + 8 MiB     PanicError     last print: 7000  [panic: OutOfMemory]
after the limits        Success        last print: ok
live objects: 0
exit=0
```

fuel. 두 번 돌려도 같은 자리에서 멈춘다. 벽시계 한도로는 얻을 수 없는 성질이고, 이 덕분에 실패를 재현할 수 있다. 다만
세는 단위는 소스의 호출이 아니라 바이트코드의 `CALL` 계열 명령과 뒤로 가는 `JUMP`다.

| 스크립트 | 한 바퀴의 checkpoint | 10,000에서 멈춘 바퀴 |
|---|---|---|
| 빈 증가 루프 | back edge 1 | 10,000 |
| `step(i)`를 부르는 루프 | back edge 1. `step`은 inline되어 `CALL`이 없다 | 10,000 |
| `depth(10)`을 부르는 루프 | back edge 1 + 실제 `CALL` 5 | 1,600과 1,699 사이 |

`depth(10)`은 소스로는 호출 열한 번이지만 실제 `CALL`은 다섯이다. `inline_policy.zig`가 재귀를 한 겹씩 펼치기 때문이다.
1,600대라는 값이 바퀴당 6과 맞고, `cyber compile` 덤프에도 `depth` 본문 안의 `depth` 호출이 두 겹에 하나만 남는다.
`print`가 내려가는 `CALL_HOST`는 checkpoint가 아니라서 출력 횟수도 세지 않는다.

그래서 fuel은 한 빌드 안에서는 결정적이지만 릴리스 사이에서는 아니다. inline 한도가 바뀌면 같은 스크립트의 소비량이
바뀐다. 호스트는 fuel을 과금이나 계약의 단위로 쓰면 안 되고, 폭주를 끊는 넉넉한 상한으로만 써야 한다. Wasmtime의 fuel은
모듈에 적힌 wasm 명령을 기준으로 세므로 소스 언어 컴파일러의 inline이 이미 끝난 뒤의 단위다.

스택. 상한을 두 배로 하면 깊이가 두 배다(8,000대에서 16,000대). `CHK_STK`는 프레임 크기를 더한 주소를 `stack_end`와
비교할 뿐이다. 이 스택은 기계 스택이 아니라 VM 스택이라 호스트의 C 스택 크기와 무관하다. fuel만으로는 이 재귀를 상한
근처에서 끊을 수 없으므로 둘 다 필요하다.

메모리. 문자열 하나가 1 KiB인데 4 MiB에서는 3,000개대, 8 MiB에서는 7,000개대에 멈춘다. 4,096개와 8,192개보다 일찍 멈추는
것은 상한이 문자열 본문의 합이 아니라 VM이 할당자에서 가져온 바이트 전체에 걸리기 때문이다. 객체 머리와 자라는 `[]str`의
버퍼도 여기에 든다. 검사 자리는 `Heap.reserve`와 스택 증가 둘뿐이다(`src/mem_account.zig` 머리 주석).

출력의 마지막 두 줄은 뒤처리를 보인다. 한도에 여덟 번 걸린 VM이 다음 eval을 받고 살아 있는 객체는 0이다.

### 4.8 호스트 대기: `CL_AWAIT`와 timer

메커니즘은 07장에 있으므로 여기서는 임베딩 쪽에서 볼 것만 적는다. 호스트 함수는
`cl_future_new(t, Future[T] 타입, tag)`로 미완료 future를 돌려준다. root 문맥이 그것을 await하면 eval이 `CL_AWAIT`로
반환한다(0.4.8). 호스트는 `cl_vm_pending_futures`로 기다리는 future들을 받고 `cl_future_tag`로 요청을 찾는다. 포인터를
비교하지 않는 것은 스크립트가 버린 future의 주소가 다음 future에 재사용될 수 있기 때문이다(`cyber.h:505-512`).

0.5.10은 timer를 VM 안으로 옮겼다. timer만 기다리는 eval은 `CL_AWAIT`로 나오지 않고 VM 안에서 잔다. 자는 동안 100 ms마다
interrupt를 본다. 호스트 future와 timer를 함께 기다리면 `CL_AWAIT`로 나온다. 이때 호스트는
`cl_vm_next_timer`(`src/lib.zig:453-459`)가 준 시각까지는 resume해야 자는 fiber가 이어 간다. 테스트
하네스(`src/test/setup.zig:305-311`)와 CLI(`src/main.zig:316-326` `resumeAtTimers`)가 같은 루프를 쓴다.

0.5.11은 VM이 스스로 완료하는 대기의 종류를 넓혔다. fiber 안의 소켓 호출(`net`의 `accept` · `read` · `write` · `connect`
등)은 스레드가 아니라 그 fiber만 멈춘다. fiber가 await하는 spawn 스레드의 future도 VM이 완료한다. 이런 대기는 timer처럼
pending 목록에 없으므로, 호스트가 `cl_vm_next_timer`까지 그냥 자면 소켓이 준비돼도 그 시각까지 깨어나지 못한다.

그래서 `cl_vm_wait(vm, ns)`가 생겼다(`cyber.h:560-565`, `src/fiber_wait.zig:486`). 자기 future가 없는 호스트가 sleep
대신 부르는 함수다. 소켓이 준비되거나 spawn이 끝날 때 바로 돌아오고, 그런 일이 없으면 길어야 `ns`만큼 잔다. 소켓을
기다리는 fiber가 있는 동안 `cl_vm_next_timer`는 100 ms 이하를 돌려준다(`src/fiber_wait.zig:80`). 그래서 자체 이벤트
루프를 가진 호스트는 그 간격으로 resume하면 된다. CLI의 `resumeAtTimers`는 `cl_vm_wait`를 쓰고, 테스트 하네스는 여전히
sleep한다.

이것은 Lua의 `lua_yield`를 C 경계 밖으로 꺼내는 방식과 같은 방향이지만 단위가 다르다. Lua는 코루틴 하나를 yield하고,
Cyber는 eval 전체(root 문맥과 그 아래 fiber들)를 멈춘다. 그래서 호스트에는 "이벤트 루프를 돌리는 쪽이 누구인가"라는
질문이 남는다. 지금 답은 "VM이 timer와 준비 큐를, 호스트가 자기 future를 돌린다"이다. 이 답은 다른 두 모델과 반대다.
QuickJS에서는 호스트가 `JS_ExecutePendingJob`으로 job queue를 비우고, V8은 timer와 I/O의 event loop를 embedder에 둔다.

### 4.9 표준 라이브러리: 같은 `#[bind]` 규약, 내장 소스, 지연 본문

core와 표준 모듈은 사용자 모듈과 같은 길로 들어온다. 각 모듈의 bind 함수가 `cl_mod_add_func`로 호스트 함수 표를 채우고
`@embedFile`한 Cyber 소스를 돌려준다. core의 소스는 `src/builtins/core.cy`(7,634줄)와
`src/builtins/core.zig`(3,701줄)다. 뒤쪽에 호스트 함수 표 `funcs`(172항목, `:84-294`)와 타입 표 `types`(38항목,
`:41-82`)가 있다.

래퍼는 `CLBindFunc.kind`에 대응한다. 괄호 안은 `rg`로 집계한 개수다.

- `cFunc`(45)
- `zErrFunc`(88): Zig 오류를 `@errorName` panic으로 바꾼다.
- `zErrFunc2`(1)
- `zErrConstEvalFunc`(13): 컴파일 타임 평가에 쓴다.
- `zErrBuiltinFunc`(23): sema가 IR을 직접 만드는 훅이다.
- `zDeclFunc`(2)

C 호스트는 `CL_BIND_FUNC_VM`만 만들 수 있다. 나머지 세 kind는 `CLUnit*` · `CLNode*` 같은 컴파일러 내부 타입을 받는데, C
쪽에는 그것을 다룰 API가 없다.

Cyber 소스와 Zig의 나눔은 성능 측정으로 정한다. 표준 모듈의 소스와 바인딩 크기는 다음과 같다(줄, `wc -l`).

| 모듈 | Cyber | Zig | `#[bind]` 수 | 나눔 |
|---|---|---|---|---|
| `json` · `toon` · `path` | 1,264 · 1,091 · 136 | 13 · 13 · 13(bind만) | 0 | 순수 Cyber |
| `retry` | 234 | 12(bind만, `markBuiltinModule` 없음) | 0 | 순수 Cyber(0.5.10) |
| `regex` | 1,444 | 664 + `regex_unicode.zig`(3,193) | 5 | 파서 · 컴파일러는 Cyber, PikeVM 루프와 UCD 표는 Zig |
| `peg` | 1,541 | 640 | 2 | 파서 · 검사 · 코드 생성은 Cyber, parsing machine은 Zig |
| `time` | 2,353 | 248 | 8 | 달력 · 서식은 Cyber, 시계 · tz 파일은 Zig |
| `random` | 221 | 240 | 15 | 생성기는 Zig |
| `math` | 1,189 | 338 | 40 | |
| `encoding`(0.5.11) | 99 | 269 | 6 | base64 · hex의 바이트 루프는 Zig |
| `hash`(0.5.11) | 196 | 184 | 8 | 해시 · HMAC은 Zig `std.crypto`. `use os`(파일 해시) |
| `compress`(0.5.11) | 110 | 298 | 2 | gzip · zstd 등은 Zig |
| `term`(0.5.11) | 221 | 78 | 2 | 색 문자열은 Cyber, 터미널 크기 · tty 판정은 Zig. `use os` |
| `url` · `glob` · `csv` · `binary` · `toml`(0.5.11) | 419 · 331 · 455 · 211 · 1,838 | 12 · 12 · 14 · 14 · 14(bind만) | 0 | 순수 Cyber. `url` · `glob`은 `markBuiltinModule` 없음, `glob`은 `use os` |
| `os`(CLI 전용) | 2,544 + 플랫폼(`os.macos.cy` 99, `os.linux.cy` 102, `os.windows.cy` 881) | `os.zig` 1,703 + `os_ffi.zig` 793 + `os_watch.zig` 972 | 21 | 상당 부분을 `libc` extern으로. 0.5.11의 `os.watch` · `os.trap`이 Zig 쪽을 키웠다 |
| `net`(CLI 전용) | 1,420 | 없음 | 0 | POSIX `libc` · Windows `ws2_32` 위의 Cyber(0.5.9). 0.5.11에 Unix 도메인 소켓 · UDP · `IpAddr` |
| `http`(CLI 전용) | 280 | `http.zig` 697 + `http_client.zig` 2,140 | 1 | 요청 하나를 Zig의 HTTP 클라이언트로(0.5.9, 0.5.11에 프록시 · `download`) |

`regex`의 결정 기록은 "PikeVM 단계를 VM에서 돌리면 1 MB · 스레드 4개에 약 160 ms"라는 측정을 근거로 매칭 루프를 Zig로
내렸다(`project_std_regex.md` 결정 3). 원칙은 "파싱 · 검사 · 코드 생성처럼 입력이 작은 쪽은 Cyber, 입력 크기에 비례하는
바이트 루프는 Zig"이다. 패턴을 컴파일한 프로그램은 `[]int` 하나로 경계를 넘긴다. 값 하나라 소유 규약이 단순하다.
CPython의 `re`가 같은 나눔이다. 패턴 파서와 컴파일러(`sre_parse` · `sre_compile`, 3.11부터 `re._parser` ·
`re._compiler`)는 Python이고 매칭 엔진 `_sre`는 C다.

새 표준 모듈은 Rust · Zig · Nim · Python의 해당 라이브러리를 1차 자료로 비교한 뒤 설계한다는 프로젝트 규칙이 있다.
기록은 `docs/decisions/project_std_*.md`와 `project_net.md` · `project_os_cmd.md`의 "비교" 절이다. 앞의 것에는 regex,
peg, time, random, path, json_toon, stdin과 0.5.11의 encoding, hash, url, glob, term, toml, csv, binary, compress 등이
있다. 예를 둘 든다.

- `regex`는 Rust `regex` 1.13의 문법과 의미를 기준으로 한다. 받는 패턴은 ripgrep과 같은 뜻이고, 받지 않는 것은 컴파일
  오류다. 엔진으로는 순수 PikeVM을 골랐다. Nim의 `std/re` · `std/nre`는 감싼 PCRE1의 지원이 끝나 deprecated가 됐고,
  Nimony의 longest-match DFA는 Perl 계열 의미와 갈라진다는 점이 근거다(`project_std_regex.md` "비교 검토").
- `peg`는 LPeg `re` 표기를 기준으로 한다. Janet의 데이터 표기는 "keyword와 이종 tuple 리터럴이 없는 언어에서는 생성자
  호출의 중첩이 된다"는 이유로 버렸다(`project_std_peg.md` 결정 1).

표준 라이브러리 설계가 언어 기능의 빈 곳을 드러내면 우회하지 않고 언어를 고친다는 것도 같은 규칙의 일부다. 0.5.10의
`retry`가 그 예다. 블록 lambda와 `%E!%T` 추론의 마찰을 드러내 언어 쪽이 바뀌었다(`docs/releases/0.5.10.md` 머리말).

내장과 시작 비용. 모든 실행은 core와 쓰는 표준 모듈을 소스에서 다시 컴파일한다. 0.4.7부터 CLI도 표준 모듈 소스를 실행
파일에 내장하므로 디스크의 `src/builtins/core.cy`를 읽지 않는다. 그러나 컴파일 결과는 저장하지 않는다. `src/cache.zig`는
컴파일 결과 캐시가 아니라, URL로 받은 것을 `~/.cyber/url`에 저장하는 다운로드 캐시다(`src/cli.zig`의 `fetchUrl`).
바이트코드 · IR 직렬화는 없다.

0.5.10의 `project_startup_compile_cost.md`는 매번 다시 컴파일하는 이 비용이 0.4.3 → 0.5.9 사이에 늘었음을 측정했다.
`print(1)`은 6.7 → 10.0 ms, `use os` + `print(1)`은 9.2 → 17.8 ms가 됐다. 늘어난 비용의 대부분은 쓰지 않는 함수 본문의
sema와 코드 생성이었다. 해법은 Zig의 lazy analysis(참조된 선언만 분석) 계보의 지연 본문이다.

- builtin 모듈과 표준 모듈의 chunk에 `lazy_bodies`를 켠다(`markBuiltinModule`, 기본 loader의 `cl_mod_lazy_bodies`).
- IR이 함수를 처음 가리킬 때(`.call` · `.func_ptr` · `.release`) `FuncInfo.reached`를 켜고 작업 목록에 넣는다. trait
  구현은 vtable이 IR에 없으므로 `resolveImplFuncs`가 켠다. 템플릿 인스턴스와 `@`로 시작하는 이름은 언제나 검사한다.
  `@`로 시작하는 이름은 런타임이 타입으로 찾는 hook이다.
- 사용자 소스는 전부 검사한다. Zig는 모든 소스를 지연하지만 Cyber는 "쓰지 않는 함수의 오류도 보인다"를 사용자 코드에
  지킨다. 표준 모듈의 쓰지 않는 본문은 테스트가 지킨다. "Every body of the standard modules compiles."(`src/cli.zig`)가
  오류 복구 모드로 전부 검사한다.
- 오류 복구 모드(LSP)는 지연하지 않는다.

0.5.10의 결과는 `print(1)` 6.9 ms, `use os` + `print(1)` 9.8 ms다(M1 Max, 결정 문서의 측정). `cyber compile`의 함수 수는
`print(1)`이 111개, `use os` + `print(1)`이 macOS 168개 · Linux 169개였다(플랫폼 모듈 차이).

0.5.11 ~ 0.5.13은 이 수치를 양쪽으로 움직였다.

줄인 쪽은 extern 바인딩이다. 0.5.10에서 남은 비용으로 꼽힌 것은 `initBindLib`의 TinyCC 컴파일(약 1.1 ms)이었고, 0.5.11이
두 방법으로 이것을 없앴다. 첫째, 표준 모듈의 extern 함수는 시작할 때가 아니라 프로그램이 처음 부를 때 묶는다. 지연
본문과 같은 `lazy_bodies` 표시를 본다. 둘째, 흔한 서명은 TinyCC 없이 미리 만든 trampoline으로 부른다(3절,
`ffi_tramp.zig`). 결정 문서의 측정으로 `use os` + `print(1)`이 9.6 ms · 11.1 MiB에서 8.6 ms · 9.9 MiB가 됐다.

늘린 쪽은 둘이다. 하나는 core의 크기다. `Duration`이 core 타입이 되고 fiber 대기와 scope 스레드의 지원 코드가 들어와
6,752 → 7,634줄이 됐다. 다른 하나는 컴파일을 느리게 한 0.5.12의 MIR 경로다(릴리스 노트: `use os` + `print(1)` 시작 약
+9%, 0.8 ms).

실험 E3에서 0.5.13의 함수 수는 `print(1)` 137개, `use os` + `print(1)` macOS 205개 · Linux 206개다. `print(1)`에서
늘어난 26개는 `Future[void]` · `ScopeState` · `Duration` 둘레의 `@destruct` · `@deinit` · `@send` 인스턴스와 `@await_fd`
· `@fiber_sleep`이다(덤프의 함수 이름을 0.5.10과 `comm`으로 대조).

같은 기계에서 두 바이너리를 번갈아 60번씩 띄운 중앙값도 쟀다. `print(1)`은 0.5.10 8.4 ms → 0.5.13 9.8 ms, `use os` +
`print(1)`은 11.2 → 12.2 ms였다. 프로세스 생성 비용을 포함하고 다른 작업과 기계를 같이 쓰는 중에 잰 값이라, 절대값이
아니라 두 판의 차이만 읽는다.

남은 큰 비용은 여전히 core와 std 전체를 매번 토큰화하고 파싱하는 것이다. 그다음 단계로 결정 문서는 파싱 · sema 결과의
캐시(스냅샷)를 적어 두었다(8절).

임베딩 호스트도 `cl_mod_lazy_bodies(mod)`(`src/lib.zig:937-940`)로 자기 모듈에 같은 규칙을 쓸 수 있다. 실험 E8은 그
의미론적 대가를 보인다. 지연 모듈은 닿지 않은 본문의 타입 오류를 보고하지 않는다. 그래서 컴파일이 성공하는 프로그램의
집합이 모듈 적재 방식에 따라 달라진다. 이것은 C++ 템플릿의 "인스턴스화되지 않은 본문은 검사가 약하다"와 같은 종류의
비단조성이다.

내장 모듈의 `#[bind]` 선언과 사용자 바인딩이 같은 규약이라는 것은 dogfooding의 이점이다. core의 `Array.append`가
`alloc_`(`src/builtins/core.zig:86`)로 내려가는 길과 tars-agent의 `fs.read`가 호스트로 내려가는 길이 같은 `CALL_HOST`다.
대가도 있다. core 바인딩이 쓰는 세 kind(`CONST_EVAL` · `BUILTIN` · `DECL`)가 C 호스트에게 닫혀 있어, 규약이 실제로는 두
층이다.

#### 예제로 보기: 표준 모듈이 타입을 읽는 방식

`json` · `csv` · `toml`은 순수 Cyber다(위 표, Zig는 bind뿐). struct 선언 하나로 세 형식을 읽고 쓰는 것과, 실패했을 때
오류가 어디를 가리키는지를 본다.

```cy
-- x08_std_records.cy
use csv
use json
use toml

type Host:
    name str
    port int = 22
    tag ?str

fn load(text str) -> str:
    diag := json.Diag{}
    hosts := json.decode([]Host, text, &&diag) !else |err|:
        return '%{err} path=%{diag.path} pos=%{diag.line}:%{diag.col} %{diag.msg}'
    return json.encode(hosts)

-- One struct, three formats. A field with a default or a `?T` may be missing.
print(load('[{"name": "web"}, {"name": "db", "port": 5432, "tag": "prod"}]'))
print(load('[{"name": "web"}, {"name": "db", "port": "5432"}]'))
print(load('[{"port": 1}]'))
print(load('[{"name": "web"'))

rows := csv.decode(Host, 'name,port,tag\nweb,80,\n"db, old",5432,prod\n')!
print(json.encode(rows))
prints(csv.encode(rows))

one := toml.decode(Host, 'name = "web"\nport = 8080\n')!
prints(toml.encode(one)!)
```

```
[{"name":"web","port":22,"tag":null},{"name":"db","port":5432,"tag":"prod"}]
error.Type path=$[1].port pos=0:0 Expected an integer, found string.
error.MissingField path=$[0] pos=0:0 Missing the field `name`.
error.Syntax path= pos=1:16 Expected `,` or `}` in an object, found the end of input.
[{"name":"web","port":80,"tag":null},{"name":"db, old","port":5432,"tag":"prod"}]
name,port,tag
web,80,
"db, old",5432,prod
name = "web"
port = 8080
exit=0
```

`Host`에는 Rust serde의 `#[derive(Deserialize)]` 같은 직렬화 표시가 없다. `json.decode(T type, src str)`의 `T`는 컴파일
타임 매개변수이고, 본문이 `#for`로 `T`의 필드를 돌며 필드마다 코드를 펼친다(`src/std/json.cy:700-720`). `port`의 기본값
22는 `meta.has_field_default`가 참일 때만 생기는 분기에서 온다. 런타임 reflection이 아니므로 Go의 `encoding/json`처럼
실행 중에 타입 표를 걷지 않는다. 대신 쓰는 타입마다 본문 하나가 컴파일된다.

오류는 이름과 위치로 나뉜다. `error.Type` · `error.MissingField` · `error.Syntax`는 스크립트가 `switch`로 가를 값이다.
어디인지는 `&&diag`로 넘긴 별도 구조체에 쓴다. 오류 값이 정수 하나 크기의 이름뿐이라 데이터를 실을 수 없기
때문이다(02장).

변환 실패는 `path`(`$[1].port`)만, 구문 오류는 `line` · `col`만 채운다. 둘 다 찍는 이 예제에서는 빈 쪽이 `path=`와
`pos=0:0`으로 보인다. 외부 입력을 읽는 스크립트가 `err`만 찍으면 고칠 자리를 잃는다.

`csv.decode`의 `tag`는 빈 칸을 `none`으로 읽고, `csv.encode`는 쉼표가 든 `db, old`만 따옴표로 감싼다.
`line.split(',')`로 대신하면 이 행에서 열이 하나 밀린다.

#### 예제로 보기: `regex`의 캡처, 치환 함수, escape

E1이 선형 시간과 거부 문구를 보였으므로 여기서는 스크립트가 매일 쓰는 꼴을 본다.

```cy
-- x08_std_regex.cy
use regex

line := '10.0.0.7 - GET /items/42?q=a 503 0.120s'
re := regex.compile('(?P<ip>[\\d.]+) - (?P<method>[A-Z]+) (?P<path>\\S+) (?P<code>\\d{3})')!
if re.captures(line) |c|:
    print('%{c['method']} %{c['path']} -> %{int.parse(c['code'])!}')
    print(c.get('user') == none)       -- `get` of a name that is not a group
print(re.captures('no match') == none)

-- In a replacement text `$id` is the group. A function gets the groups and returns the text.
print(regex.compile('/items/(?P<id>\\d+)')!.replace_all(line, '/items/<$id>'))
print(regex.compile('\\d+')!.replace_all('3 cats, 12 dogs', |c| str(int(c[0]) * 2)))

-- User input is a pattern until it is escaped.
word := 'a.b'
print(regex.compile(word)!.find_all('a.b axb').len())
print(regex.compile(regex.escape(word))!.find_all('a.b axb').len())
```

```
GET /items/42?q=a -> 503
true
true
10.0.0.7 - GET /items/<42>?q=a 503 0.120s
6 cats, 24 dogs
2
1
exit=0
```

`re.captures(s)`는 `?Captures`다. 맞지 않는 줄은 `none`이라 `if ... |c|:`를 거치지 않고는 그룹에 닿을 수 없다.
Perl에서는 매치에 실패한 뒤 `$1`을 읽으면 앞선 매치의 값이 남아 있다. 그 실수가 여기서는 쓸 수 없는 코드가 된다. 다만
그룹 이름은 문자열이므로 틀린 이름까지 막지는 못한다. `c.get('user')`는 `none`이고 `c['user']`는 런타임 panic이다.

치환은 두 overload다. 문자열을 넘기면 `$id`를 해석하고, 함수를 넘기면 함수가 돌려준 글자를 그대로 넣는다. 함수판은
`captures_all`로 매치를 모두 모은 다음 Cyber 쪽 루프에서 함수를 부른다(`src/std/regex.cy:340-349`). 이때는 Zig의 PikeVM
루프가 위치만 찾고 이미 돌아온 뒤다. 그래서 스크립트의 함수가 호스트 프레임 위에서 도는 일이 없다.

마지막 두 줄의 2와 1은 `.`이 메타 문자인가 글자인가의 차이다. 입력이 밖에서 온 패턴이면 `regex.escape`를 거친다. 엔진이
선형이라 escape를 잊어도 시간 폭발(ReDoS)은 없지만 틀린 매치는 남는다.

#### 예제로 보기: 어느 본문이 검사되는가

지연 본문은 표준 모듈의 규칙이고 사용자 소스는 전부 검사한다고 했다. 그런데 사용자 소스 안에도 검사되지 않는 본문이 하나
있다. 부르지 않은 보통 함수와 부르지 않은 템플릿을 견준다.

```cy
-- x08_unused_body.cy
type Box[T Any]:
    v T

fn (&Box[]) twice() -> T:
    return self.v + self.v

fn never_called() -> int:
    return 'not an int'

print(Box[int]{v: 2}.v)
```

```
CompileError: Expected type `int`, found `str`.

x08_unused_body.cy:9:12:
    return 'not an int'
           ^~~~~~~~~~~~
exit=1
```

```cy
-- x08_unused_template.cy
fn twice(x %T) -> T:
    return x + x

fn lost(x %T) -> int:
    return 'not an int'

print(twice(2))
print(twice('ab'))
```

```
4
abab
exit=0
```

두 파일의 `return 'not an int'`는 같은 실수다. 첫 파일의 `never_called`는 아무도 부르지 않아도 검사된다. 사용자 chunk라
`needsBody`(`src/compiler.zig:1465`)가 참을 돌려주기 때문이다. 둘째 파일의 `lost`는 통과한다. `%T`가 정해지기 전에는
검사할 타입이 없기 때문이다. `lost(2)`를 더하면 같은 오류에 'While specializing `lost[int]` here:'가 붙어 나온다(실행
확인).

| 본문 | 쓰지 않으면 | 근거 |
|---|---|---|
| 사용자의 보통 함수 | 검사한다 | `Chunk.lazy_bodies`가 꺼져 있다 |
| 사용자의 템플릿 | 검사하지 않는다 | 인스턴스가 없으면 타입이 없다 |
| 표준 모듈 · `cl_mod_lazy_bodies` 모듈 | 검사하지 않는다 | `reached`가 켜질 때까지 미룬다(E8) |

Python은 첫 경우도 실행 전에는 모른다. Rust는 `T: Add<Output = T>` 같은 bound를 두고 본문을 선언 자리에서 검사하므로
둘째 경우도 잡는다. Cyber와 C++ · Zig는 bound를 요구하지 않아 선언이 짧다. 이 빈칸은 그 짧은 선언의 값이다.

### 4.10 도구들은 C API의 첫 사용자다

| 도구 | 구성 | C API 사용 |
|---|---|---|
| `cyber` CLI | `src/main.zig`, `src/cli.zig` | `cl_vm_evalx`/`eval_path`, CLI loader · resolver(`init_cli`), `resumeAtTimers` |
| REPL | Cyber로 쓴 `cy.repl`(`src/builtins/cy.cy:1253` 이하) | 자식 `cy.VM`에 `persist_main=true` eval, `.which`는 `VM.which`(`src/builtins/cy.zig:121-127`) |
| `cyber-lsp` | `src/lsp/server.zig`(2,586줄) 외 | `cl_vm_initx` + `init_cli`, `cl_vm_set_error_recovery(true)`, `cl_vm_set_symbol_info(true)`, `cl_vm_compile(..., skip_codegen=true)`(`:132-151`, `:977`), `cl_vm_symbol_at` · `symbol_refs(_to)` · `members_at` · `names_at` · `symbol_tokens` · `symbol_hints`, `cl_vm_format` |
| `cyber fmt` | `src/format.zig` · `src/format_cli.zig` | 파서만, `cl_vm_format`과 같은 코드 |
| `cyber doc` | `src/doc_cli.zig` | `docs/docs.md` · `agent-guide.md` · `api.json`을 내장, 가이드 예제를 VM으로 돌려 확인(`:575-606`) |

LSP의 특징은 별도 분석기가 아니라 같은 컴파일러를 매 편집마다 처음부터 돌리는 구조라는
점이다(`docs/specs/2026-11-12-lsp-design.md`). 컴파일러와 다른 증분 엔진을 쓰는 rust-analyzer와 다르다. Cyber 방식의
장점은 진단이 CLI와 정확히 같다는 것이고, 비용은 증분성이 없다는 것이다. 지연 본문은 오류 복구 모드에서 꺼지므로 LSP는
0.5.10의 시작 비용 개선을 받지 않는다. 또 `skip_codegen`으로 코드 생성을 건너뛰므로 0.5.12의 MIR 비용도 치르지 않는다.

`CL_HINT_PATTERN_LITERAL`(0.4.21)은 `regex.compile` · `peg.compile`에 넘긴 문자열 리터럴을 편집기에서 미리 컴파일해 보게
한다. 표준 라이브러리의 "문자열 안의 언어"를 정적 검사로 끌어내는 작은 장치다.

### 4.11 테스트 체계

`zig build test`(`build.zig:260-271`)는 여섯 스위트를 묶는다.

| 스텝 | 대상 | 규모(adade453, `rg` 집계와 실행 로그) | 누수 검사 |
|---|---|---|---|
| `behavior-test` | `src/behavior_test.zig`의 `Tests.`(`.cy` 케이스) · `Compile.` · `FFI.` 등 Zig 테스트 5개 | `Tests.`가 도는 케이스 1,739개(0.5.10은 1,250개). 기대는 `error` 979 · `pass` 574 · `panic` 186 | 케이스마다 `SafeAllocator`, 객체 수 0, trace 빌드는 refcount 합 0. 러너는 `src/test_runner.zig` |
| `lib-test` | `src/lib_test/*.zig`와 lib 모듈에 딸린 단위 테스트 | 214개. 그 가운데 `lib_test/` 170개(compile 40, session 29, api 22, await 21, limits 20, format 19, runtime 10, alloc_fail 6, mir 3), 나머지 44개는 `tokenizer` · `string` · `value` · `std.peg` 등 소스 파일 안의 테스트 | `src/unit_test_runner.zig`(0.5.11): 테스트마다 testing allocator, 누수 · 로그 오류는 실패 |
| `lib-standalone-test` | `examples/libcyber/{main,bind_module,host_tool,host_await}.c`를 C로 컴파일 · 실행 | 4개 | 예제가 직접 단언 |
| `cli-test` | `src/cli.zig`의 테스트 | 5개("Every body of the standard modules compiles.", 0.5.13의 "A stop in a C callback returns zeroes to C ..." 포함) | `unit_test_runner.zig` |
| `trace-test` | `src/trace_test.zig` | 11개(ARC retain/release 수) | `test_runner.zig` |
| `lsp-test` | `src/lsp/*.zig`의 테스트(`test.zig` 34개 외) | 46개 | `unit_test_runner.zig`. Windows · wasm 제외 |

이 판을 쓰며 `adade453`에서 `zig build behavior-test`와 `zig build lib-test`를 돌렸다(둘 다 Debug, macOS aarch64).
behavior는 네 shard가 'Tests passed: 435/435' · '435/435' · '435/435' · '434/434'이고(합 1,739, skipped 0) 종료 코드는
0이다. lib-test는 'All 214 tests passed.'다. 통과해도 Zig 0.17.1이 `failed command: ...` 줄을 찍으므로, 판정은 종료
코드와 통과 수를 적은 이 줄들로 한다.

나머지 네 스텝과 다른 빌드 모드는 이 장에서 돌리지 않았다. `cli-test`(20개)와 `lsp-test`(69개)는 10장의 재판정이
`adade453`에서 돌려 모두 통과했다. 0.5.13 릴리스 때의 16단계 검증 rc=0은 릴리스 뒤 커밋이
`docs/decisions/project_fork_release_ci.md` 끝에 적은 기록이다(기록 인용).

behavior 케이스는 파일 하나가 하나의 golden 테스트다. 기대는 파일 끝의 지시가 정한다(`src/behavior_test.zig:2219-2310`의
`case2`).

- `--cytest: error`: 뒤의 주석 줄이 기대 오류 리포트 전체다.
- `--cytest: panic`: 뒤의 주석 줄이 리포트의 머리와 꼬리다. 둘은 `[trace]`의 앞과 뒤에 적는다.
- `pass`: 성공을 기대한다.

기대 텍스트의 `@MainPath()`는 해석된 경로로 바뀐다.

케이스 목록은 파일 시스템을 훑어 만들지 않고 `run.case("...")`로 손수 적는다(`Runner`, `:33-51`. `Tests.`는 `:1916`).
케이스 1,739개는 `run.case` 1,737줄과, 작업 디렉터리를 바꿔 같은 파일을 다시 도는 `run.case2` 2줄을 더한 수다. 자동
발견이 없는데 등록 누락을 잡는 검사도 없고, 0.5.13에서 그 빈칸이 실제로 드러났다. `src/test` 아래 `--cytest:`가 든 파일
1,743개를 목록과 `comm`으로 대조하면 여덟이 `run.case` 목록에 없다.

- 넷은 `FFI.` 테스트가 따로 부르는 `ffi/*.cy`다(`:2096-2101`).
- 하나는 주석으로 꺼 둔 `control_flow/unreachable_error.cy`다(`:1826`).
- 나머지 셋 `functions/inline_arg_order.cy` · `functions/inline_ptr_args_stack_move.cy` ·
  `memory/coalesce_ptr_stack_move.cy`는 어디에도 등록돼 있지 않아 돌지 않는다. 셋 다 MIR 작업(0.5.12 ~ 0.5.13)에서 생긴
  회귀 시험이고, 0.5.13 Debug CLI로 직접 돌리면 통과한다(실행 확인). `f3dd45bc`에서도 미등록이고, 0.5.13 뒤에
  등록했다(10장 N-147).

0.5.10 판은 "1,249개 파일이 모두 목록에 있다"고 확인했다. 그 뒤에 셋이 빠졌다는 것은 이 불변식이 사람 손에만 달려
있었다는 뜻이다.

케이스는 `-Dtest-shards`(기본 4)개 프로세스가 나누어 돌리고(`testShard`, `:64-77`), `-Dtest-filter`가 경로 부분 문자열로
거른다(`CYBER_TEST_FILTER`, `:78-93`). 맞는 케이스가 없는 필터는 0개를 돌리고 통과한다.

케이스가 끝나면 살아 있는 객체가 없어야 한다는 불변식은 하네스의 `defer`에 있다.

```zig
// src/test/setup.zig:313-329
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

여기에 `project_test_leak_checks.md`(2026-11-15)가 두 층을 더했다. 첫째, 케이스마다 VM 전용 `SafeAllocator`를 둔다.
`VMrunner.deinit()`이 남은 블록 수를 돌려주고, 남은 블록이 있으면 `leaked N blocks in <경로>`로
실패한다(`src/test/setup.zig:140-151` · `:368-382`). 둘째, 커스텀 러너(`src/test_runner.zig`)가 테스트 함수마다
`testing.allocator`의 누수를 실패로 센다. 그 전에는 러너가 `deinit()`의 결과를 버려 누수 보고가 찍혀도 종료 코드가
0이었다.

0.5.11은 lib-test · cli-test · lsp-test에도 같은 일을 하는 `src/unit_test_runner.zig`를 붙였다. 이 러너는 Zig 기본
러너의 터미널 모드가 하던 일을 한다. 테스트마다 testing allocator와 Io를 두고, 누수나 로그 오류는 실패로 센다. 다만
할당마다 스택 트레이스를 기록하지 않는다. 기본 러너로는 lib-test 전체가 약 9분이었고 트레이스를 끄자 약 45초가
됐다(`docs/decisions/project_test_alloc_stack_traces.md`). 누수 위치가 필요하면 `CYBER_TEST_STACK_FRAMES`로 켠다.

이 불변식은 "모든 경로에서 ownership이 정확히 한 번 해제된다"는 06장 규칙의 실행 증거다. 증명은 아니다. 그래도 borrow
checker(독립 pass가 아니라 sema 안의 검사)가 놓친 이중 해제는 refcount 음수나 해제된 객체 접근으로, 놓친 move는 누수로
드러난다.

보조 장치는 다음과 같다.

- 할당 실패 퍼즈(`src/tools/alloc_fuzz/`): `ProbeAlloc`이 eval 하나의 N번째 할당을 실패시킨다. 이것을 N마다 새
  프로세스로 돌려 abort와 누수를 찾는다. 회귀용 `FailingAlloc` 테스트는 `src/lib_test/alloc_fail.zig`에 있다.
- MIR 단위 테스트(`src/lib_test/mir.zig`, 0.5.12): 컴파일러를 거치지 않고 MIR 본문을 손으로 조립해 검증기(`verify`),
  출력, 블록 배치를 본다("MIR: the verifier finds broken bodies." 등 3개). `.cy` 케이스로는 만들 수 없는 깨진 IR을 넣어
  볼 수 있는 유일한 층이다(04장).
- differential fuzz: `regex_fuzz_gen.py` · `peg_fuzz_gen.py` · `time_fuzz_gen.py` · `time_zone_fuzz_gen.py`가 입력을
  만들고 `*_fuzz_run.cy`가 Cyber 결과를 기준 구현과 대조한다(`src/tools/`). McKeeman의 방법을 표준 라이브러리 단위에 쓴
  것이다.
- 헤더 계약: lib 테스트 "Every function declared in cyber.h is exported."가 translate-c 선언의 모든 `cl*` 함수 주소를
  참조해 export 없는 선언을 링크 오류로 잡는다(0.4.5, F-51). Zig가 참조되지 않는 extern을 분석하지 않는 성질을 거꾸로
  이용한 검사다.
- 16단계 검증(`src/tools/verify.sh`): 순차 실행으로 약 9분이고 src를 바꾼 커밋 전에 돈다. 이 판에서는 돌리지 않았다(코드
  판독).
  - 1 ~ 4: Debug, ReleaseFast, ReleaseSafe, trace 끔의 `zig build test`
  - 5 · 6: lib-test 두 모드
  - 7: standalone
  - 8: wasm32-wasi 빌드
  - 9 ~ 12: wasmtime 실행 네 개
  - 13: ReleaseSafe CLI 빌드
  - 14: `docs/api.json` 최신성
  - 15 · 16: REPL과 stdin 파이프

  끝에는 Debug CLI를 다시 빌드한다. ReleaseSafe 바이너리는 누수('unreleased refcount')를 보고하지 않으므로, 그것으로 뒤
  확인을 하는 일을 막는 것이다(스크립트 머리 주석).
- CI(`.github/workflows/pr-build.yml`): ubuntu-24.04(x86_64-linux-gnu, selinux), macos-26-intel, macos-26(aarch64),
  windows-2022(gnu, msvc는 `-Dffi=false` 라이브러리), wasm32-wasi에서 돈다.
  - Windows 러너는 0.5.10에서 timer 테스트 둘이 실패했다. 호스트의 sleep이 VM 시계보다 몇 ms 일찍 끝나기 때문이다.
    그래서 하네스가 `cl_vm_next_timer`를 다시 읽는 루프로 바뀌었다(`docs/releases/0.5.10.md`,
    `src/lib_test/await.zig:333-345`). 플랫폼 차이가 API 계약("resume 뒤 다시 읽는다")으로 올라간 사례다.
  - macOS aarch64 러너는 Debug 테스트를 건너뛴다(`pr-build.yml:171`의 조건). 그 공백은 커밋 전 `verify.sh`가 메운다.
  - 0.5.11의 `net` 대기 때문에 Windows의 정적 `libcyber`와 C 예제가 `ws2_32`를 링크한다(`build.zig:313` · `:831`).

Rust의 ui 테스트는 rustc의 진단 텍스트를 `.stderr` 파일로 고정한다. Cyber의 `*_error.cy`는 같은 golden 방식이지만 기대
텍스트가 같은 파일의 주석에 있어 소스와 기대가 함께 움직인다. 반면 bless(기대를 자동 갱신하는 `--bless`) 도구는 저장소에
없다(`rg bless src docs/dev-notes.md` 결과 없음).

#### 예제로 보기: golden 비교를 직접 해 보기

아래 프로그램은 하네스의 `case2`가 하는 일의 뼈대를 `cy.VM`으로 옮긴 것이다. 이 형식의 요령은 케이스 전체가 그대로 실행
가능한 소스라는 점이다. 파일 하나에 소스와 기대가 함께 있지만, 기대를 적은 줄은 `--`로 시작하고 `--`는 Cyber의 주석이다.

```cy
-- x08_golden.cy
use cy

-- `text` is a case as `src/test` writes it: the source, `--cytest: <kind>`, then the report in comments.
fn check(name, text str) -> str:
    at := text.index('--cytest: ') ?else text.len()
    tail := text[at..].lines()
    kind := tail[0].replace('--cytest: ', '')
    expected := []str{}
    for tail[1..] |line|:
        expected.append(line[2..])
    vm := cy.VM()
    res := vm.eval(text)
    actual := switch kind:
        case 'error' => vm.compile_error_summary()
        case 'panic' => vm.panic_summary().lines()[0]     -- the head, without the trace
        else => ''
    if actual.trim() == expected.join('\n').trim():
        return 'ok   %{name}'
    return 'FAIL %{name} (code %{res.code})\n%{actual.trim()}'

moved := """xs := []int{1}
ys := move xs
print(xs.len())
--cytest: error
--CompileError: `xs` was moved at 2:12. Borrow it with `&xs` or clone it to use it here.
--
--eval:3:7:
--print(xs.len())
--      ^~
"""
print(check('move_error', moved))
print(check('index_panic', "xs := []int{1}\nprint(xs[1])\n--cytest: panic\n--panic: The index 1 is out of bounds.\n"))
-- The compiler changed its words, or the line moved: the case fails with the new text.
print(check('move_error, one line lower', '-- a comment\n' + moved))
```

```
ok   move_error
ok   index_panic
FAIL move_error, one line lower (code 2)
CompileError: `xs` was moved at 3:12. Borrow it with `&xs` or clone it to use it here.

eval:4:7:
print(xs.len())
      ^~
exit=0
```

앞의 두 케이스는 통과한다. 셋째는 소스 앞에 주석 한 줄을 더했을 뿐인데 실패한다. 진단의 의미는 그대로이고 줄 번호만 2 ·
3에서 3 · 4로 밀렸다.

문구와 위치를 글자까지 고정하는 방식의 이득과 비용이 여기서 함께 보인다. 이득은 문구가 나빠지는 변경이 diff로 드러난다는
것이고, 비용은 무관한 편집에도 기대를 고쳐야 한다는 것이다. 실제 하네스가 panic 케이스에서 머리와 꼬리만 맞추고 가운데를
`[trace]`로 비워 두는 것도 같은 까닭이다. trace에는 `core:1692` 같은 표준 라이브러리의 줄 번호가 들어가서 core를 고칠
때마다 움직인다(E4의 마지막 항목).

이 축소판에는 끝난 뒤의 불변식(객체 0, 블록 0)이 없다. 출력이 맞는 프로그램이 메모리를 새게 하는지는 기대 텍스트로 알 수
없어서, 하네스가 객체와 블록을 따로 센다.

### 4.12 빌드와 배포: `build.zig.zon` 의존

0.4.11부터 다른 Zig 프로젝트가 `build.zig.zon`에 의존을 적어 libcyber를 받는다. `build.zig`의 `lib` 스텝이
`installHeader("src/include/cyber.h", "cyber.h")`로 헤더를 아티팩트에 붙이고(`build.zig:171-189`), 받는 쪽은
`b.dependency("cyber", .{ .static = true }).artifact("cyber")`로 링크한다. 패키지의 `.paths`에는 `docs/docs.md`,
`docs/agent-guide.md`, `docs/api.json`도 들어 있다(`build.zig.zon`). 그래서 호스트는 빌드 때 표준 모듈의 API 목록을 읽어
허용 표를 만들 수 있다(0.4.14).

FFI의 기본값은 빌드마다 다르다. `lib` 스텝에서는 false이고(`build.zig:176-177`), CLI는 wasm과 musl 대상에서
false다(`build.zig:420`). 그래서 이 장에서 쓴 Linux 바이너리(musl, 정적)와 라이브러리에서는 `#[extern]` 함수를 호출하면
panic이 난다(실험 E2).

0.5.12에는 옛 코드 생성 경로로 빌드하는 옵션 `-Dmir=false`가 잠시 있었고, 0.5.13에서 없어졌다.

## 5. 소스 읽기 지도

| 질문 | 먼저 볼 곳 |
|---|---|
| C API 계약 | `src/include/cyber.h`(1,205줄, 전체가 주석 달린 명세), 특히 `:285-340`(설정), `:436-466`(eval · 세션), `:468-578`(await · timer · `cl_vm_wait`), `:580-610`(interrupt · fuel · 한도), `:633-765`(오류 · 복구), `:970-990`(interrupt · cleanup), `:1015-1028`(매개변수 규약), `:1086-1127`(모듈 바인딩 · `cl_mod_std`) |
| export 구현 | `src/lib.zig`(`cl_vm_evalx` `:331`, `cl_vm_next_timer` `:453`, `cl_mod_lazy_bodies` `:937`, `HostMem` `:44-84`) |
| 모듈 해석 · 적재 | `src/compiler.zig:1030`(core), `:2500-2545`(기본 loader), `:2547`(resolver 호출), `src/chunk.zig:751`, `src/cli.zig:50-100` · `:219-240`(CLI loader) |
| `#[bind]` | `src/sema_resolve.zig:908-924`, `src/mir_bc.zig:2179` · `:2234-2248`, `src/bc_emit.zig:504-524` · `:1361-1388`, `src/vm.c:998-1050` · `:2014-2028`, `src/vm.zig:1592-1640` |
| deny 검사 | `src/sema_expr.zig:945` · `:978-999` · `:4407-4411`, `src/cte.zig:1703`, `src/sema_func.zig:995`, `src/sema_resolve.zig:259` · `:775` · `:998-1016`, `src/sema_type.zig:1522`, `src/builtins/cy.zig:81`, `src/builtins/core.zig:2169`, `src/builtins/meta.zig:577-630` |
| 인자 소유 | `src/sema_func.zig:1888-1904`, `src/thread.zig:1038-1060` |
| core · std 바인딩 | `src/builtins/core.zig:41-306`, `src/std/*.zig`의 `bind`, `src/builtins/ffi_tramp.zig`, `src/builtins/c.zig:293-333` |
| 테스트 하네스 | `src/behavior_test.zig:33-93` · `:1916-1970` · `:2219-2310`, `src/test/setup.zig:119-151` · `:296-382`, `src/test_runner.zig`, `src/unit_test_runner.zig` |
| 도구 | `src/lsp/server.zig:132-151` · `:977`, `src/doc_cli.zig:575`, `src/builtins/cy.cy:1253` |
| 결정 기록 | `docs/decisions/project_embedding_*.md`, `project_deny_*.md`, `project_meta_load_root.md`, `project_capi_*.md`, `project_c_mem_funcs.md`, `project_compile_error_report.md`, `project_startup_compile_cost.md`, `project_test_leak_checks.md`, `project_test_alloc_stack_traces.md`, `project_std_*.md` |

## 6. 실험

예제는 모두 세션 scratchpad의 `ex/08/`에 있다(아래 출력의 `$EX/`). 0.5.10 판의 예제 파일은 남아 있지 않아서 본문의
코드에서 다시 만들었고, C 호스트는 본문의 발췌에 맞춰 새로 썼다. 돌린 방법은 다음과 같다.

- CLI는 `adade453`의 ReleaseSafe 빌드다(macOS aarch64, `--version`은 `Cyber 0.5.13-DEV build-0-local`).
- Linux는 같은 커밋의 aarch64 musl 정적 빌드를
  `docker run --rm -v <bin>:/c -v <ex/08>:/w -w /w alpine /c/cyber <파일>`로 돌렸다. "macOS · Linux 같음"이라 적은 곳만
  Linux에서도 돌린 것이다.
- C 호스트는 `zig cc -O1 -o X X.c -I<lib>/include <lib>/lib/libcyber.a`로 링크했고 macOS에서만 돌렸다. `<lib>`는
  `zig build lib -Doptimize=ReleaseSafe --prefix <lib>`의 산출물이다.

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

`(a|aa)*c`는 역추적 엔진에서 피보나치 수만큼 분기가 생기는 패턴이다. 이 예제는 5,000자에서 1초 안에 끝난다는 것만
단언했고, 시간 값 자체는 싣지 않았다. backreference를 거부하는 문구는 무엇이 안 되는지와 대신 어떻게 하는지를 함께
말한다. 이것이 3절의 진단 정책이다. `random.seed(42)` 뒤의 두 값은 두 플랫폼에서 같고 0.5.10의 값과도 같다.
`project_std_random.md`가 약속한 재현성이 확인된 것이다.

출력 전체가 0.5.10 판과 같다. 0.5.10 판을 처음 쓸 때 `'a' * 5000`은 'Can not find the symbol `*` for `str`.' 오류였고,
`!else` 블록이 끝까지 가는 꼴은 'An `!else` block must not reach its end. ...' 오류였다. 여기에는 둘 다 고친 판만
실었다.

### E2. FFI: macOS와 Linux musl의 차이 (`ffi.cy`)

```cy
use c

-- Bound from the host executable (dlopen(NULL)). Since 0.5.11 these signatures use a prebuilt trampoline, not TinyCC.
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

차이의 원인은 플랫폼이 아니라 빌드 기본값이다. `build.zig:420`이 musl과 wasm 대상의 FFI를 끈다. 선언은 컴파일되고,
호출할 때 런타임 panic이 난다는 점에 주의한다. 라이브러리 기본 빌드(`zig build lib`)도 FFI가 꺼져 있어서, C 호스트에서
같은 스크립트를 돌리면 같은 panic이 난다(실험 `lib_ffi.c`, macOS 실행 확인. 위치는 `eval:6:7 main:`).

반면 `use math` 뒤의 `math.acos(1.0)`은 라이브러리에서도 `0.0`을 낸다. 0.5.10 판은 이것을 "builtin 모듈의 extern 함수에
FFI 없이 도는 경로가 있다"고 읽었는데 틀린 추정이었다. `math.acos`는 `#[bind]`가 붙은 함수라서 Zig 구현이
묶인다(`src/std/math.cy:146-148`, `src/std/math.zig:26`의 `cFunc(acos)`). 선언에 달린 본문은 extern `c_acos`를 부르지만,
호스트 바인딩이 있으면 그쪽이 쓰인다. 이 점은 FFI 없는 라이브러리에서 `0.0`이 나온다는 실행 결과에서 읽은 것이다. FFI가
꺼진 빌드에서 사라지는 것은 `#[extern]`으로 선언한 함수뿐이다.

0.5.10 판을 처음 쓸 때의 `fn abs(x c_int)`는 'Could not find the symbol `c_int`.' 오류였다. C 타입 별칭은 `c` 모듈 안에
있다.

### E3. 지연 본문의 효과 (`p1.cy`, `p2.cy`)

`p1.cy`는 `print(1)`이고 `p2.cy`는 `use os` + `print(1)`이다. `cyber compile`의 덤프에서 함수 머리(`--N \``)를 셌다.

| | macOS 0.5.13 | Linux 0.5.13 | macOS 0.5.10(같은 방법으로 다시 셈) |
|---|---|---|---|
| `print(1)` | 137 | 137 | 111 |
| `use os` + `print(1)` | 205 | 206 | 168 |

0.5.10 값은 그 릴리스 노트의 "`use os` + `print(1)`이 컴파일하던 함수 696개가 168개"와 같다.

0.5.13에서 `print(1)`에 더 컴파일되는 함수는 26개다. `@await_fd`, `@fiber_sleep`, `Future[void]` · `FutureValue[void]` ·
`ScopeState` · `ScopeRunning`의 `@deinit` · `@destruct` · `@send` 인스턴스, `Duration.format` · `Duration.text`,
`[&]byte.const_span` 등이다(두 덤프의 함수 이름을 `comm`으로 대조). core의 프로그램 초기화와 `print` 경로가 fiber 대기와
scope를 지원하는 코드를 가리키게 된 결과다. 지연 본문이 "닿은 것만" 컴파일한다는 규칙을 지키는 한, core가 자랄수록 이
최소 개수도 늘어난다.

Linux에서 1개가 더 많은 것은 `#[cond=meta.system() == ...]` 뒤의 플랫폼 모듈(`os.linux.cy`와 `os.macos.cy`)이 다르기
때문으로 읽힌다(차이 나는 함수 이름은 확인하지 않았다). 덤프의 모양은 0.5.12에서 MIR과 함께 바뀌었지만 함수 머리 줄의
꼴은 같다.

### E4. 신뢰하지 않는 스크립트의 정책 (`host_policy.c`)

호스트는 resolver 허용 표(`core`, `math`, `json`, `regex`, `time`), `persist_main`, 세 deny를 켜고 한 VM에서 턴을 이어
간다. 핵심 부분은 다음과 같다.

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
    turn(vm, "use os str", "use os 'os'\n");
    turn(vm, "use c", "use c\n");
    turn(vm, "extern", "#[extern] fn getpid() -> i32\n");
    turn(vm, "raw ptr", "p := as[Ptr[int]] 8\n");
    turn(vm, "alloc", "q := alloc(int)\n");
    turn(vm, "spawn", "fn f() -> int:\n    return 1\nfut := spawn f()\n");
    turn(vm, "meta.load", "use meta\nconst s = meta.load('x.txt')\n");
    turn(vm, "session", "print(x + 2)\nprint(math.sqrt(16.0))\n");
    printf("validate(x)=%d before the panic\n", cl_vm_validate(vm, CL_BYTES("y := x\n")));
    turn(vm, "panic", "a := []int{1}\nprint(a[3])\n");
    turn(vm, "after panic", "print(math.pi > 3.0)\n");
    cl_vm_set_error_recovery(vm, true);
    turn(vm, "recovery", "print(1 + 'x')\nprint(undefined_name)\nprint(true + 1)\n");
    cl_vm_set_error_recovery(vm, false);
    printf("validate(x)=%d after the panic\n", cl_vm_validate(vm, CL_BYTES("y := x\n")));
```

0.5.13 출력(macOS):

```
[prelude] Success
[use os] CompileError kind=2 has_loc=0 line=0 col=0 len=0
  msg: Module `os` is not on the allowlist of this host.
[use os str] CompileError kind=2 has_loc=1 line=0 col=7 len=4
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
[meta.load] CompileError kind=2 has_loc=0 line=0 col=0 len=0
  msg: Module `meta` is not on the allowlist of this host.
  out: 42
  out: 4.0
[session] Success
validate(x)=0 before the panic
[panic] PanicError
  panic: The index 3 is out of bounds.

core:216:5 panic_oob:
    panic('The index %{x} is out of bounds.')
    ^
core:1692:9 Slice.@index_addr:
        panic_oob(idx)
        ^
main:2:7 main:
print(a[3])
      ^
  out: true
[after panic] Success
[recovery] CompileError kind=2 has_loc=1 line=0 col=6 len=1
  msg: Expected type `str`, found `int`.
  report 1: 1:6 Undeclared variable `undefined_name`.
  report 2: 2:6 Cannot find the symbol `+` for `bool`.
validate(x)=2 after the panic
CompileError: Undeclared variable `x`.

main:1:6:
y := x
     ^
```

읽을 점.

- 거부 여덟 개 뒤에도 `x`(40)와 `use math`가 살아 있다(`[session]`). 0.4.2에서는 컴파일 오류가 세션을 지웠는데(F-04 ·
  F-131), 그 문제가 고쳐졌다.
- panic 뒤에는 선언(`use math`)은 남고 지역 변수 `x`는 사라진다(`validate(x)`가 0에서 2로 바뀐다). 4.2절의 표를 실행으로
  확인한 것이다.
- `alloc(int)`는 타입 이름을 쓰지 않았는데도 막힌다. 검사가 결과 타입을 보기 때문이다.
- 오류 복구를 켜면 세 문장의 오류가 한 번에 온다. 첫 문장(`1 + 'x'`)의 오류 문구는 "`str`을 기대했는데 `int`"라고
  말한다. `+`가 `str` 쪽 오버로드로 맞춰진 결과로 보이지만 확인하지 않았다.
- resolver 거부(`use os`, `use c`)에는 위치가 없다(`has_loc=0`, 4.4절). 문자열 지정자를 쓴 `use os 'os'`만 위치가
  붙는다.
- 허용 표에 없는 `meta`는 resolver에서 걸리므로 `meta.load`까지 가지 않는다. `meta`를 허용한 호스트에서 `meta.load`가
  어떻게 되는지는 E7이 본다.
- 허용 표에서 `core`를 빼고 돌리면(`host_policy nocore`) 모든 턴이 'Module `core` is not on the allowlist of this
  host.'(`has_loc=0`)로 실패하고 `cl_vm_reset_pending`이 true가 된다(4.4절, 실행 확인).
- core의 줄 번호(`core:201` → `core:216`, `core:1618` → `core:1692`)와 새로 더한 두 턴을 빼면 출력은 0.5.10 판과 같다.

### E5. `#[bind]`, 오류 집합 경계, cleanup, 네 가지 한도 (`host_bind.c`)

호스트 모듈 `host`의 소스와 함수는 다음과 같다.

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
    // 값으로 받은 str은 호출자가 빌려 준다. 0.5.17 전에는 여기서 cl_str_deinit으로 놓았다.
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

스크립트의 `describe(e host.Err)`는 `else` 없는 `switch`로 두 이름만 다룬다. 그 뒤에 다음을 차례로 돌린다.

- cleanup
- `cl_vm_set_fuel(vm, 100000)` 아래의 무한 루프
- `wait_long()`. 50 ms 뒤에 다른 pthread가 `cl_vm_interrupt`를 부른다.
- 64 KiB 스택 상한 아래의 무한 재귀
- `cl_vm_memory_used + 4 MiB` 한도 아래의 배열 증가

0.5.13의 출력은 다음과 같다(macOS, 0.5.10 판과 같다).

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
  panic: The index 2 is out of bounds.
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

- 직접 호출이 집합 밖 이름을 돌려주면 `CHK_ERR_SET`이 panic으로 바꾼다. 호스트 프로세스는 산다.
- panic sweep에서 스크립트 값의 소멸자는 불리지 않지만 `cl_vm_add_cleanup`의 콜백은
  불린다(`cleanup: handle closed by the VM`). 정상 경로에서는 호스트가 `cl_vm_remove_cleanup`으로 등록을 지운다.
- 호스트 함수 안에서 막혀 있던 `wait_long`은 `cl_thread_interrupted`를 보고 돌아왔고, 다음 checkpoint에서 eval이
  `CL_ERROR_INTERRUPT`로 끝났다.
- 네 한도에 걸린 뒤에도 같은 VM이 다음 eval을 받고, 살아 있는 객체는 0이다.

### E6. 함수 값을 거친 `#[bind]` 호출의 오류 집합 (`probe_fv.c`)

같은 `host.check`를 함수 값으로 부른다. 케이스마다 별도 프로세스로 돌렸다.

```cy
-- [1]
use host
f := host.check
print(f('gone'))

-- [2]
use host
f := host.check
print(f('busy'))

-- [3]
use host
fn d(e host.Err) -> str:
    switch e:
        case .Busy: return 'busy'
        case .Denied: return 'denied'
f := host.check
print(d(f('gone')))

-- [4]
use host
f := host.check
_ = f('gone')
print('discarded')

-- [5]
use host
fn call(g fn(str) -> host.Err) -> host.Err:
    return g('gone')
print(call(host.check))
```

0.5.13 출력(macOS, 다섯 프로세스 모두 종료 코드 0):

```
[1] PanicError
  panic: A native function called through a function value or a trait returned `error.Gone`, which is not in `host.Err`.
  out: error.Busy
[2] Success
[3] PanicError
  panic: A native function called through a function value or a trait returned `error.Gone`, which is not in `host.Err`.
[4] PanicError
  panic: A native function called through a function value or a trait returned `error.Gone`, which is not in `host.Err`.
[5] PanicError
  panic: A native function called through a function value or a trait returned `error.Gone`, which is not in `host.Err`.
```

집합 밖 이름이 나오는 네 경로는 모두 호출 자리에서 스크립트의 panic이 되고 호스트는 산다. 집합 안 이름([2])은 그대로
통과한다. `_ =`로 받는 호출([4])은 받는 자리가 있으므로 검사한다.

0.5.10에서는 결과가 달랐다. 아래는 그때의 기록이고 이 판에서 다시 돌리지 않았다.

- [1]은 `out: error.Gone`을 찍고 Success로 끝났다. `host.Err` 타입의 값이 집합 밖 이름을 들고 검사 없이 흘렀다.
- [3]에서는 그 값이 `else` 없는 `switch`에 닿았다. ReleaseSafe 라이브러리의 Zig 안전 검사 'integer does not fit in
  destination type'에 걸려 호스트 프로세스가 abort했다(SIGABRT, 종료 코드 134, macOS · Linux). 같은 케이스를 한 호스트
  프로그램 안에서 다른 eval들과 이어 돌렸을 때는 abort 대신 멈췄다.

"호스트가 집합의 이름만 준다"는 전제가 깨지면 스크립트가 panic하는 것이 아니라 호스트가 죽었다. 이것이 10장 O-15이고,
0.5.11이 닫았다(4.3절).

### E7. `meta.load`의 파일 읽기 (`meta_load.cy`, `lib_meta.c`)

```cy
use meta
const s = meta.load('/etc/hosts')
print(s.len() > 0)
```

0.5.13 CLI(macOS · Linux 같음, 경로만 다름), 종료 코드 1:

```
CompileError: `meta.load` reads files under the directory of the main source. `/etc/hosts` leaves it. Copy the file next to the script, or pass its contents to the script.

$EX/meta_load.cy:2:11:
const s = meta.load('/etc/hosts')
          ^~~~~~~~~~~~~~~~~~~~~~~
```

같은 디렉터리의 파일(`meta.load('data.txt')`)은 읽히고, `meta.load('../10/x')`는 같은 오류다(`meta_load_rel.cy`).
라이브러리 호스트에서는 `lib_meta <uri> <deny> <path>`로 경우를 하나씩 돌렸다(macOS).

| main uri | deny 셋 | 경로 | 결과 |
|---|---|---|---|
| `main` | 켬 | `/etc/hosts` | '`meta.load` is not allowed. The host disabled C FFI for this script (`deny_ffi`), which also keeps it from reading files at compile time. Pass the file's contents to the script instead.' |
| `main` | 끔 | `/etc/hosts` | 'Cannot tell the directory of the main source.' |
| `/tmp/turn.cy` | 켬 | `/etc/hosts` | '`meta.load` is not allowed. ...' (0.5.10에서 파일이 읽히던 조합) |
| `/tmp/turn.cy` | 끔 | `/etc/hosts` | '`meta.load` reads files under the directory of the main source. `/etc/hosts` leaves it. ...' |
| `$EX/turn.cy` | 끔 | `data.txt` | `out: true`, Success |
| `$EX/turn.cy` | 켬 | `data.txt` | '`meta.load` is not allowed. ...' |
| `$EX/turn.cy` | 끔 | `../../CONVENTIONS.md`(실제로 있는 파일) | '... `../../CONVENTIONS.md` leaves it. ...' |
| `$EX/turn.cy` | 끔 | `link.txt`(`/etc/hosts`를 가리키는 심볼릭 링크) | '... `link.txt` leaves it. ...' |
| `scripts/turn.cy` | 끔 | `data.txt` | 'Cannot tell the directory of the main source.' |

0.5.10에서는 달랐다(그때의 기록). CLI는 `true`를 찍었고, 세 deny를 모두 켠 라이브러리 호스트에서 uri `/tmp/turn.cy`로
eval하면 `/etc/hosts`가 읽혔다(macOS · Linux). 컴파일 타임 파일 읽기가 세 deny 어느 것의 대상도 아니었던 것이다. 이것이
10장 O-14다.

0.5.13에서는 deny를 켠 호스트에서 어떤 uri로도 읽히지 않고, deny가 없어도 main 소스 디렉터리 밖은 읽히지 않는다(실행
확인).

### E8. host future + 자는 fiber, 그리고 `cl_mod_lazy_bodies` (`host_await_lazy.c`)

앞부분은 07장의 메커니즘을 호스트 루프 쪽에서 본다. `scope` 안에서 fiber 하나는 `host.ask(6).await()`를 하고, 다른
하나는 `time.sleep(20 ms)`를 한다. 호스트 루프는 다음과 같다.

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

뒷부분은 호스트 모듈 `lib`를 eager와 lazy로 싣고 `lib.good()`만 부른다. `lib`에서 `good()`은 정상이고 `broken()`은
`return 'not an int'`다. 0.5.13의 출력은 다음과 같다(macOS).

```
  CL_AWAIT #1: pending host futures=1, next timer <= 20 ms
  out: slept
  CL_AWAIT #2: pending host futures=1, next timer none
  out: answer 42
  -> Success
eager module:
  -> CompileError
  CompileError: Expected type `int`, found `str`.
lazy module:
  out: 1
  -> Success
lazy module, broken() reached:
  -> CompileError
  CompileError: Expected type `int`, found `str`.
lazy module, error recovery on (LSP mode):
  -> CompileError
  CompileError: Expected type `int`, found `str`.
```

첫 `CL_AWAIT`에서 timer는 pending 목록에 없다. timer는 VM이 완료하고, `cl_vm_next_timer`만 그것을 알린다. 호스트가
future를 완료하지 않고 timer까지 잔 뒤 resume하면 자는 fiber가 먼저 끝나서 `slept`가 먼저 나온다. 새로 쓴 호스트는 print
콜백이 바로 찍으므로 `slept`가 둘째 `CL_AWAIT` 줄 앞에 나온다. 순서의 뜻은 0.5.10 판과 같다.

뒷부분은 4.9절에서 말한 의미론적 대가를 보인다. 같은 모듈 소스가 eager로는 컴파일 오류이고 lazy로는 성공한다. lazy라도
`broken()`에 닿거나 오류 복구 모드이면 다시 오류다.

### E9. golden 테스트 파일과 CLI (`overflow_panic.cy`, `move_error.cy`)

behavior 케이스는 CLI 출력과 같은 텍스트를 파일 끝에 둔다.

```cy
type Buf:
    data []int

fn take(b Buf) -> int:
    return b.data.len()

b := Buf{data: {1, 2}}
n := take(move b)
print(b.data.len())

--cytest: error
--CompileError: `b` was moved at 8:16. Borrow it with `&b` or clone it to use it here.
--
--@MainPath():9:7:
--print(b.data.len())
--      ^
```

0.5.13 CLI의 출력은 다음과 같다. 경로만 플랫폼마다 다르고, Linux에서는 `/w/move_error.cy`다.

```
CompileError: `b` was moved at 8:16. Borrow it with `&b` or clone it to use it here.

$EX/move_error.cy:9:7:
print(b.data.len())
      ^
```

`overflow_panic.cy`는 `--cytest: panic` 케이스이고, 기대의 머리는 'panic: Integer overflow.', 꼬리는 `[trace]`다. CLI
출력은 'panic: Integer overflow.'와 `add` · `main` 두 프레임이다(macOS 실행 확인).

이 두 파일은 저장소에 등록하지 않았으므로 하네스로는 돌리지 않았다. CLI 출력이 하네스가 비교하는 형식과 같은 텍스트라는
것만 보였다.

### E10. 도구 (`messy.cy`)

`cyber fmt messy.cy`는 `fn  f( a int,b int )->int :` 꼴을 `fn f(a int, b int) -> int:`로 다시 쓰고 바뀐 경로를 출력한다.
`cyber doc --api retry`는 내장 `api.json`에서 모듈 `retry`의 함수 7개와 타입 2개를 찾아 시그니처와 doc 첫 줄을
찍는다(머리 줄은 'Module `retry` of Cyber 0.5.13-DEV: 7 functions, 2 types.'). 둘 다 macOS에서 실행해 확인했다.

## 7. 0.4.2 → 0.5.13: 무엇이 왜 바뀌었나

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
| 0.4.21 | `cl_thread_interrupted`, `cl_vm_add_cleanup`(F-210), interrupt가 `os.cmd` · 빈 `while:`에 닿음(F-208) | panic sweep에서 호스트 자원이 샜다 |
| 0.4.23 | `deny_ffi`, 할당 실패에 `NULL` · 빈 값 + `panic: OutOfMemory` | 허용 표 + `deny_raw_ptrs`로 남던 구멍이 `#[extern]`(`project_deny_ffi.md`) |
| 0.5.1 | `random`과 `cl_mod_bind_random` | |
| 0.5.7 | `#[bind]`의 오류 집합 경계 검사(`CHK_ERR_SET`), `CLReport.fix_title`, `CL_HINT_SWITCH_ELSE` | typed error set이 호스트 경계에서 거짓말을 할 수 있다 |
| 0.5.9 | `net` · `http`(CLI 전용) | |
| 0.5.10 | `retry`와 `cl_mod_bind_retry`, timer의 VM 내 처리와 `cl_vm_next_timer`, 지연 본문과 `cl_mod_lazy_bodies` | 시작 비용 퇴행(`project_startup_compile_cost.md`) |
| 0.5.11 | 표준 모듈 아홉(`encoding` · `hash` · `url` · `term` · `glob` · `csv` · `binary` · `compress` · `toml`)과 그 `cl_mod_bind_*`, `cl_mod_std`, `cl_vm_wait`. 간접 호출에도 `CHK_ERR_SET`(O-15). `meta.load`를 main 소스 디렉터리 안으로 가두고 `deny_ffi`가 막음(O-14). `deny_raw_ptrs`가 컴파일 타임 평가의 값에도(N-41). extern 함수의 지연 바인딩과 미리 만든 trampoline(`ffi_tramp.zig`). unit test runner가 실패 · 누수를 모아 보고 | 스크립트 CLI의 표면 확장, 0.5.10 판 이 장이 보인 두 구멍, 시작 비용의 남은 몫(TinyCC 컴파일) |
| 0.5.12 | 코드 생성이 트리 IR → MIR → 바이트코드로(`mir*.zig`, `bc_emit.zig`). `CHK_ERR_SET`을 붙이는 자리가 `mir_bc.zig`의 `genCall`로. C API는 그대로 | 04장 |
| 0.5.13 | `cl_thread_add_cleanup`, C 콜백 안에서의 정지 규칙(4.7절), 옛 코드 생성기 삭제(`bc_gen.zig`, `-Dmir`) | worker 스레드의 호스트 자원 정리, MIR 전환의 마무리 |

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
| `meta.load`는 호출 불가 | 0.5.10에서는 호출됐고 deny 셋을 지나 파일을 읽었다(O-14). 0.5.11부터 main 소스 디렉터리 안의 파일만 읽고 `deny_ffi`가 막는다. E7 |
| behavior 테스트 수작업 목록 | 그대로. 0.5.13은 `src/test`의 `.cy` 1,770개 가운데 케이스 파일 셋이 등록되지 않았다(4.11절, N-147) |
| `sema_type.zig`의 'Custom type requires a @host attribute.' 문구, `capi.zig`의 `clGetType` 등 낡은 참조, `docs/build.md`의 `test-trace` | 문구는 0.5.13의 `src/sema_type.zig:109`에 `@host`를 백틱으로 감싼 꼴로 남아 있었고, 0.5.13 뒤 'A custom type needs a `#[bind]` attribute.'로 고쳤다. 나머지 둘은 `rg`로 찾을 수 없음(정리됨) |
| `bind_module.c`의 `inject_module.c` 참조 | 0.5.11에서 고침 |

## 8. 열린 문제 · 건전성 구멍 · 미완 지점

1. 권한 모델의 완전성. 지금의 권한은 eval 설정 flag 셋과 모듈 이름 표다. 새 표준 모듈이 생길 때마다 표면이
   넓어지고(`net`, `http`, `os.cmd`), 호스트는 표를 갱신해야 한다. 0.5.1과 0.5.10의 릴리스 노트가 "허용 표를 쓰는
   호스트는 `random` · `retry`를 더해야 한다"고 적은 것이 그 비용이고, 0.5.11은 한 번에 모듈 아홉을 더했다.

   object-capability 쪽으로 가려면 파일과 프로세스 권한이 값(`fs: Fs`)으로 전달되고, 그 값이 typed error set처럼
   시그니처에 나타나야 한다. 이것은 `project_error_sets.md`가 다음 과제로 남긴 effect의 R 채널(context)과 같은 문제다.
   질문은 둘이다. R 채널을 "capability 값의 집합"으로 정의하면 `deny_*` flag를 없앨 수 있는가? 그때 `meta.load` 같은
   컴파일 타임 효과는 어떤 채널에 속하는가?

   0.5.11이 `meta.load`를 `deny_ffi`에 묶은 것은 flag의 뜻을 넓혀 구멍을 막은 것이다. "FFI 금지"가 "컴파일 타임 파일
   읽기 금지"도 뜻하게 됐고, 이것은 flag와 효과가 1:1이 아니라는 신호다.
2. 신뢰 판정의 이원화. `is_std_module_uri`(이름)와 `is_builtin`(bind 함수의 표시)이 서로 다른 집합이다. 0.5.13에서는
   `retry` · `url` · `glob`이 앞쪽에만 든다(10장 S-6, 4.5절). 두 결정 문서의 "남은 것"은 호스트가 자기 loader로 주는
   모듈을 면제하려면 loader 결과에 flag를 더해야 한다고 적었다(`project_deny_raw_ptrs.md`, `project_deny_ffi.md`). 두
   판정을 그런 flag 하나로 합칠 수 있는지는 열려 있다.
3. FFI 경계의 동적 검사 범위. 0.5.10까지 `CHK_ERR_SET`은 직접 호출에만 있었고, 함수 값 경로로 온 집합 밖 이름은 호스트를
   abort시켰다(O-15). 0.5.11은 반환이 닫힌 오류 집합인 모든 간접 호출 뒤에 검사를 붙여 이것을 닫았다(4.3절, E6). 비용은
   명령 하나다. 피호출자가 host 함수인지 모른 채 내는 명령이라서, Cyber 함수를 값으로 부를 때도 같은 명령이 돈다.

   남은 질문은 검사를 붙이는 자리다. host 함수를 값으로 만들 때만 검사 래퍼(thunk)를 씌우면 Cyber 함수의 간접 호출은
   비용이 없다. 두 방식의 차이를 재 본 기록은 없다.

   또 검사는 "반환 타입이 닫힌 집합"일 때만 붙는다. 그래서 집합이 구조체 필드나 컨테이너 원소로 들어 있는
   반환값(`#[bind] fn f() -> Pair` 꼴)은 대상이 아니다(코드 판독, 실행하지 않음).
4. 같은 주소 공간. 언어 검사와 런타임의 정확성이 유일한 경계다. 그런데 런타임 안쪽에는 `catch fatal()`이 남아
   있다(`project_capi_alloc_failure.md` "남은 것"). 하드웨어 경계를 주는 길은 둘이다. 하나는 프로세스 분리로,
   tars-agent가 스크립트 VM을 별도 프로세스로 두는 안이다. 다른 하나는 Wasm 대상(`wasm32-wasi` 라이브러리, 0.4.19)이다.
5. 컴파일 결과의 캐시. 지연 본문의 다음 단계로 core와 std의 파싱 · sema 결과를 직렬화할 수 있는가? 바이트코드는 호스트
   함수 포인터를 즉시값으로 품고(4.3절), 템플릿 인스턴스와 cte 값은 sema 상태에 흩어져 있다. 그래서 캐시 키에 컴파일
   옵션(`deny_*`, 플랫폼 `#[cond]`)과 호스트 바인딩 표가 함께 들어가야 한다. V8 snapshot은 힙 전체를 직렬화하고 외부
   참조 표로 함수 포인터를 다시 붙인다. 같은 방식을 Cyber의 `CALL_HOST` 즉시값에 적용할 수 있는지가 첫 질문이다.
6. 지연 본문의 비단조성. 호스트 모듈을 lazy로 싣느냐에 따라 컴파일 성공 여부가 달라진다(E8). 표준 모듈에서는 "모든
   본문이 컴파일된다" 테스트가 이 문제를 막지만, 호스트 모듈에는 그런 테스트가 강제되지 않는다. 문서의 답은 호스트
   모듈에도 오류 복구 모드 검사를 권하는 것이다(`docs/docs.md` "Checking bodies on use.").
7. 생성적 테스트. 지금의 불변식(객체 0, refcount 0, 누수 블록 0)은 사람이 쓴 1,739개 케이스에 걸린다. borrow checking의
   건전성을 겨냥하려면 Csmith처럼 무작위 프로그램을 만들고 ASan 빌드 VM으로 돌리는 생성기가 필요하다. 문법이 들여쓰기
   기반이고 타입 규칙이 크기 때문에 "검사를 통과하는 무작위 프로그램"을 만드는 것 자체가 과제다.
8. ABI 진화. `CLEvalConfig`에 필드가 붙을 때마다 호스트 재컴파일이 필요하다. 1.0 뒤에는 크기 필드나 setter
   함수(`cl_vm_set_deny_ffi`) 같은 확장 가능한 형태가 필요하다. `CLBackend`에 남은 `CL_JIT` · `CL_LLVM`은 구현이 없다.
9. `use` 거부 오류의 위치. resolver가 거부한 `use`는 0.5.13에서도 `has_loc=0`이다(E4, 10장 S-10의 이 장 몫). 그래서 LLM
   피드백과 LSP 진단에 줄이 없다. CLI에서 없는 모듈을 가져올 때(`use nosuch`)도 'The path `.../nosuch` does not
   exist.'에 파일 이름만 붙고 줄이 없다(실행 확인).
10. 로더가 둘이다. CLI의 loader와 라이브러리 기본 loader(`default_loader`)가 따로 있어서 같은 `use`가 한쪽에서만 풀린다.
    0.5.13에서 `use glob` · `use hash` · `use term`은 CLI에서는 되고, 라이브러리 기본 loader에서는 'Failed to load the
    module `os`.'로 실패한다(4.4절, 10장 N-145). 표준 모듈이 다른 표준 모듈을 `use`할 때 그 의존이 라이브러리에서도
    실리는지를 지키는 시험이 없다. 모듈 표 하나에 "CLI 전용"을 표시하고 두 loader가 그 표를 읽게 하면 닫힌다.
11. 등록을 사람이 한다. behavior 시험의 목록은 사람이 적는데, 0.5.13의 목록에는 케이스 파일 셋이 빠져 있다(4.11절, 10장
    N-147, 0.5.13 뒤 등록). 디렉터리를 훑어 `--cytest:` 파일이 모두 등록됐는지 보는 단위 시험 하나로 막을 수 있다.

## 9. 이해도 확인 Q&A

Q1. Lua C API는 가상 스택으로 값을 넘기는데 Cyber는 왜 그러지 않는가. 그 선택이 호스트 쪽 오류의 종류를 어떻게 바꾸는가.

A. Cyber의 값은 태그 없는 정적 타입 슬롯이고, 호스트 함수의 인자는 `#[bind]` 선언이 정한 크기와 순서대로 프레임에
놓인다(`CALL_HOST`가 `fp_end = stack + base + 4`). 가상 스택은 값마다 타입 태그가 있어야 의미가 있는데 Cyber에는 그
태그가 없다. 그래서 호스트는 선언 순서대로 `cl_thread_*`를 부른다.

호스트가 실수했을 때 드러나는 모습도 다르다. Lua에서는 `lua_tointeger`가 0을 돌려주는 식의 동적 실패로 드러나지만,
Cyber에서는 다른 매개변수의 바이트를 조용히 읽는다(헤더가 명시). 대신 슬롯을 그대로 읽으므로 경계 비용이 없다. 경계
타입의 정본은 C 코드가 아니라 Cyber 선언 문자열이다. WIT에서 양쪽을 생성하는 Wasm component model과는 이 점이 다르다.

Q2. 허용 표를 loader가 아니라 resolver로 만들어야 하는 이유를 두 가지 들고, resolver 방식에도 남는 함정 하나를 말하라.

A. loader는 모듈당 한 번 불리고 이름만 받는다. 여기서 두 가지 이유가 나온다. `core`가 `meta`를 먼저 올리므로 스크립트의
`use meta`는 loader를 부르지 않는다. 또 `math`가 `c`를 가져오므로 `c`를 이름으로 막으면 `math`가 깨진다. resolver는
`use`마다 `curUri`를 받으므로 `main`의 `use`만 거를 수 있다.

함정은 main의 암묵적 `core`도 `curUri = main`으로 resolver에 온다는 것이다(`src/compiler.zig:1030`). 표에 `core`가
없으면 첫 컴파일부터 실패하고 세션이 reset 대기가 된다(E4). 또 거부된 `use`의 오류에 위치가 없다.

Q3. `deny_raw_ptrs`가 역참조 · 인덱스 · 캐스트를 막지 않고 "결과 타입"을 보는 이유는 무엇이고, 이 설계가 놓치는 경로는
무엇인가.

A. 위험한 연산을 하나씩 막으면 새 연산이나 추론 경로(`alloc(int)`, `StaticMap.get`의 `?Ptr[V]`)가 생길 때마다 구멍이
난다. 값 자체가 사용자 chunk에서 생길 수 없으면 역참조할 대상이 없다. 판정은 노드의 chunk로 하므로 core 제네릭의 본문은
면제된다.

놓친 경로가 둘 있었고 0.5.11이 닫았다.

- 컴파일 타임 평가(`cte`)는 `semaExpr`를 거치지 않아서 raw 포인터 값이 만들어졌다(N-41). 지금은 `src/cte.zig:1703`이
  같은 검사를 부른다.
- raw 포인터 없이 닿는 효과로 `meta.load`가 있었다(O-14, E7).

남은 경로도 있다. 면제를 uri 이름으로 판정하므로, 호스트가 그 이름으로 해석해 준 모듈은 면제된다.

Q4. `#[bind] fn f() -> E`의 직접 호출과 함수 값 호출에서 집합 밖 이름이 각각 어떤 결과를 내는가. 왜 이 비대칭이 생겼고
어떻게 닫을 수 있는가.

A. 0.5.13에서는 둘 다 panic이고 호스트는 산다(E5 · E6). 직접 호출의 문구는 'Native function `host.check` returned
`error.Gone`, which is not in `host.Err`.'이고, 함수 값 호출의 문구는 'A native function called through a function value
or a trait returned `error.Gone`, which is not in `host.Err`.'다. 문구가 다른 까닭은 간접 호출의 검사가 피호출자를
모르고 반환 타입만 알기 때문이다.

0.5.10까지는 비대칭이었다. 검사가 피호출자를 정적으로 아는 자리에만 붙어서, 함수 값 호출에서는 집합 밖 이름이 그대로
흘렀다. 그 값이 `else` 없는 `switch`에 닿으면 호스트 프로세스가 abort했다(O-15).

닫는 길은 셋이었다.

- (a) 간접 호출마다 검사한다.
- (b) host 함수를 값으로 만들 때 검사하는 래퍼(thunk)를 씌운다.
- (c) `switch`의 기본 분기를 panic으로 한다.

0.5.11은 (a)를 골랐다(`mir_bc.zig:2234-2248`). 반환이 닫힌 집합인 간접 호출에만 붙으므로 대부분의 간접 호출은 비용이
없다. (b)는 Findler · Felleisen의 higher-order contract가 함수 값에 쓰는 wrapper와 같은 해법이다. Cyber 함수의 간접
호출에 비용을 더하지 않지만, 함수 값의 표현(포인터 하나)을 바꿔야 한다.

Q5. 0.5.10에 들어온 지연 본문은 Zig의 lazy analysis와 무엇이 같고 무엇이 다른가. 다른 점이 왜 필요했는가.

A. 같은 점은 참조된 함수만 sema와 코드 생성을 거친다는 것이다. 다른 점은 지연하는 범위다. Zig는 모든 소스를 지연하지만,
Cyber는 builtin과 표준 모듈, 그리고 `cl_mod_lazy_bodies`를 부른 호스트 모듈만 지연하고 사용자 소스는 전부 검사한다. 쓰지
않는 함수의 오류도 사용자(와 LLM)에게 보여야 하기 때문이다. 표준 모듈은 "모든 본문이 컴파일된다" 테스트가 대신 지킨다.

예외도 필요했다. vtable이 IR에 없으므로 trait 구현은 `resolveImplFuncs`가 검사 대상으로 켠다. 런타임이 이름으로 찾는 `@`
hook은 언제나 검사한다.

오류 복구 모드는 지연하지 않으므로 LSP는 이 개선을 받지 않는다. 0.5.11은 같은 표시(`lazy_bodies`)를 extern 함수의
바인딩에도 써서, 표준 모듈의 extern은 처음 불릴 때 묶는다(4.9절).

Q6. panic 뒤 `persist_main` 세션에서 지역 변수는 사라지고 선언은 남는다. 이것이 메모리 모델의 어떤 결정에서 나오며,
호스트 자원에는 어떤 문제를 남기는가.

A. panic은 unwind하며 소멸자를 부르는 대신 eval의 힙을 통째로 쓸어 낸다(05장). 지역 변수의 슬롯이 가리키던 힙이
사라지므로 지역 변수를 살릴 수 없다. 선언(함수, 타입, `use`)은 컴파일러 상태라서 남는다.

소멸자가 불리지 않으므로 스크립트 값이 대신하던 호스트 자원(파일, 자식 프로세스)이 샌다. 0.4.21의 `cl_vm_add_cleanup`은
sweep 때 한 번 부를 콜백의 표를 두어 이를 보완한다(E5).

Q7. behavior 테스트의 "끝에 객체 0, refcount 합 0, 새는 블록 0" 불변식은 borrow checker의 어떤 오류를 잡고 어떤 오류를
잡지 못하는가.

A. 잡는 것은 다음과 같다. 누수는 케이스마다 할당 위치까지 잡는다.

- 놓친 release(누수)
- 이중 release. refcount가 음수가 되거나 해제된 객체에 접근하면 trace 빌드에서 panic이 난다.
- 놓친 move로 인한 복사 누수

잡지 못하는 것은 다음과 같다.

- 해제된 메모리를 읽었지만 값이 우연히 맞는 경우(ASan이 아님)
- 테스트가 실행하지 않는 경로
- borrow checking이 거부해야 했는데 통과시킨 프로그램이 런타임에 우연히 무해한 경우

그래서 남은 과제가 생성적 테스트와 ASan 빌드다(8절 7).

Q8. `cl_vm_next_timer`가 생긴 뒤 호스트 루프는 "resume 뒤 다시 읽는다"를 지켜야 한다. 이 계약이 왜 API 문서에
올라갔는가.

A. timer는 VM이 완료하고 pending 목록에 없다. 호스트 future와 timer를 함께 기다리는 eval은 `CL_AWAIT`로 나오고, 호스트가
다음 timer 시각까지는 resume해야 자는 fiber가 이어 간다.

그런데 Windows CI 러너에서 호스트의 sleep이 VM 시계보다 몇 ms 일찍 끝났다. resume 시점에 timer가 아직 due가 아니었고, 한
번만 자는 테스트가 실패했다. 그래서 "resume 뒤 `CL_AWAIT`면 `cl_vm_next_timer`를 다시 읽는 루프"가 계약이 됐다(0.5.10,
`src/lib_test/await.zig:334-340`). 플랫폼의 시계 차이가 API 수준의 규칙이 된 사례다. 0.5.11의 `cl_vm_wait`는 이 루프의
"다음 timer까지 잔다" 부분을 VM 쪽 함수로 준다(4.8절).

Q9. `regex`는 매칭 루프를 Zig로, 파서와 컴파일러를 Cyber로 나눴다. 이 나눔의 근거와 경계 설계(무엇이 경계를 넘는가)를
설명하라.

A. 근거는 측정이다. PikeVM 단계를 VM에서 돌리면 1 MB · 스레드 4개에 약 160 ms가 걸려 로그 크기의 입력에
느렸다(`project_std_regex.md` 결정 3). 그래서 입력 크기에 비례하는 바이트 루프만 Zig로 두고, 패턴 크기에 비례하는 파싱 ·
검사 · 코드 생성은 Cyber로 둔다.

경계를 넘는 것은 `[]int` 하나(머리, 리터럴 접두사, 집합, 명령)와 입력 문자열이다. Zig 쪽은 상태가 없다. 호출마다 작업
메모리를 잡았다가 놓고, 일정 단계마다 interrupt flag를 본다. `Regex`의 필드가 private이라서 사용자가 프로그램을 지어내
Zig 루프에 넘길 수 없다. 이 마지막 점이 경계의 안전을 지키는 장치다.

Q10. Cyber의 권한 장치를 "sandbox"나 "capability-based"라고 부르면 안 되는 이유는 무엇인가.

A. sandbox는 보통 프로세스나 주소 공간의 격리를 뜻하는데, 스크립트는 호스트와 같은 주소 공간에서 돈다. capability는
권한이 위조할 수 없는 값으로 전달되는 것이다. Cyber의 권한은 VM 설정 flag와 모듈 이름 표이고 스크립트 안에서 값으로
흐르지 않는다. 정확한 이름은 "컴파일 타임 표면 축소(deny-list) + import allowlist"다.

## 10. 참고

논문 · 문서.

- J. K. Ousterhout, "Tcl: An Embeddable Command Language", USENIX Winter Conference, 1990.
- R. Ierusalimschy, L. H. de Figueiredo, W. Celes, "Lua: An Extensible Extension Language", Software: Practice and
  Experience 26(6), 1996.
- R. Ierusalimschy, L. H. de Figueiredo, W. Celes, "Passing a Language through the Eye of a Needle", ACM Queue 9(5),
  2011; CACM 54(7), 2011.
- J. B. Dennis, E. C. Van Horn, "Programming Semantics for Multiprogrammed Computations", CACM 9(3), 1966.
- M. S. Miller, "Robust Composition: Towards a Unified Approach to Access Control and Concurrency Control", PhD thesis,
  Johns Hopkins University, 2006.
- K. Thompson, "Regular Expression Search Algorithm", CACM 11(6), 1968.
- R. Cox, "Regular Expression Matching: the Virtual Machine Approach", 2009(웹 문서).
- B. Ford, "Parsing Expression Grammars: A Recognition-Based Syntactic Foundation", POPL 2004.
- R. Ierusalimschy, "A Text Pattern-Matching Tool Based on Parsing Expression Grammars", Software: Practice and
  Experience 39(3), 2009.
- R. B. Findler, M. Felleisen, "Contracts for Higher-Order Functions", ICFP 2002.
- J. G. Siek, W. Taha, "Gradual Typing for Functional Languages", Scheme and Functional Programming Workshop, 2006.
- W. M. McKeeman, "Differential Testing for Software", Digital Technical Journal 10(1), 1998.
- B. P. Miller, L. Fredriksen, B. So, "An Empirical Study of the Reliability of UNIX Utilities", CACM 33(12), 1990.
- X. Yang, Y. Chen, E. Eide, J. Regehr, "Finding and Understanding Bugs in C Compilers", PLDI 2011.
- E. Czaplicki, "Compiler Errors for Humans", Elm 블로그, 2015-06-30.
- Rust RFC 1644, "Default and expanded errors for rustc".

저장소.

- 계약: `src/include/cyber.h`, `docs/docs.md` "libcyber." 절(`:9800` 이하), `docs/history/embedding_cli.md`.
- 결정: `docs/decisions/project_embedding_agent_loop.md`, `project_embedding_module_allowlist.md`,
  `project_deny_raw_ptrs.md`, `project_deny_ffi.md`, `project_capi_header_sync.md`, `project_capi_alloc_failure.md`,
  `project_compile_alloc_failure.md`, `project_c_mem_funcs.md`, `project_memory_limit.md`, `project_stack_limit.md`,
  `project_vm_interrupt.md`, `project_vm_validate.md`, `project_session_methods.md`, `project_compile_error_report.md`,
  `project_startup_compile_cost.md`, `project_meta_load_root.md`, `project_test_leak_checks.md`,
  `project_test_alloc_stack_traces.md`, `project_std_regex.md`, `project_std_peg.md`, `project_std_random.md`,
  `project_std_time.md`, `project_std_path.md`, `project_std_json_toon.md`, `project_net.md`, `project_os_cmd.md`,
  `project_merge_sort.md`, `project_cli_doc.md`, `project_repl_*.md`, `project_fmt.md`.
- 설계: `docs/specs/2026-11-12-lsp-design.md`.
- 릴리스: `docs/releases/0.4.4.md` · `0.4.5.md` · `0.4.8.md` · `0.4.9.md` · `0.4.10.md` · `0.4.11.md` · `0.4.13.md` ·
  `0.4.14.md` · `0.4.19.md` · `0.4.21.md` · `0.4.23.md` · `0.5.7.md` · `0.5.10.md` · `0.5.11.md` · `0.5.12.md` ·
  `0.5.13.md`.
- 예제 · 테스트: `examples/libcyber/*.c`, `src/lib_test/*.zig`, `src/behavior_test.zig`, `src/test/setup.zig`,
  `src/tools/verify.sh`, `src/tools/alloc_fuzz/`.
- 관련 장: [05 VM 런타임](05-vm-runtime.md), [06 ownership · borrow](06-memory-ownership.md), [07 코루틴과
  동시성](07-coroutines-concurrency.md), [09 에이전트 루프와 로드맵](09-agent-loop-and-roadmap.md), [10 발견
  표](10-findings-register.md).
