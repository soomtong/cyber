# 시작 · 컴파일 비용 점검 (0.4.3 → 0.5.9 뒤)

작성일 2026-12-06. 측정 대상 HEAD `e6ed7336`. 측정 결과, 손볼 후보, 그중 1 · 2 · 4번을 한 결과를 적는다.

## 측정 방법

- M1 Max, 모두 `zig build cli -Doptimize=ReleaseSafe`. 비교 버전 0.4.3 · 0.4.13 · 0.5.0 · 0.5.5 · HEAD는 각 태그 worktree에서
  빌드하고, 벤치 파일도 그 버전의 것을 쓴다.
- wall time: `hyperfine -N -w 3 -r 20`. 본문 시간: 스크립트가 찍는 `time:`의 중앙값(15회, alloc 5회).
- 프로파일: `-Dstrip=false`로 다시 빌드하고 `xctrace record --template 'Time Profiler' --all-processes` 중에 같은 명령을
  500번 돌린 뒤 `xctrace export`의 time-profile 표를 함수별 inclusive · self로 집계한다(1 ms 샘플이라 실행당 ms로 읽힌다).
- 도달 함수 추정: `cyber compile`의 덤프에서 `--N \`fn ...\`` 머리와 `.call: ... N`으로 호출 그래프를 만들고 `--start` ·
  `@`로 시작하는 함수 · 람다를 뿌리로 잡는다. `fn_vm` · vtable 경로는 못 보므로 근사다.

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

`use os` 하나의 값이 2.5 ms에서 8.2 ms가 됐다. 벤치가 모두 `use os`를 쓰므로 퇴행의 대부분이 여기서 온다. 예제는
`port_scanner.cy`(193줄) 39 ms, `fmt.cy`(777줄) 36 ms가 거의 다 컴파일이다.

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

컴파일하는 함수 수: `print(1)` 197 → 341, `use os` + `print(1)` 348 → 696, `port_scanner.cy` 1274. 도달 근사로 보면
`print(1)`은 341개 중 약 60개(명령 13%), `use os`는 696개 중 약 119개(명령 11%), 예제들은 함수 31 ~ 43%(명령 29 ~ 57%)만
도달한다. core · std가 커지는 만큼 쓰지 않는 본문의 sema · 코드 생성이 모든 프로그램의 시작 비용이 된다.

## 손볼 후보 (효과 큰 순)

1. std · core 함수 본문을 쓰일 때만 sema · 생성. `semaChunkFuncs`는 `c.funcs`에 든 비템플릿 함수를 모두 돈다. 사용자 청크는
   지금처럼 다 검사하고(쓰지 않는 함수의 오류도 보이게), builtin · std 청크만 호출 · 함수 값 · vtable · `@init`류 hook ·
   bind · 임베딩 조회로 처음 닿을 때 작업 목록에 넣는다. 예상: `semaChunkFuncs` + `genAll` 8 ms 가운데 작은 스크립트에서 6 ms
   안팎. 위험: vtable · trait 구현, 임베딩 API의 이름 조회, REPL, `meta`의 반사, recover 모드, 캐시된 실패 본문.
2. `ArgBorrows`(`src/sema_func.zig:703`)가 256칸 배열 8개라 `matchFuncSig` 호출마다 약 20 KB를 채운다. 그 memset이 전체의
   약 6%(1 ms)다. 인자 수만큼만 초기화하거나 작은 인라인 칸 + 넘치면 할당으로 바꾼다. 작고 안전하다.
3. `initBindLib`가 실행마다 TinyCC로 libc 트램펄린을 컴파일한다(1.1 ms, `tcc_compile` · `newTccState`). 자주 쓰는 libc
   서명은 미리 만든 Zig 트램펄린으로 두거나, 처음 부를 때 묶는다.
4. 파싱 쪽: 토큰 배열이 자라며 해제 memset(ReleaseSafe의 0xaa)이 약 2%. 소스 길이로 용량을 미리 잡는다.
   `semaCancelPad`(1.1 ms, 대부분 `semaDestructBlock3`) · `ct_inline.evalStmts`(1.0 ms)도 새로 생긴 비용이라 따로 본다.
