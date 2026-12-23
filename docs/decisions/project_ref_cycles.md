# `^T` 순환을 프로그램 끝에서 찾아 panic한다 (2026-12-05)

상태: 결정(사용자, 2026-12-05, "끝에서 panic"). 구현됨(2026-12-05, `VM.checkCycles` · `Thread.check_memory`).
발견 표 F-43.

`^T`는 참조를 세는 힙 참조다. 두 객체가 서로를 `^T`로 가리키면 참조 수가 0이 되지 않아 해제되지 않는다. 이 문서는 그런 순환을
언제 어떻게 찾아 알리는지 정한다.

## 구멍

docs.md의 Cycle detection 절은 "스레드 끝에서 순환을 찾아 panic한다"고 약속했지만 구현이 없었다. 검사를 맡은
`Thread.check_memory`는 늘 `num_cyc_objects = 0`을 돌려주는 껍데기였다(`// TODO: Detect cycles by iterating heap.`). 그래서 순환이
있는 프로그램은 빌드에 따라 다르게 끝났다.

- 디버그(trace) 빌드는 'unreleased refcount: 2'와 살아 있는 객체의 덤프를 찍었지만 종료 코드는 0이었다.
- 릴리스 빌드는 아무것도 알리지 않았다. 순환에 낀 객체의 `@deinit`은 실행되지 않았고, 메모리는 VM이 폐기될 때 페이지와 함께
  돌아갔다.

약한 참조로 순환을 푸는 길은 2026-11-24에 계획에서 뺐다(`project_planned_features.md`). 순환을 버그로 본다는 매뉴얼의 입장은
그대로였으므로, 매뉴얼대로 탐지를 만들거나 매뉴얼을 현실에 맞추는 것 중에서 골라야 했다.

## 선택지

1. 끝에서 panic(채택): 남은 객체가 있으면 타입 이름을 보고하며 panic하고 종료 코드 1로 끝난다.
2. 보고만: 같은 검사를 하되 stderr에 경고만 찍고 종료 코드는 바꾸지 않는다.
3. 문서를 현실에 맞춤: 탐지하지 않고 "스레드 끝까지 누수, `@deinit` 없음"이라고 적는다.

1.0 전에는 구멍을 경고 단계 없이 바로 오류로 만든다는 방침이 있고, 여기에 맞는 것은 1번이다.

## 핵심 관찰: 루트도 그래프 순회도 필요 없다

`check_memory`의 옛 주석은 mark-sweep을 쓸 수 없는 이유로 "unsafe 코드에서는 스택의 포인터가 RC 객체를 가리키지 않을 수
있다"를 들었다. 스택의 포인터를 루트로 믿을 수 없다는 뜻이다.

그런데 프로그램이 끝난 시점에는 루트가 없다. main 블록의 지역 변수와 전역 변수는 이미 deinit되었으므로, 그때 힙에 남은 객체는
모두 힙의 다른 객체가 살려 두는 것이다. 즉 순환에 속하거나 순환에 매달린 객체다. 그래서 힙 페이지를 한 번 훑어 남은 객체를 세는
것으로 충분하고, 실행 중에는 비용이 들지 않는다.

순환이 없는 프로그램이라면 끝에 아무 객체도 남지 않는다는 전제는 테스트 전체가 확인해 준다. trace 테스트(`src/test/setup.zig`)는
이미 모든 behavior 테스트에 "끝에 refcount 합이 0"을 요구한다.

## 규칙

main 블록의 검사:

- eval이 끝까지 돈 뒤, `finishExec`의 처음에 검사한다(`VM.checkCycles`). 남은 객체가 있으면 eval은 `CL_ERROR_PANIC`이다.
- 메시지는 'Reference cycle: N heap objects are still alive after the program ended: `Node` x2. A cycle of
  `^T` references keeps them alive, and their `@deinit` did not run. Point back to a parent with an index or a key instead
  of a `^T`.'이다.
- 프로그램이 끝난 뒤라 스택 프레임은 없다. 힙은 다른 panic처럼 sweep한다.

spawn 스레드의 검사:

- 결과를 destruct한 뒤에 검사한다(`Pool.dropThreadResult`). 그 future를 `await`한 쪽이 'Spawned thread panicked:
  Reference cycle: ... after the thread ended: ...'로 panic한다. spawn 스레드의 panic을 알리는 기존 문구와 같은 꼴이다.
- future를 await하지 않고 버렸거나(6) VM을 정리할 때 거둔 결과는 panic할 스레드가 없다. 이때는 보고 없이 sweep한다.
- 도는 중에 호스트가 `cl_thread_retain`을 부른 스레드(`host_retained`)도 보고하지 않는다. 까닭은 아래 main의 경우와 같다.

메시지의 타입 목록과 머리말:

- 타입은 넷까지 적는다. 프로그램의 타입(core 모듈 밖)을 먼저 적고, 그 안에서는 많은 순서로 적는다. 순환이 문자열이나 버퍼를 많이
  붙들고 있으면 순환을 만든 타입이 가려지기 때문이다.
