# 시작 · 컴파일 비용 점검 (0.4.3 → 0.5.9 뒤)

작성일 2026-12-06. 측정 대상 HEAD `e6ed7336`. 측정 결과, 손볼 후보, 그중 1 · 2 · 4번을 한 결과를 적는다.

## 측정 방법

- M1 Max, 모두 `zig build cli -Doptimize=ReleaseSafe`. 비교 버전 0.4.3 · 0.4.13 · 0.5.0 · 0.5.5 · HEAD는 각 태그
  worktree에서 빌드하고, 벤치 파일도 그 버전의 것을 쓴다.
- wall time: `hyperfine -N -w 3 -r 20`. 본문 시간: 스크립트가 찍는 `time:`의 중앙값(15회, alloc 5회).
- 프로파일: `-Dstrip=false`로 다시 빌드하고 `xctrace record --template 'Time Profiler' --all-processes`를 켠 채 같은
  명령을 500번 돌린다. 그 뒤 `xctrace export`의 time-profile 표를 함수별 inclusive와 self로 집계한다. 1 ms 샘플이라
  실행당 ms로 읽힌다.
- 도달 함수 추정: `cyber compile`의 덤프에서 `--N \`fn ...\`` 머리와 `.call: ... N`으로 호출 그래프를 만든다. 뿌리는
  `--start`, `@`로 시작하는 함수, 람다다. `fn_vm`과 vtable 경로는 못 보므로 근사다.

## 결과

본문 시간은 그대로다(ms).

| 벤치 | 0.4.3 | 0.5.0 | 0.5.5 | HEAD |
|---|---|---|---|---|
| `fib/fib.cy` | 19.3 | 20.5 | 20.3 | 20.4 |
| `for/for.cy` | 27.0 | 28.1 | 28.0 | 27.8 |
| `heap/heap.cy` | 20.1 | 19.8 | 20.0 | 19.7 |
| `fiber/fiber.cy` | 20.8 | 15.8 | 16.0 | 15.9 |
| `string/index.cy` | 54.8 | 54.9 | 54.8 | 54.8 |
| `string/index_rare.cy` | 31.6 | 31.5 | 31.6 | 31.7 |
| `alloc/alloc.cy` | 585.8 | 545.1 | 542.8 | 542.2 |

wall time은 모든 벤치에서 늘었고, 늘어난 만큼이 거의 로드(컴파일) 시간이다.

| 벤치 | 0.4.3 | 0.5.0 | HEAD | HEAD 메모리 |
|---|---|---|---|---|
| `fib` | 29.3 | 34.8 | 38.9 (+33%) | 9.5 → 15.1 MiB |
| `for` | 37.9 | 43.7 | 47.4 (+25%) | 30.9 → 35.9 MiB |
| `heap` | 30.1 | 34.7 | 38.9 (+29%) | 10.2 → 15.6 MiB |
| `fiber` | 38.0 | 37.7 | 42.4 (+12%) | 26.8 → 32.3 MiB |
| `string/index` | 77.9 | 82.6 | 86.3 (+11%) | |
| `string/index_rare` | 54.5 | 59.2 | 64.2 (+18%) | |
| `print(1)` | 6.7 | 8.5 | 10.1 (+52%) | 7.5 → 10.1 MiB |
| `use os` + `print(1)` | 9.2 | 13.9 | 18.3 (+99%) | 9.5 → 15.0 MiB |

`use os` 하나의 비용이 2.5 ms에서 8.2 ms가 됐다. 벤치가 모두 `use os`를 쓰므로 퇴행의 대부분이 여기서 온다. 예제는
`port_scanner.cy`(193줄)가 39 ms, `fmt.cy`(777줄)가 36 ms이고, 거의 다 컴파일 시간이다.

`use os` + `print(1)` 한 번의 단계별 시간(ms, inclusive):

| 단계 | 0.4.3 | HEAD |
|---|---|---|
| 전체 | 8.3 | 16.6 |
| dyld(프로세스 시작) | 1.9 | 2.0 |
| `loadChunk`(토큰 · 파싱 · use) | 2.6 | 3.6 |
| `resolveChunkSyms` | 1.0 | 1.7 |
| `semaChunkFuncs` | 1.0 | 4.9 |
| `bc_gen.genAll` | 0.8 | 3.2 |
| `initBindLib`(실행 시) | 0.8 | 1.1 |

