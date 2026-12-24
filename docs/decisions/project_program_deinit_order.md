# 프로그램 끝의 정리 순서: main 지역 다음 전역 (2026-11-08)

상태: 구현됨. 발견 이슈 F-29(옛 06장 §7.1의 14 · 15번).

## 배경

`sema_program`은 main 문장을 다 분석한 뒤 `sema_program_deinit`을 먼저 냈다. 전역 변수를 정리하는 `@program_deinit`
호출이다. main 지역 변수의 파괴자는 그다음에 `popProc`이 냈다. 그래서 정상 종료에서는 전역 변수의 `@deinit`이 main 지역
변수보다 먼저 돌았다(`global g Res` · `local := Res{...}`에서 `deinit global`이 먼저). main 지역 변수의 `@deinit`이 전역
변수(로그 · 카운터 · 풀)를 읽으면 해제된 값을 읽었다.

main 안의 `return`은 반대 순서였다(`semaReturn`이 `semaDestructBlock2` 뒤 `sema_program_deinit`). 함수 안의 지역 변수는
함수가 끝날 때 정리되므로 영향이 없다.

## 결정

1. 정상 종료에서 main 블록의 지역 변수를 선언 역순으로 먼저 정리하고 그 뒤 `@program_deinit`을 부른다. `return`과 같은
   순서다.
   - 끝이 도달 가능하면 `sema_program`은 `shouldGenMainScopeReleaseOps`일 때 `semaDestructBlock`을 낸 뒤
     `sema_program_deinit`을 내고, `popProc2(c, destruct_locals)`로 블록을 닫는다.
   - 정리 코드를 이미 냈으면 `destruct_locals`는 `false`라 중복 정리가 없다. 내지 않는 경우(`single_run` ·
     `persist_main`)는 `popBlock2`가 `shouldGenMainScopeReleaseOps`로 건너뛴다.
2. `single_run`(ReleaseFast CLI, `main.zig`의 `config.single_run = builtin.mode == .fast`)과 `persist_main`(REPL)은 main
   지역 변수의 정리 코드를 내지 않는 기존 규칙(`shouldGenMainScopeReleaseOps`) 그대로다. 그 경우 `@program_deinit`만
   돌고(2026-12-22부터 `persist_main` 세션은 이것도 부르지 않는다, 아래 N-134 절) main 지역 변수는 `VM.deinit`의
   `freeHeapPages` 스윕이 해제한다. 스윕은 `@deinit`을 부르지 않는다. 패닉 뒤의 스윕도 같다.

## 계약(문서화)

- 정상 종료: main 지역 변수의 `@deinit`(선언 역순) → 전역 변수의 `@deinit`. 함수의 지역 변수는 함수가 끝날 때 정리한다.
- 패닉: 어떤 `@deinit`도 돌지 않는다. 힙 객체와 raw 버퍼는 스윕이 해제한다(메모리만). 파일 · 소켓 같은 외부 자원은 OS가
  프로세스 종료 때 정리한다. 매뉴얼의 "Deinitializers" 절에 적었다(이전 문장은 `Unwind` trait 미정(TBD)이었다).
- `single_run` 임베딩: main 최상위 지역 변수의 `@deinit`이 돌지 않는다. `@deinit`에 의존하는 정리가 있으면 기본값
  `false`를 쓴다. 릴리스 CLI는 ReleaseSafe라 해당하지 않는다.

## 구현 메모

- `src/sema.zig` `sema_program`의 끝(main 함수 없는 경로) · `popProc2`.
- 테스트: behavior `memory/program_deinit_order.cy`. main 지역 변수의 `@deinit`이 전역 변수 `order`를 1로 바꾸고, 전역
  변수 `Log`의 `@deinit`이 1을 확인하고 2로 바꾼다. 순서가 바뀌면 panic한다.

## 남은 것

- 패닉 경로에서 `@deinit`을 돌리는 것(스택 언와인드 중 파괴자 호출). 지금은 언와인드가 스택 트레이스만 만든다.
- `single_run`에서도 `@deinit`만은 돌리는 선택지(정리 코드를 내되 해제 명령만 생략)는 검토하지 않았다.

## 전역 사이의 순서와 소멸한 전역의 사용 (2026-12-22, findings N-134)

모듈의 전역 변수를 선언 순서로 소멸했기 때문에, 뒤 전역 변수의 `@deinit`이 앞 전역 변수에 쓰면 해제된 메모리에 썼다.

- 결정: 모듈 안에서 초기화의 역순으로 소멸한다(`compiler.emit_chunk_deinit_func`). 모듈 사이는 전부터 역순이다. 뒤에
  선언한 전역 변수를 쓸 수 없다는 초기화 규칙과 짝이 맞는다.
- 역순이어도 뒤에 선언한 전역 변수를 쓰는 `@deinit`은 남는다. 소멸 직전에 `@global_end`가 전역 변수(`UserVar.ended`)와
  main 스레드(`Thread.check_globals`)에 표시하고, `global_addr` 명령이 표시된 스레드에서만 `vm.zCheckGlobal`을 불러
  panic한다. `check_globals`는 스레드 id 비교를 대신한다. 그래서 프로그램이 도는 동안의 비용은 전과 같은 비교 하나다.
- 세션(`persist_main`)은 `@program_deinit`을 부르지 않는다. 전에는 입력마다 전역 변수를 소멸해서 다음 입력이 해제된 값을
  썼다. 이제 main 지역 변수처럼 `VM.deinit`의 스윕이 해제하고, 그래서 `@deinit`은 돌지 않는다.
- panic · interrupt 뒤의 스윕은 전역 변수의 값도 해제한다. `VM.endGlobals`가 관리형 전역 변수를 `.swept`로 표시한다.
- 버린 안:
  - 컴파일 오류(초기화 검사 `global_init.check`의 짝). 함수 값 · trait 너머의 `@deinit`을 모르고, 조건을 보지 않아
    멀쩡한 코드를 거부한다.
  - 소멸한 자리에 빈 값을 두기. 그 뒤에 넣은 값이 샌다.
- 남은 것: 세션이 아닌 VM에서 앞 eval이 불러온 모듈의 전역 변수는 그 eval과 함께 끝난다. 다음 eval이 쓰면
  panic이다(전에는 use-after-free). 모듈을 다시 초기화하는 것은 하지 않았다(N-135).
- 테스트는 `memory/global_deinit_order` · `_panic` · `global_deinit_self_panic`과 `lib_test/session.zig`다.
