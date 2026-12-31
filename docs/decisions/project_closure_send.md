# 클로저 `Func[...]`를 spawn한 스레드로 보내기

작성일 2026-12-31. 기준 HEAD `29b13d2c` 위 작업 트리(`^Dyn` 전송 포함).

상태: 구현됨(2026-12-31). 관련 결정 `project_box_send.md`(박스 전송, 전송 표), `project_dyn_send.md`(타입으로 찾는
`@sendObject` hook), `project_send_verify.md`(N-301, 사용자 `@send`의 검사).

## 배경

`spawn`은 인자와 결과를 `@send`로 받는 스레드의 힙에 복사한다. 클로저 `Func[...]`는 'Expected sendable'이다. 일꾼에게
할 일을 함수 값으로 넘기는 스크립트(`Array[Func[fn(str) -> !void]]`, 콜백 필드가 든 설정)가 이 때문에 막힌다.

## 사실

- 함수 포인터 `fn(...)`(`.func` kind `.ptr`)는 힙 객체가 아닌 64비트 값이다. 바이트코드 pc이거나 host 포인터다. 지금도
  바이트로 보낸다.
- `Func[sig]`(kind `.union`)는 힙 객체다. 객체의 kind는 `bc` · `host` · `closure` · `pinned_closure`다(`heap.zig` `Func`).
  - `bc` · `host`는 pc나 host 포인터 하나를 담는다.
  - `closure`는 pc, `numCaptured`, 캡처 칸 8바이트 × N이다. 객체 type id는 `Func[sig]`라 람다마다 다른 정보가 없다.
  - 캡처 칸마다 힙 객체가 하나 있다. 박스 `^T`이거나 `Func` 객체다. 해제는 칸 객체의 type id로 `@getDeinitObject`를
    찾는다.
- 캡처 의미(`sema_local.captureParentLocal`):
  - `^T`와 `Func`는 같은 객체를 담아 바깥과 공유한다.
  - 그 밖의 값은 클로저를 만들 때 새 박스로 복사하고, 바깥 지역 변수와 공유하지 않는다.
  - borrow를 캡처한 것은 pinned closure(`OpaqueFunc`)이고 보낼 대상이 아니다.
- pc는 VM의 코드를 가리키고 스레드끼리 같이 쓴다(`spawn`의 진입 함수 포인터가 이미 그렇다). host 포인터도 프로세스
  전역이다. 함수 객체에 스레드나 힙 포인터는 없다.
- 캡처 타입은 클로저를 만드는 곳(`popLambdaProc`)에서 모두 안다. 런타임 객체에는 남지 않는다.

## 결정

1. `Func[sig]`를 보낸다. 받는 스레드의 힙에 새 함수 객체를 만든다.
   - `bc` · `host`: 같은 pc나 포인터를 담은 새 객체.
   - `closure`: 칸마다 그 객체의 type id로 `@sendObject` hook을 찾아 보내고(`^Dyn` 전송과 같은 hook), 같은 pc에 그
     복사본을 담은 새 클로저를 만든다.
   - `pinned_closure`는 panic이다. 컴파일 타임에 `OpaqueFunc`로 막히므로 닿지 않을 것이다.
2. 칸 객체의 hook:
   - 박스 칸(`^T`)은 `@sendObject[T]`가 `@send_box(T, ...)`로 보낸다. 전송 표가 같은 박스의 공유와 고리를 지킨다.
   - `Func` 칸(type id가 `Func[sig]`)은 `@sendObject[Func[sig]]`가 그 값을 `@send`로 보낸다. 함수 값은 객체 포인터
     하나라서 칸이 곧 값이다.
3. 공유: 함수 객체도 전송 표에 둔다. 키는 (객체, `type.id(Func[sig])`)다.
   - 한 전송에서 같은 `Func` 객체를 두 번 보면 받는 쪽도 한 객체다.
   - 칸을 먼저 모두 보낸 뒤 클로저를 만든다. 함수 객체만 도는 고리는 없다: 자기를 부르는 클로저는 박스를 거치고, 박스는
     payload보다 먼저 표에 오른다.
   - 칸을 보내다 panic하면, 만든 복사본은 받는 스레드의 힙에 남고 그 스레드의 정리가 쓸어 간다. 박스 전송의 9번과 같다.
4. 의미: 바깥과 공유하던 `^T` 캡처는 받는 스레드에서 새 박스다. 한쪽의 변경을 다른 쪽이 보지 못한다. 박스 전송과 같은
   규칙이고 docs.md에 적는다. 함수 본문이 쓰는 전역은 캡처가 아니다. 받는 스레드에서 힙 전역을 쓰면 지금처럼 panic이다.
