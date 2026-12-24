# 테스트 할당자는 할당 위치 스택을 잡지 않는다 (2026-12-21)

상태: 구현됨(2026-12-21, 사용자: "구현 진행해"). 로컬 verify와 CI에서 Debug 테스트 시간과 누수 보고 형식이 함께 바뀐다.

## 배경

`src/tools/verify.sh`가 2026-12-18 MIR 기본화(`a97276f8`) 무렵부터 약 10분에서 약 1시간으로 늘었다. 전체 verify 한
번(53분)의 단계별 시간은 다음과 같았다.

| 단계 | 시간 |
| --- | --- |
| 01 `zig build test` Debug(trace) | 28.3분 |
| 04 `zig build test -Dtrace=false` Debug | 10.7분 |
| 05 `zig build lib-test` Debug | 8.8분 |
| 02 · 03 ReleaseFast · ReleaseSafe | 각 1.5 ~ 1.8분 |
| 06 ~ 16 | 합쳐 약 1.6분 |

Debug 컴파일은 31초라 병목이 아니다. 시간은 할당 위치 스택을 잡는 데 들고 있었다. 실행 중인 Debug 테스트를 macOS
`sample`로 뜨면 behavior_test 시간의 87.6%, lib_test의 86.3%가 `heap.SafeAllocator.captureStackTrace` 아래 DWARF
되감기(`debug.Dwarf.SelfUnwinder`, `Dwarf.Unwind.VirtualMachine`, `Io.Reader.takeByte` 등)였다.

## 원인

Zig 0.17의 `std.heap.SafeAllocator.Options.stack_trace_frames` 기본값은
`if (is_debug and std.debug.sys_can_stack_trace) 7 else 0`이다. Debug에서는 할당 · 해제마다 반환 주소 7+1개를 블록
footer에 기록한다.

- macOS aarch64에서 `debug.captureCurrentStackTrace`는 frame pointer를 따라가지 않고 DWARF CFI를 해석한다. 프레임마다
  이미지를 찾고, FDE를 찾고, CFA 명령을 LEB128 바이트 단위로 읽는 VM을 돌린다.
- 이 unwinder도 Debug로 컴파일되어 바이트마다 안전 검사가 붙는다.
- Cyber 컴파일러는 케이스마다 작은 할당을 매우 많이 한다. 수십 ns이던 할당 한 번이 수~수십 µs가 되고, 이 비용이 할당
  횟수만큼 곱해진다.
- MIR 경로가 함수마다 목록과 비트셋을 더 만들고, trace 빌드는 `mir.verify`가 생존 분석 비트셋을 또 할당한다. 그래서 01이
  04보다 훨씬 느리다.
- footer 때문에 메모리도 불어나서 behavior shard 하나가 RSS 2GB, lib_test가 4GB를 썼다.

Release 빌드는 기본값이 0이라 영향이 없다.

## 실험

HEAD를 따로 풀어 할당자만 `.stack_trace_frames = 0`으로 바꾸고 Debug로 빌드했다. 다음은 기준과 같은 부하에서 동시에 돌린
결과다.

| 대상 | 기준 | 0프레임 | 결과 |
| --- | --- | --- | --- |
| behavior_test shard 1/16 | 525초 | 26.6초 | 104/104 동일 |
| lib_test 전체 | 약 9분 | 44.8초 | 212/212 통과 |

약 20배 빨라졌다. 다른 세션의 테스트가 함께 돌던 때라 절대 시간에는 부하가 섞여 있다.

## 제안

1. 기본은 0프레임으로 한다. `src/test/setup.zig`의 `VMrunner` 할당자와 `src/test_runner.zig`의
   `std.testing.allocator_instance`에 `.stack_trace_frames = 0`을 준다.
2. 켜는 스위치를 둔다. 이 옵션은 실행 시점 값이라 다시 빌드하지 않고도 바꿀 수 있다. 환경 변수(예:
   `CYBER_TEST_STACK_FRAMES=7`)로 누수를 쫓을 때만 켠다.
3. Zig 기본 러너를 쓰는 테스트에는 전용 러너를 붙여야 한다. lib-test · lsp-test · cli-test는 기본 러너가 할당자 옵션을
   정해서 바꿀 수 없다. `src/test_runner.zig`는 behavior 쪽 `test_init` · `zpanic`를 요구해 lib_test에 그대로 쓸 수
   없었다. 실험에서는 이것들이 없는 작은 러너를 따로 만들었다. 이 러너는 테스트마다 누수를 실패로 세는 기본 러너의
   동작을 지켜야 한다 (`project_test_leak_checks.md`).
4. verify 05 · 06을 정리한다. 같은 lib_test 바이너리를 01 · 03의 `zig build test`가 이미 돌린다. 캐시 우회가 목적이면 01
   · 03에 `-Dno-cache`를 주고 05 · 06은 뺀다.

## 구현

