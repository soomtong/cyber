# 시작 · 컴파일 비용 점검 (0.4.3 → 0.5.9 뒤)

작성일 2026-12-06. 측정 대상 HEAD `e6ed7336`. 아직 결정 전이고, 측정 결과와 손볼 후보를 적는다.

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
