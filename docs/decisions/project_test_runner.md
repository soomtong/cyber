# 테스트 러너: `test.run`과 `cyber test` (2027-01-01)

계획 `docs/specs/2026-12-31-std-node-bun-plan.md` 4.1의 둘째 부분. 러너 본체는 `test` 모듈에 두고, 입구는 얇은
`cyber test` 서브커맨드로 한다(7절 4번, 사용자 결정).

## 비교

| | 케이스 선언 | 격리 | 찾기 | 거르기 · 빼기 | 벤치 |
| --- | --- | --- | --- | --- | --- |
| Rust `cargo test` | `#[test]` 함수 | 케이스마다 스레드, panic이 실패 | 크레이트의 `#[test]` | 이름 부분 문자열, `#[ignore]` | `criterion`(표준은 불안정) |
| Zig `zig build test` | `test "name" {}` 블록 | 시험 바이너리를 자식 프로세스로 | 빌드 그래프 | `--test-filter`, `error.SkipZigTest` | 없음 |
| Nim `unittest` | `suite` · `test` 템플릿 | 없음, `check` 실패 뒤 계속 | `testament`가 `t*.nim` | `NIMTEST_FILTER`류 | 없음 |
| Python `pytest` | `test_*` 함수 | 없음(같은 프로세스), 예외가 실패 | `test_*.py` · `*_test.py` | `-k`, `skip` · `xfail` | `pytest-benchmark` |
| Node `node --test` | `test()` · `it()` | 파일마다 자식 프로세스 | `*.test.js` · `*_test.js` 등 | `--test-name-pattern`, `skip` · `only`(`--test-only`) | 없음 |
| Bun `bun test` | `test()` · `it()`(Jest) | 같은 프로세스 | `*.test.ts` · `*_test.ts` 등 | `-t`, `skip` · `only` · `todo` | `mitata`(따로) |
| Go `go test` | `TestX(t)` | 패키지마다 프로세스, 케이스는 고루틴 | `*_test.go` | `-run`, `t.Skip` | `-bench`, `BenchmarkX(b)` |

## 정한 것

1. 케이스는 값이다. `test.run({test.it('name', fn), ...})`처럼 목록을 넘긴다. Cyber에는 속성으로 함수를 모으는 장치가
   없고, 테스트 블록 문법을 더하는 것보다 라이브러리 함수가 가볍다. `case`는 예약어라 `test.case`를 쓸 수 없어, Jest ·
   Bun · Node가 쓰는 `it`로 했다.
2. 케이스마다 스레드를 띄운다(Rust와 같다). panic은 `Future.outcome()`이 `.panicked`로 잡고, 실패한 위치는 새
   `Future.panic_trace()`로 얻는다. 일꾼 스레드가 panic할 때 `debug.writeStackFrames`로 프레임 텍스트를 만들어 sync
   state에 메시지와 함께 둔다. 경로에 구분자가 있는 첫 프레임(표준 모듈 `test:20:9`, `json:...`이 아닌 파일)을
   '실패한 줄'로 보인다. `panic_trace()`는 state가 3일 때만 읽는다.
3. 스레드는 힙 값을 담은 global을 읽지 못한다. 그런 케이스는 '...cannot use the global...'로 실패하고, 메시지에
   `test.on_main`을 쓰라는 힌트를 붙인다. `on_main`은 메인 스레드에서 돌며, panic하면 실행이 끝난다. WASI는 스레드가
   없어 모든 케이스가 메인 스레드에서 돈다.
4. `only`는 Node처럼 따로 켜지 않아도 동작하지만, 쓰면 실행이 끝에 실패한다. CI에 `only`가 남아 나머지 케이스가
   빠진 채 통과하는 일을 막는다(Jest의 `--ci`가 같은 것을 막는다).
5. 실패가 있으면 `run`이 끝에 panic해서 종료 코드가 1이다. 라이브러리 함수가 프로세스를 직접 끝내지 않아 C API로
   내장한 VM에서도 안전하다. `cyber test`의 자식 프로세스에서만(`CYTEST_CLI=1`) 센 수 줄을 찍고 `exit(1)`로 끝내,
   의미 없는 panic 보고를 줄인다. 케이스 안(스폰된 스레드)의 `run`은 CLI 모드여도 panic 경로를 타서 바깥 케이스만
   실패한다.