5. 검사 시점:
   - `@sendable(Func[sig])`는 통과시키고 `SendUser`를 더한다. 캡처는 런타임에만 보인다.
   - 보낼 수 없는 캡처(뒤에 보낼 수 없는 타입이 든 `^Dyn` 등)는 그 칸의 hook에서 런타임 panic이다.
   - `OpaqueFunc`(`.stack_union`)는 컴파일 오류로 남긴다.
6. hook을 늦게 닿게 한다(`project_dyn_send.md` 5번).
   - 클로저를 만드는 곳은 캡처 칸의 타입(박스 child 또는 `Func` 타입)에 `noteDynObj`를 부른다.
   - `@send`의 `.func` 몸이 부르는 `@send_func`가 닿아도 `@send_dyn`과 같이 모든 `dyn_obj` 타입의 hook을 닿게 한다.
7. N-301 검사(`@send_verify`)에 `.func`를 더한다.
   - 함수 객체를 `@send_mark`하고, 처음 보는 복사본이 클로저면 칸마다 mark한다.
   - 칸 객체가 처음 보는 복사본이면 그 hook(mode 1)으로 payload를 훑는다.
8. `spawn`의 진입으로 클로저를 쓰는 것('A closure cannot be the entry of `spawn`...')은 그대로 둔다. 진입은 함수
   포인터로 시작하는 경로라 따로 다룬다.

## 택하지 않은 것

- 람다마다 hook을 만들어 객체에 적는 방식. 객체 머리를 바꿔야 하고, 칸 객체의 type id로 같은 일을 한다.
- 캡처 박스를 스레드끼리 공유하는 방식. 힙이 나뉜 규칙(`project_box_send.md`)을 깬다.

## 시험

- 캡처 없는 `Func`, host 함수 `Func`, 값 · 문자열 · `Array` · 박스를 캡처한 클로저를 인자와 결과로 보내 부르기.
- 같은 클로저를 두 번 보내면 한 객체, 박스를 클로저와 필드로 함께 보내면 한 박스, 클로저가 든 박스의 고리.
- `Array[Func[...]]`, 레코드의 `Func` 필드, `Map`의 값.
- 보낼 수 없는 캡처는 panic, `OpaqueFunc`는 컴파일 오류.
- 사용자 `@send`가 원본 클로저를 값에 넣으면 섞임 panic.
- 기존 '`spawn_send_*_closure_error`' 시험은 통과로 바꾸거나 다른 보낼 수 없는 타입으로 바꾼다.

## 구현에서 정한 것

- 칸 hook은 `^Dyn`과 같은 `@sendObject[T]`이고, T가 `Func[...]`면 칸 값을 `@send_func`로 보낸다. 보낼 수 없는
  캡처의 panic 문구는 둘에 같게 'A trait object `^Dyn[...]` or a closure holds it, ...'이다.
- 함수 값의 박스 `^Func[...]`(`^^Func`도)는 보내지 않는다. 그 객체는 `^Func` 타입으로 표시되는데(`@boxMarkedByRef`)
  `@send_box`는 child 타입으로 표시한 박스를 만든다. `@send_visit`가 `SendFail`로 돌려, 직접 보내면 컴파일 오류이고
  캡처한 클로저를 보내면 런타임 panic이다. 캡처의 hook 타입은 박스 표시(`sema_local.boxMark`)를 따른다. 그렇지 않으면
  'Missing sendObject.'였다(리뷰).
- 클로저 객체는 바인딩 `@new_func_in(dst, src, slots)`가 받는 힙에 만든다. 칸 복사본은 먼저 `Array[Ptr[void]]`에 모은다.
- 보낼 수 없는 예로 클로저를 쓰던 오류 시험은 `NoCopy` + `@deinit` 타입이나 `^void`로 바꿨다
  (`spawn_send_array_res_error.cy`, `spawn_send_choice_res_error.cy`, `spawn_send_map_void_error.cy`,
  `spawn_send_type_ring_void_error.cy`, `spawn_send_type_ring_later_field_error.cy`). 클로저 필드 시험은 통과 시험
  `spawn_send_closure_field.cy`가 됐다.

## 32비트 대상 (2026-12-31)

- 처음 구현은 캡처 슬롯을 `Ptr[Ptr[void]]` 간격으로 읽고 `Array[Ptr[void]]`에 모았다. 슬롯은 8바이트 `Value`라 포인터가
  4바이트인 wasm32에서는 간격이 어긋나고, `@send`의 `@unsafeCast(T, Ptr[void])`는 크기가 달라 컴파일 오류였다. wasm32에는
  스레드가 없어 그동안 드러나지 않았고, `http_server.serve_parallel`이 `Func`를 보내면서 `sensor_gateway.cy`의 wasm 컴파일이
  깨졌다. 슬롯은 `Ptr[int]` 간격으로 읽고 `Array[int]`에 모으며, 함수 값은 `as[int]`을 거쳐 만든다.