5. 더 크게는 core · std의 파싱 · sema 결과를 캐시(스냅샷)하는 길이 있지만 1 ~ 4 뒤에 다시 잰다.

## 벤치의 빈 곳

`src/test/bench/`는 0.4.x 때의 마이크로 벤치뿐이라 그 뒤 기능(`Map` · `Set` · `Heap`, 문자열 포맷 · 빌더, `json` · `regex` ·
`peg`, `spawn` · 채널, 예외 경로)을 재지 않는다. 시작 비용 벤치(`print(1)`, `use os`, 큰 예제 `cyber compile`)도 없다.

## 한 것 (2026-12-06)

- 2번: `ArgBorrows`를 인자 수만큼(여덟까지 제자리, 넘으면 할당). `0a5eb985`.
- 4번: 토큰 배열을 `src.len / 3`으로 미리 잡는다(`Tokenizer.tokenize`). `c2fb6f3a`.
- 1번: 본문을 닿을 때만 검사 · 생성한다.
  - 표시: `Chunk.lazy_bodies`(builtin은 `markBuiltinModule`, 표준 모듈은 CLI 로더와 `default_loader`가 `cl_mod_lazy_bodies`).
  - 닿음: IR이 함수를 처음 가리킬 때(`ir.Buffer.newExpr`의 `.call` · `.func_ptr`, `newStmt`의 `.release`) `FuncInfo.reached`를
    켜고 `Compiler.reached_funcs`에 넣는다. trait 구현 메서드는 `resolveImplFuncs`가 켠다(vtable은 IR에 없다).
  - 언제나 바로 검사(`needsBody`): 닿은 것, 오류 복구 모드, 지연이 아닌 소스의 선언, 템플릿 인스턴스와 그 메서드
    (`ownerInstance`, 실패한 컴파일이 함께 carry하고 함께 버린다), `@`로 시작하는 이름(런타임이 타입으로 찾는 `@destruct[T]`
    · `@deinitObject` · hook).
  - `semaReachedFuncs`: 청크마다 한 번 돈 뒤 고정점까지. 새 청크는 제 청크에서, 이전 eval의 청크에 선언된 본문은 main에서
    검사하고 `carry_funcs`로 main과 함께 생성한다. 그 사이 생긴 타입은 `resolveImplFuncs`.
  - 실패한 컴파일(`unreachFailed`): 이번에 처음 닿은 것 중 생성되지 않은 것의 `reached`를 끄고, main에서 검사한 이전 청크
    본문은 검사 전 상태로(`emitted` · `reached` 끔, carry에서 뺌). 생성까지 갔다 실패한 것의 `funcSyms` 슬롯도 비운다
    (`forgetCode`, carry되는 것 모두. 전에는 인스턴스에서도 다음 eval이 'Func already completed'로 멈췄다).
  - 범위: 사용자 소스는 전부 검사한다(쓰지 않는 함수의 오류도 본다). Zig처럼 모든 소스를 지연하는 길도 있지만, 표준
    모듈은 테스트로 지키고(`cli.zig` "Every body of the standard modules compiles.", 오류 복구로 전부 검사) 사용자 코드는
    보이게 둔다.
  - 처음 시도에서 Fable 리뷰가 찾은 것: 실패한 컴파일의 `reached`가 다음 컴파일로 새어 세션이 계속 실패, evict된 청크의 본문
    생성(호스트 panic), 코드 생성 도중 실패 뒤 'Func already completed'. 모두 위 처리로 닫았다.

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

남은 후보: 3번(`initBindLib`의 TinyCC, 약 1.1 ms. 지금은 닿지 않은 extern도 묶는다), 파싱(core · std 전체를 매번 읽는다,
5번 캐시), `semaCancelPad` · `ct_inline.evalStmts`. 벤치의 빈 곳도 그대로다.