- 프레임 수는 환경 변수 `CYBER_TEST_STACK_FRAMES=N`(기본 0)으로 정한다. 실행할 때 읽으므로 다시 빌드하지 않는다. wasm은
  늘 0이다.
- `src/test_runner.zig`(behavior-test · trace-test)의 테스트 할당자와 `src/test/setup.zig` `VMrunner.init`의 VM별
  할당자가 읽는다.
- `src/unit_test_runner.zig`를 새로 만들어 lib-test · cli-test · lsp-test에 붙였다(build.zig `unitTestRunner`,
  `.mode = .simple`). 동작은 Zig 기본 러너의 터미널 모드와 같게 했다.
  - 테스트마다 할당자(canary · `check_write_after_free`), Io, `testing.environ`을 새로 둔다.
  - `log_level = .warn`이다.
  - `SkipZigTest`는 건너뜀으로 세고, 실패 · 누수 · `log.err`는 종료 코드 1로 센다.
  - error return trace는 deinit 전에 찍는다.
- server 모드에서 simple 모드로 바뀌며 다음을 잃는다. 모두 쓰지 않던 것이다.
  - 빌드 요약의 테스트별 결과(이제 `All N tests passed.` 줄로 본다)
  - 크래시 난 테스트를 건너뛰고 이어 가기(마지막 `i/n 이름...` 줄로 찾는다)
  - `--test-timeout` · `--fuzz` · `--seed`
- 제안 4(verify 05 · 06 제거)는 하지 않았다. 고친 뒤 둘을 합쳐 1분이 안 되고, 빼면 07 ~ 16 단계 번호를 쓰는 문서가 모두
  바뀐다.

## 결과

전체 verify 16단계가 rc=0이었고, 시간은 53분에서 8분 31초로 줄었다.

| 단계 | 전 | 후 |
| --- | --- | --- |
| 01 test Debug(trace) | 28.3분 | 2분 8초 |
| 04 test Debug `-Dtrace=false` | 10.7분 | 1분 9초 |
| 05 lib-test Debug | 8.8분 | 38초 |

Debug `zig build test` 한 번은 컴파일을 포함해 70초다. 일부러 넣은 누수 테스트는 기본값과 `CYBER_TEST_STACK_FRAMES=7` 둘
다에서 lib-test를 실패시켰고, 7일 때만 할당 위치(`runtime.zig:435`)가 찍혔다.

## 잃는 것

- 누수 검출(블록 수 · 주소 · 크기, `leaked N blocks in <경로>`)과 VM의 `unreleased refcount` 보고는 그대로다.
- 누수 블록과 double free의 할당 · 해제 위치 스택이 기본 출력에서 빠진다. 위치가 필요하면 스위치를 켜고 그 케이스만 다시
  돌린다(`task test FILTER=<경로>`).

## CI 영향

- `.github/workflows/pr-build.yml`은 aarch64 macOS의 Debug 테스트를 건너뛴다. 주석은 그 이유를 "3코어에서 약 13분"이라고
  적고, 그 공백은 로컬 verify가 메운다고 한다. 이 변경 뒤 시간이 실제로 줄면 그 job에 Debug 테스트를 다시 넣을 수 있다.
  워크플로 파일은 아직 바꾸지 않았다. 다음 push의 CI 시간을 보고 사용자와 정한다.
- 첫 CI(Latest Build run 50793668064, `7d2bf9b1`)의 `Run tests. (debug)` 단계 시간은 아래와 같다(컴파일 포함). "전"은
  run 50599268135 · 50763742295다. x86_64는 되감기가 aarch64 macOS보다 싸서 줄어든 폭이 로컬보다 작다.

  | job | 전 | 후 |
  | --- | --- | --- |
  | ubuntu x86_64-linux-gnu | 10.7 · 8.3분 | 5.5분 |
  | ubuntu x86_64-selinux-gnu | 6.1 · 7.8분 | 4.0분 |
  | macos-26-intel x86_64 | 11.6 · 20.2분 | 8.1분 |

  Windows 두 job은 이 변경 전부터 실패하던 `concurrency/scope_spawn_cancel*.cy`로 실패해 비교하지 못했다. aarch64 macOS
  job은 이번과 바로 전 run 모두 runner를 받지 못하고 15분 뒤 취소됐다.
- x86_64 Linux · macOS Intel · Windows gnu · msvc의 Debug 테스트도 같은 할당자를 쓴다. 되감는 방식은 플랫폼마다 달라서
  얼마나 빨라질지는 재지 않았다. 구현 뒤 CI의 job 시간을 전후로 비교해 이 문서에 적는다.
- CI의 누수 실패 로그에서도 할당 위치 스택이 빠진다. CI에서 위치가 필요하면 job에서 환경 변수를 켜고 다시 돌린다.

## 함께 본 것

verify 로그의 `failed command:` 줄에는 비밀 값을 포함해 셸 환경 변수가 통째로 찍힌다. 로그를 공유하거나 CI 산출물로 올릴
때 주의한다. 가릴지는 따로 정한다.