6. `eq`가 실패하고 두 값 중 하나가 여러 줄이면(`dump_str` 기준, 텍스트는 줄바꿈) `diff.unified`로 다른 줄만 보인다.
   pytest의 단언 재작성, Bun의 diff 출력과 같은 목적이다. 한 줄 값은 전 메시지를 그대로 둔다.
7. `cyber test`는 Zig로 짠 얇은 입구다(`src/test_cli.zig`). `*_test.cy`를 `cyber fmt`처럼 찾고(숨김 디렉터리 ·
   `zig-out` · `node_modules` 제외), 이름을 준 파일은 이름과 상관없이 돌린다. 파일마다 자기 실행 파일을 자식 프로세스로
   띄운다(Node · Go와 같다). 한 파일의 컴파일 오류나 케이스 밖 panic이 다른 파일을 가리지 않는다. 자식의 stdout은
   파이프로 받아 두 칸 들여 찍고, 러너의 센 수 줄(`@@cyber-test ...`)만 가로챈다. stderr는 그대로 둔다. Windows에서
   stdout · stderr를 한 파이프로 묶으려면 relay 스레드가 필요해서(os.zig 참고) 하지 않았다. 대신 필터가 없으면 경로
   줄을 먼저 찍어 stderr가 어느 파일 것인지 보이게 한다.
   센 수 줄에는 `cyber test`가 실행마다 만든 토큰(`CYTEST_CLI`의 값)을 넣어, 케이스 출력이 그 줄을 흉내 내도 세지
   않는다. 한 파일에 `run`이 여럿이면 센 수를 더한다. 자식의 stdin은 비운다(stdin을 읽는 파일이 터미널에서 멈추지
   않게). 이름만 준 파일은 `./`을 붙여 넘겨 `fmt` · `check` 같은 서브커맨드로 읽히지 않게 하고, `--` 뒤 인자는
   `-`로 시작해도 경로다. 같은 파일을 두 번 주면 한 번 돈다. 제한 시간은 없다.
8. 옵션은 환경 변수로 넘긴다(`CYTEST_FILTER`, `CYTEST_BENCH`, `CYTEST_CLI`). 스크립트의 인자(`os.args`)를 빼앗지 않고,
   `test` 모듈이 `os`를 불러오지 않아도 된다. behavior 시험 하네스가 `CYBER_TEST_FILTER`를 써서 이름을 `CYTEST_`로
   했다.
9. `bench`는 Go처럼 같은 러너 위에 얹었다. 묶음을 1부터 키워 가며(한 번에 100배까지) 10 ms에 닿을 때까지 보정하고,
   그 호출들이 워밍업이다. 첫 호출만 느린 함수가 묶음 크기를 정하지 않는다. 그다음 1초 또는 100묶음까지
   모으고, 한 번 호출의 중앙값과 묶음 사이의 퍼짐(변동 계수)을 찍는다. 메인 스레드에서 차례로 돈다. `-bench`에서만 돈다.
10. 한계: 케이스가 `cyber other.cy`를 자식으로 띄우면 `CYTEST_CLI`가 물려져, 그 파일의 `run`도 센 수 줄을 찍고
    실패 시 바로 끝난다. 실행 시간 제한, 파일 병렬 실행도 아직 없다.
11. 파일을 병렬로 돌리지 않는다. 출력이 섞이지 않고, ReleaseSafe에서 파일 하나가 수십 ms라 당장 필요하지 않다.

## 검사

- behavior: `modules/test_run.cy`(통과 · skip · bench 빼기 · on_main), `test_run_fail_panic.cy`(실패 · panic · 오류
  반환 뒤에도 다음 케이스가 돈다), `test_run_only_panic.cy`, `test_eq_diff_panic.cy`, `test_eq_text_diff_panic.cy`,
  `concurrency/future_panic_trace.cy`.
- `task verify` 19단계 `src/tools/check_test_cli.sh`: `src/test/runner`로 찾기, 줄, 센 수, 필터, 종료 코드.