core와 std가 커지는 만큼 쓰지 않는 본문의 sema와 코드 생성이 모든 프로그램의 시작 비용이 된다. 컴파일하는 함수의 수는
`print(1)`이 197 → 341, `use os` + `print(1)`이 348 → 696으로 늘었고, `port_scanner.cy`는 1274다. 그런데 도달 근사로
보면 그 가운데 일부에만 도달한다. `print(1)`은 341개 중 약 60개(명령 13%), `use os`는 696개 중 약 119개(명령 11%),
예제들은 함수의 31 ~ 43%(명령 29 ~ 57%)다.

## 손볼 후보 (효과 큰 순)

1. std와 core의 함수 본문을 쓰일 때만 검사하고 생성한다. 지금 `semaChunkFuncs`는 `c.funcs`에 든 비템플릿 함수를 모두
   돈다.
   - 사용자 청크는 지금처럼 다 검사한다. 쓰지 않는 함수의 오류도 보이게 하려는 것이다.
   - builtin과 std 청크만, 본문에 처음 닿을 때 작업 목록에 넣는다. 닿는 길은 호출, 함수 값, vtable, `@init`류 hook,
     bind, 임베딩 조회다.
   - 예상: `semaChunkFuncs` + `genAll` 8 ms 가운데 작은 스크립트에서 6 ms 안팎을 줄인다.
   - 위험: vtable과 trait 구현, 임베딩 API의 이름 조회, REPL, `meta`의 반사, recover 모드, 캐시된 실패 본문.
2. `ArgBorrows`(`src/sema_func.zig:703`)가 256칸 배열 8개라 `matchFuncSig` 호출마다 약 20 KB를 채운다. 그 memset이
   전체의 약 6%(1 ms)다. 인자 수만큼만 초기화하거나, 작은 인라인 칸을 두고 넘치면 할당하게 바꾼다. 작고 안전한 수정이다.
3. `initBindLib`가 실행마다 TinyCC로 libc 트램펄린을 컴파일한다(1.1 ms, `tcc_compile` · `newTccState`). 자주 쓰는 libc
   서명은 미리 만든 Zig 트램펄린으로 두거나, 처음 부를 때 묶는다.
4. 파싱 쪽에서는 토큰 배열이 자라면서 생기는 해제 memset(ReleaseSafe의 0xaa)이 약 2%다. 소스 길이로 용량을 미리 잡는다.
   `semaCancelPad`(1.1 ms, 대부분 `semaDestructBlock3`)와 `ct_inline.evalStmts`(1.0 ms)도 새로 생긴 비용이라 따로 본다.
5. 더 크게는 core와 std의 파싱과 sema 결과를 캐시(스냅샷)하는 길이 있지만, 1 ~ 4 뒤에 다시 잰다.

## 벤치의 빈 곳

`src/test/bench/`는 0.4.x 때의 마이크로 벤치뿐이라 그 뒤의 기능을 재지 않는다. `Map` · `Set` · `Heap`, 문자열 포맷과
빌더, `json` · `regex` · `peg`, `spawn`과 채널, 예외 경로가 그렇다. 시작 비용 벤치(`print(1)`, `use os`, 큰 예제
`cyber compile`)도 없다.

## 한 것 (2026-12-06)

