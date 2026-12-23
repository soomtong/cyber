# `^T` 순환을 프로그램 끝에서 찾아 panic한다 (2026-12-05)

상태: 결정(사용자, 2026-12-05, "끝에서 panic"). 구현됨(2026-12-05, `VM.checkCycles` · `Thread.check_memory`).
발견 표 F-43.

## 구멍

docs.md의 Cycle detection 절은 "스레드 끝에서 순환을 찾아 panic한다"고 적었지만 구현이 없었다. `Thread.check_memory`는
`num_cyc_objects = 0`을 돌려주는 껍데기였다(`// TODO: Detect cycles by iterating heap.`).

- 디버그(trace) 빌드는 'unreleased refcount: 2'와 살아 있는 객체 덤프를 찍고 종료 코드 0으로 끝났다.
- 릴리스 빌드는 아무 말이 없었다. 순환에 낀 객체의 `@deinit`은 실행되지 않았고, 메모리는 VM이 폐기될 때 페이지와 함께
  돌아갔다.

약한 참조는 2026-11-24에 계획에서 뺐다(`project_planned_features.md`). 순환은 버그로 본다는 문서의 입장은 그대로이므로, 남은
선택은 탐지를 문서대로 만들거나 문서를 현실에 맞추는 것이었다.

## 선택지

1. 끝에서 panic(채택): 남은 객체가 있으면 panic, 종료 코드 1, 타입 이름을 보고한다.
2. 보고만: 같은 검사로 stderr에 경고만 찍고, 종료 코드는 바꾸지 않는다.
3. 문서를 현실에 맞춤: 탐지하지 않고 "스레드 끝까지 누수, `@deinit` 없음"이라고 적는다.

1.0 전에는 구멍을 경고 단계 없이 바로 오류로 만든다는 방침에 맞는 것이 1이다.

## 핵심 관찰: 루트도 그래프 순회도 필요 없다

`check_memory`의 옛 주석은 mark-sweep을 쓸 수 없는 이유로 "unsafe 코드에서는 스택의 포인터가 RC 객체를 가리키지 않을 수
있다"를 들었다. 그런데 프로그램이 끝난 시점에는 루트가 없다. main 블록의 지역과 전역은 이미 deinit되었으므로, 그때 힙에 남은
객체는 모두 힙의 다른 객체가 살려 두는 것이다. 즉 순환이거나 순환에 매달린 것이다. 그래서 힙 페이지를 한 번 세는 것으로
충분하다. 실행 중에는 비용이 없다.

trace 테스트(`src/test/setup.zig`)는 이미 "끝에 refcount 합이 0"을 모든 behavior 테스트에 요구한다. 그래서 이 불변식이 순환
없는 프로그램에서 성립한다는 것은 테스트 전체로 확인된 사실이다.

## 규칙

- 검사 시점(main): eval이 끝까지 돈 뒤, `finishExec`의 처음(`VM.checkCycles`). 남은 객체가 있으면 eval은
  `CL_ERROR_PANIC`이다. 메시지는 'Reference cycle: N heap objects are still alive after the program ended: `Node` x2. A cycle of
  `^T` references keeps them alive, and their `@deinit` did not run. Point back to a parent with an index or a key instead
  of a `^T`.'이다. 타입은 많은 순서로 넷까지 적는다. 프로그램이 끝난 뒤라 스택 프레임은 없다. 힙은 panic처럼 sweep한다.
- 남은 객체가 모두 참조를 담지 않으면(`StrBuffer`, 관리되는 필드가 없는 구조체의 상자) 순환일 수 없다. 머리말이 'Memory leak: ...'이고
  호스트 함수의 누수를 말한다(2026-12-23, N-154). `RawBuffer`는 원소 타입을 모르고 `xs []S`가 자신을 담는 순환도
  버퍼만 남기므로, 내장 타입만 남으면 머리말은 'Memory leak: ...'이고 순환과 호스트의 누수를 둘 다 말한다.
- 검사 시점(spawn): 결과를 destruct한 뒤(`Pool.dropThreadResult`). 그 future를 `await`한 쪽이 'Spawned thread panicked:
  Reference cycle: ... after the thread ended: ...'로 panic한다(spawn 스레드 panic의 기존 문구와 같은 꼴). future를 await하지
  않고 버렸거나(6) VM 정리 때 거둔 결과는 panic할 스레드가 없어서, 보고 없이 sweep한다.
