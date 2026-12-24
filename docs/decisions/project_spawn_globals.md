# spawn 스레드와 힙 값을 담은 전역 (2026-12-11)

상태: 구현됨. findings `docs/study/10-findings-register.md` O-1(F-273) · O-2(N-2). 관련 결정
`project_spawn_result_ownership.md` (스레드는 격리 힙, 통신은 `@send` 복사), `project_ref_cycles.md`(F-273이 순환
진단으로 보이던 것).

## 배경

전역 변수는 VM에 하나이고(`src/vm.zig` `globals`) 힙은 스레드마다 따로다. `spawn`은 인자와 결과의 sendability만 보고,
entry 함수가 전역 변수를 쓰는지는 보지 않았다. 그래서 쓰기와 읽기 모두 문제가 생겼다.

1. 쓰기(F-273): spawn 스레드가 `g = {'x', 'y'}`처럼 관리 타입 전역 변수에 새 값을 넣으면 그 값은 스레드 힙에 있다.
   스레드가 끝나 힙이 정리되면 전역 변수는 해제된 메모리를 가리킨다. await하면 엉뚱한 'Reference cycle' panic이 나고,
   버리면 segfault나 abort가 난다.
2. 읽기(N-2): main이 `names << ...`로 버퍼를 키우는 동안 스레드가 같은 전역 변수를 돌면 'Out of bounds index' panic이나
   segfault가 난다. 읽기만 해도 값 복사가 refcount를 잠금 없이 바꾸므로 경쟁이다.

## 비교

- Rust: `static`은 `Sync`여야 하고 `static mut`은 `unsafe`.
- Swift 6: 가변 전역 변수는 global actor에 격리하거나 `nonisolated(unsafe)`로 표시한다.
- Go: 허용하고 race detector로 사후에 잡는다.

## 결정

힙 값을 담은 전역 변수(`Type.isManaged()`)는 main 스레드의 것이다. spawn 스레드가 그 주소를 얻으면 panic한다.

- 코드 생성(`src/bc_gen.zig` `gen_addr_global`): 관리 타입 전역 변수의 주소는 `const_64` 대신 `global_addr`
  `[dst] [address u64] [*cy.Sym u48]`로 얻는다. 전역 변수의 읽기, 쓰기, borrow는 모두 이 주소를 거친다. relocation
  자리는 `const_64`와 같은 `pc + 2`다.
- VM(`src/vm.c` `GLOBAL_ADDR`): 스레드 id가 0(main)이 아니면 `zCheckGlobal`(2026-12-22 전 이름 `zPanicGlobalOffMain`)이
  'A spawned thread cannot use the global `g`: a global that holds heap values belongs to the main thread. Pass the
  value as an argument of `spawn`, and send the result back through the future.'를 남기고 panic한다. spawn 스레드의 id는
  1부터다(`new_thread`).
- 힙 값이 없는 전역 변수(`int`, 숫자 구조체, `Ptr[T]`, extern 전역 변수)는 전처럼 `const_64`이고 공유한다. 경쟁은 있지만
  VM 메모리를 깨지 않는다. 값은 단어 단위이고 해제할 것이 없기 때문이다.

## 버린 안

- 컴파일 오류: spawn에서 닿는 함수를 호출 그래프로 따라가야 하고, 함수 값이나 trait 호출 너머는 알 수 없다. 실행 시간
  검사는 빠짐이 없고, 비용은 관리 타입 전역 변수에 접근할 때마다 비교 하나다.
- 스레드마다 전역 변수를 두기(thread-local): 기존 코드의 의미가 바뀌고, 전역 변수 초기화를 스레드마다 다시 돌려야 한다.
- 잠금: refcount와 힙 소유는 잠금으로 풀리지 않는다. 스레드 힙의 값이 전역 변수에 남는 문제는 그대로다.

## 남은 것

- 결과의 소멸자(`@thread_drop`)도 spawn 스레드의 Thread로 돈다. 그래서 `@deinit`가 관리 타입 전역 변수를 쓰면 panic한다.
  전에는 `dropThreadResult`가 소멸자 panic을 버렸다. 이제 메시지를 돌려주어 `await`가 'Spawned thread panicked: The
  result's destructor panicked: ...'로 panic한다. await 없이 버린 future(`dropThreadResultQuiet`)는 여전히 로그만
  남긴다.
- `Ptr[T]`는 검사 밖이다(`spawn work(*names)`, `Ptr[T]` 전역 변수). raw 포인터는 원래 안전 밖이다.
- panic은 접근할 때 난다. 스레드가 그 줄에 닿지 않으면 검사도 없다.
- spawn 스레드의 panic trace는 await 자리만 보인다(기존 동작). 대신 메시지가 전역 변수의 이름을 적는다.
- 공유 가변 상태가 필요하면 지금은 인자 · 결과로 주고받는다. 동기화 타입(Mutex 등)은 계획이다.