- 2번: `ArgBorrows`를 인자 수만큼만 잡는다. 여덟까지는 제자리에 두고 넘으면 할당한다. `0a5eb985`.
- 4번: 토큰 배열을 `src.len / 3`으로 미리 잡는다(`Tokenizer.tokenize`). `c2fb6f3a`.
- 1번: 본문을 닿을 때만 검사하고 생성한다.
  - 표시: 지연할 청크는 `Chunk.lazy_bodies`로 표시한다. builtin은 `markBuiltinModule`이, 표준 모듈은 CLI 로더와
    `default_loader`가 `cl_mod_lazy_bodies`로 켠다.
  - 닿음: IR이 함수를 처음 가리킬 때(`ir.Buffer.newExpr`의 `.call` · `.func_ptr`, `newStmt`의 `.release`)
    `FuncInfo.reached`를 켜고 `Compiler.reached_funcs`에 넣는다. vtable은 IR에 없으므로 trait 구현 메서드는
    `resolveImplFuncs`가 켠다. 0.5.17 뒤로는 IR이 그 타입의 trait 객체를 만들 때만 켠다
    (`project_lazy_hook_bodies.md` '한 것 (trait 구현)').
  - 다음 본문은 언제나 바로 검사한다(`needsBody`).
    - 이미 닿은 것.
    - 오류 복구 모드의 모든 본문.
    - 지연이 아닌 소스의 선언.
    - 템플릿 인스턴스와 그 메서드(`ownerInstance`). 실패한 컴파일이 함께 carry하고 함께 버린다.
    - `@`로 시작하는 이름. 런타임이 타입으로 찾는 `@destruct[T]` · `@deinitObject` · hook이다.
  - `semaReachedFuncs`: 청크마다 한 번 돈 뒤, 새로 닿는 본문이 없는 고정점까지 되풀이한다. 새 청크의 본문은 제 청크에서
    검사한다. 이전 eval의 청크에 선언된 본문은 main에서 검사하고 `carry_funcs`로 main과 함께 생성한다. 그 사이 생긴
    타입은 `resolveImplFuncs`가 맡는다.
  - 실패한 컴파일(`unreachFailed`): 이번에 처음 닿은 것 중 생성되지 않은 것의 `reached`를 끈다. main에서 검사한 이전
    청크의 본문은 검사 전 상태로 되돌린다(`emitted` · `reached`를 끄고 carry에서 뺀다). 생성까지 갔다가 실패한 것은
    `funcSyms` 슬롯도 비운다(`forgetCode`). 이것은 carry되는 것 모두에 한다. 전에는 인스턴스에서도 다음 eval이 'Func
    already completed'로 멈췄다.
  - 범위: 사용자 소스는 전부 검사해 쓰지 않는 함수의 오류도 본다. Zig처럼 모든 소스를 지연하는 길도 있지만, 사용자
    코드의 오류는 보이게 둔다. 표준 모듈은 테스트로 지킨다(`cli.zig` "Every body of the standard modules compiles.",
    오류 복구로 전부 검사).
  - 처음 시도에서 Fable 리뷰가 찾은 결함은 셋이고, 모두 위 처리로 닫았다.
    - 실패한 컴파일의 `reached`가 다음 컴파일로 새어 세션이 계속 실패했다.
    - evict된 청크의 본문을 생성했다(호스트 panic).
    - 코드 생성 도중 실패한 뒤 'Func already completed'가 났다.

결과(M1 Max, ReleaseSafe, hyperfine wall time):

| 대상 | 0.4.3 | 손대기 전 | 지금 |
|---|---|---|---|
| `print(1)` | 6.7 ms · 7.5 MiB | 10.0 ms · 10.1 MiB | 6.9 ms · 8.5 MiB |
| `use os` + `print(1)` | 9.2 ms · 9.6 MiB | 17.8 ms · 15.0 MiB | 9.8 ms · 11.1 MiB |
| `fib` | 29.0 ms | 38.5 ms | 31.4 ms |
| `for` | 36.8 ms | 47.9 ms | 38.8 ms |
| `heap` | 30.4 ms | 38.6 ms | 30.5 ms |
| `fiber` | 37.3 ms | 41.0 ms | 34.7 ms |
| `string/index` | 75.8 ms | 84.7 ms | 76.7 ms |
| `string/index_rare` | 53.2 ms | 63.3 ms | 54.1 ms |
| `cyber compile port_scanner.cy` | | 38.5 ms · 25.4 MiB | 22.3 ms · 17.1 MiB |
| `cyber compile fmt.cy` | | 35.2 ms · 23.3 MiB | 21.9 ms · 16.3 MiB |

남은 후보는 다음과 같다.

- 3번 `initBindLib`의 TinyCC(약 1.1 ms). 지금은 닿지 않은 extern도 묶는다.
- 파싱. core와 std 전체를 매번 읽는다(5번 캐시).
- `semaCancelPad`와 `ct_inline.evalStmts`.

벤치의 빈 곳도 그대로다.

## 3번 `initBindLib` (2026-12-06)