- 검사하지 않는 경우: `persist_main`(지역이 다음 eval로 넘어감), `single_run`(main 블록의 release를 건너뛰고 sweep함, ReleaseFast
  CLI), 관리되는 값을 돌려주는 `fn main() -> T`(VM이 호스트를 위해 들고 있음). 그리고 eval을 시작할 때 힙이 비어 있지 않았던
  eval(`Thread.objects_at_eval_start`: 앞선 `persist_main` eval의 지역, 호스트가 `cl_str_init` 등으로 만들어 들고 있는 값)과,
  eval 중에 호스트가 `cl_thread_retain`을 부른 eval(`Thread.host_retained`, eval마다 지움)이다. 호스트의 참조와 순환은 셈만으로
  가를 수 없어서 보수적으로 끈 것이다. spawn 스레드도 `host_retained`면 보고하지 않는다. 호스트는 자기 참조를 놓은 뒤
  `cl_thread_check_memory`로 직접 셀 수 있다. `cl_thread_check_memory`는 이제 실제 개수를 준다(전에는 늘 0).
- 메시지의 타입 목록은 프로그램의 타입(core 모듈 밖)을 먼저, 그 안에서 많은 순서로 넷까지다. 순환이 문자열 · 버퍼를 많이 붙들면
  순환을 만든 타입이 가려지기 때문이다. 메시지를 만들 메모리가 없으면 main은 'OutOfMemory', spawn은 'Reference cycle.'이다.
- unsafe 코드가 놓친 객체도 같은 보고로 나온다. 안전한 코드에서 남는 객체를 만드는 길은 순환뿐이라 문구는 순환으로 쓴다.
- `Heap.count_objects`가 각 페이지의 0번 칸을 건너뛰던 것을 고쳤다(0번 칸도 보통 칸이다, `initHeapPage`).

## 하지 않은 것

- 런타임 순환 수거기(CPython · PHP의 trial deletion, Bacon–Rajan). 결정적 deinit이라는 원칙과 맞지 않고, 순환은 지원할 구조가
  아니라 버그라는 입장과도 어긋난다. trial deletion은 `persist_main`에서도 쓸 수 있지만, 타입마다 런타임 자식 순회가 필요하다.
  지금 자식 해제는 컴파일된 `@deinit` 코드가 한다.
- 순환 가능 타입의 정적 판정(`docs/study/11-design-principles-review.md` 1.4 B, Nimony `.acyclic`). 탐지 비용이 끝에 한 번이라
  최적화로서의 가치는 없다. LSP 진단으로서의 가치는 남는다.
- 순환이 만들어진 자리 알려 주기. trace 빌드의 객체 추적(`objectTraceMap`)이 할당 위치를 알지만, 지금은 panic이 먼저 끝난다.

## 리뷰에서 고친 것 (Fable, 2026-12-05)

- persist eval 뒤의 일반 eval이 세션 지역을 순환으로 보고 sweep해, 다음 persist eval이 해제된 값을 읽었다. 호스트가
  `cl_str_init`으로 만들어 들고 있는 값도 순환으로 보고되고 해제되었다. 둘 다 eval 시작 때의 객체 수로 막았다.
- `host_retained`가 한 번 서면 VM이 살아 있는 동안 검사가 꺼졌다. 이제 eval마다 지운다.
- spawn 스레드가 관리 타입 전역에 쓴 값이 스레드 끝에 남아 순환으로 보고된다. 순환은 아니고, 패치 전부터 스레드 힙 해제 뒤
  전역이 해제된 메모리를 가리키던 구멍이다(F-273). 2026-12-11부터 spawn 스레드는 그런 전역을 쓸 수 없다
  (`project_spawn_globals.md`).

## tars-agent

세션 VM은 `persist_main`이라 검사하지 않는다. 동작이 바뀌지 않으며, 지금처럼 VM 폐기로 정리한다.

## 테스트

`memory/ref_cycle_panic.cy`(main의 순환과 순환 없는 `^T` 트리), `concurrency/ref_cycle_spawn_panic.cy`(spawn 스레드 순환이
`await`에서 panic, wasm 제외). `examples/`의 모든 예제에서 순환이 보고되지 않음을 확인했다. 호스트가 future를 retain하는
`lib_test/await.zig`의 두 테스트가 retain 예외의 근거다.