- 남은 객체가 모두 참조를 담지 않으면 순환일 수 없다. `StrBuffer`나, 관리되는 필드가 없는 구조체의 상자가 그렇다. 이때 머리말은
  'Memory leak: ...'이고 호스트 함수의 누수를 말한다(2026-12-23, N-154).
- 내장 타입만 남았을 때도 머리말은 'Memory leak: ...'이지만, 순환과 호스트의 누수를 둘 다 말한다. `RawBuffer`는 원소 타입을
  모르고, `xs []S`가 자신을 담는 순환도 버퍼만 남기므로 둘을 가를 수 없다.
- unsafe 코드가 놓친 객체도 같은 보고로 나온다. 안전한 코드에서 객체가 남는 길은 순환뿐이라 문구는 순환으로 쓴다.
- 메시지를 만들 메모리가 없으면 main은 'OutOfMemory', spawn은 'Reference cycle.'이다.

아래에 해당하는 eval은 검사하지 않는다. 앞의 셋은 남은 객체가 있는 것이 정상이거나 main 블록을 정리하지 않는 경우다. 뒤의 둘은 호스트의
참조와 순환을 개수만으로 가를 수 없어서 보수적으로 끈 것이다.

- `persist_main`: 지역 변수가 다음 eval로 넘어간다.
- `single_run`: main 블록의 release를 건너뛰고 sweep한다(ReleaseFast CLI).
- 관리되는 값을 돌려주는 `fn main() -> T`: VM이 호스트를 위해 그 값을 들고 있다.
- 시작할 때 힙이 비어 있지 않았던 eval(`Thread.objects_at_eval_start`): 앞선 `persist_main` eval의 지역 변수나, 호스트가
  `cl_str_init` 등으로 만들어 들고 있는 값이 남아 있다.
- 도는 중에 호스트가 `cl_thread_retain`을 부른 eval(`Thread.host_retained`, eval마다 지움): 호스트가 참조를 들고 있다.

호스트는 자기 참조를 놓은 뒤 `cl_thread_check_memory`로 직접 셀 수 있다. 이 함수는 전에는 늘 0을 주었고 이제 실제 개수를 준다.
세는 일을 하는 `Heap.count_objects`도 고쳤다. 각 페이지의 0번 칸을 건너뛰고 있었는데, 0번 칸도 보통 칸이다(`initHeapPage`).

## 하지 않은 것

- 런타임 순환 수거기(CPython · PHP의 trial deletion, Bacon–Rajan). 결정적 deinit이라는 원칙과 맞지 않고, 순환은 지원할 구조가
  아니라 버그라는 입장과도 어긋난다. trial deletion은 `persist_main`에서도 쓸 수 있다는 장점이 있지만, 타입마다 자식을 런타임에
  순회하는 코드가 필요하다. 지금 자식 해제는 컴파일된 `@deinit` 코드가 한다.
- 순환 가능 타입의 정적 판정(`docs/study/11-design-principles-review.md` 1.4 B, Nimony `.acyclic`). 탐지 비용이 끝에 한 번뿐이라
  최적화로서의 가치는 없다. LSP 진단으로서의 가치는 남는다.
- 순환이 만들어진 자리 알려 주기. trace 빌드의 객체 추적(`objectTraceMap`)이 할당 위치를 알지만, 지금은 panic이 먼저 끝난다.

## 리뷰에서 고친 것 (Fable, 2026-12-05)

- persist eval 뒤의 일반 eval이 세션의 지역 변수를 순환으로 보고 sweep했다. 다음 persist eval은 해제된 값을 읽었다. 호스트가
  `cl_str_init`으로 만들어 들고 있는 값도 순환으로 보고되고 해제되었다. 둘 다 eval을 시작할 때의 객체 수를 보고 막았다.
- `host_retained`가 한 번 서면 VM이 살아 있는 동안 검사가 꺼졌다. 이제 eval마다 지운다.
- spawn 스레드가 관리 타입 전역 변수에 쓴 값이 스레드 끝에 남아 순환으로 보고된다. 이것은 순환이 아니라, 패치 전부터 있던 다른
  구멍이다. 스레드의 힙을 해제한 뒤에 전역 변수가 해제된 메모리를 가리켰다(F-273). 2026-12-11부터 spawn 스레드는 그런 전역 변수를
  쓸 수 없다(`project_spawn_globals.md`).

## tars-agent

세션 VM은 `persist_main`이라 검사하지 않는다. 동작이 바뀌지 않으며, 지금처럼 VM 폐기로 정리한다.

## 테스트

- `memory/ref_cycle_panic.cy`: main의 순환과, 순환이 없는 `^T` 트리.
- `concurrency/ref_cycle_spawn_panic.cy`: spawn 스레드의 순환이 `await`에서 panic한다(wasm 제외).
- `lib_test/await.zig`의 두 테스트: 호스트가 future를 retain한다. 위 retain 예외의 근거다.
- `examples/`의 모든 예제에서 순환이 보고되지 않음을 확인했다.