비용의 대부분은 TinyCC를 띄우는 것 자체였다. `use os` + `print(1)`을 한 번 실행할 때(Debug 아닌 ReleaseSafe)
`initBindLib` 안에서 `tcc_new`가 0.4 ~ 0.9 ms, 실행 파일 `dlopen`이 약 0.15 ms, `tcc_compile_string`이 약 0.4 ms 걸린다.
닿지 않은 extern만 빼면(libc 약 50개 → 4개) 0.3 ms만 준다.

- 닿음: 표준 모듈(`Chunk.lazy_bodies`)의 extern 함수는 IR이 닿을 때(`FuncInfo.reached`) 묶는다(`waitsForReach`). 세션의
  뒤 eval이 닿으면 `hasUnbound`가 잡는다. 다음은 전처럼 모두 묶는다.
  - 본문이 있는 extern. C가 부른다.
  - 가변 인자 extern. 변형이 선언을 쓴다.
  - 사용자 소스의 extern. 없는 심볼이 실행 전에 보이게 하려는 것이다.
- 트램펄린(`src/builtins/ffi_tramp.zig`): 호스트 함수는 thread만 받고 호출 자리에 주소가 박히므로 extern마다 다른 코드
  주소가 필요하다. 그래서 프로세스 전역 슬롯 256개를 미리 만들어 둔다.
  - 슬롯에는 C 함수의 주소, 인자마다의 확장(`i8` → 부호, `r8` → 0), 모양(일반 레지스터 `u64` / `f64` 순서)을 넣는다.
  - 모양은 인자가 모두 일반 레지스터인 것이 0 ~ 8개까지, `float`가 섞인 것이 3개까지다. 반환은 일반 / `f64`다.
  - 인자는 C 접착 코드처럼 64비트로 넓혀 넘긴다. x86-64 SysV, Win64, AAPCS64 모두 8개까지는 레지스터거나 8바이트 스택
    칸이다. Apple arm64의 좁은 스택 칸은 일반 레지스터 8개를 넘어야 쓰인다. 반환은 타입 크기만큼만 쓴다.
  - 함수와 서명이 모두 같으면 같은 슬롯을 다시 쓴다. 슬롯이 차거나 모양 밖이면 TinyCC로 간다.
- TinyCC는 남은 것(가변 인자 변형, 본문 있는 extern, 구조체 값 · `f32`, extern 함수 포인터 dispatch)이 있을 때만 띄운다.
  표준 모듈의 서명은 Windows `SetFilePointerEx`의 `LARGE_INTEGER` 값만 TinyCC로 가고 나머지는 모두 트램펄린이다. 인자가
  7개인 `CreateFileW`와 8개인 `DeviceIoControl`도 트램펄린이다.
- extern 변수: 전에는 닿지 않은 함수 때문에 언제나 `initBindLib`이 돌아 변수도 묶였다. 이제는 함수가 모두 기다리는 lazy
  청크의 변수도 묶이도록 `Chunk.extern_vars_bound`를 둔다(Fable 리뷰).
- 남은 표시 차이: 같은 C 심볼을 같은 서명으로 두 번 선언하면 같은 트램펄린을 받는다. 그래서 `host_funcs`(덤프와 스택
  트레이스의 이름)가 나중 선언의 이름이 된다. 호출은 맞다.

결과(M1 Max, ReleaseSafe, hyperfine): `use os` + `print(1)` 9.6 ms · 11.1 MiB → 8.6 ms · 9.9 MiB. `print(1)`은 그대로
6.7 ms (extern이 없다).

시험:

- `ffi/ffi.cy`: 테스트 라이브러리의 정수 폭, `bool`, 포인터, `f64`, 콜백을 `Ptr[void]`로 받는 트램펄린.
- `ffi/session.cy`: 뒤 eval이 처음 닿는 `c_pow`와, global 초기화 검사에서 실패한 eval 뒤의 `c_atan`.
- Windows(실기기, x86_64-windows-gnu 교차 빌드, Debug · ReleaseSafe): behavior 1251개와 lib 201개가 통과했다. "Stack
  traces."만 전처럼 실패하는데, 기대 출력에 Mac 빌드 경로가 있기 때문이다. kernel32 파일 함수, `math`, 8인자
  함수(5번째부터 스택 칸), `float`가 섞인 위치 인자 DLL 함수가 Win64 ABI로 맞다.
