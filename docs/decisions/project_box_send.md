# 박스 `^T`를 spawn으로 보내기 (2026-12-30)

상태: 구현됨(2026-12-30). 구현에서 결정 3 · 4 · 6을 바꿨다. 아래 "구현에서 바꾼 것" 절이 최종이다. 관련 결정 `project_spawn_result_ownership.md`(`@sendable` 규칙, pull 방식의 결과 전달),
`project_ref_cycles.md`(순환은 버그로 보고), `docs/history/concurrency_model_fit.md`(격리 힙, 통신은 `@send` 복사).

## 배경

`spawn`의 인자와 결과는 `@send`로 받는 스레드의 힙에 복사된다. `[]T` · `Array` · `Heap` · `Map`, 레코드, choice,
option · result는 원소나 필드를 따라 보내지만 박스 `^T`는 보내지 못한다('a box `^T` cannot be sent yet').

박스가 막혀 있어서 생기는 불편은 다음과 같다.

- `Node{next ?^Node}` 같은 연결 구조, 파싱한 트리(자식이 하나이거나 선택적인 노드), `^Config`처럼 여러 곳이 같이 쓰는
  설정 객체를 스레드로 넘기거나 돌려받지 못한다. 그 필드 하나 때문에 레코드 전체에 `@send`를 손으로 써야 한다.
- `[]^T`처럼 박스를 담은 컨테이너도 함께 막힌다.

박스는 다른 값과 성질이 달라서 원소를 따라가는 규칙을 그대로 쓸 수 없다.

1. 공유된다. `^T`는 refcount 객체라 두 박스가 같은 객체를 가리킬 수 있다(`b := a`). 한쪽으로 고치면 다른 쪽에서도
   보인다. 슬라이스는 값이라 "버퍼를 각자 갖는다"로 충분했지만(`[]T`의 sub-slice 규칙), 박스는 그 객체가 무엇인지
   자체가 의미다.
2. 순환할 수 있다. 순환은 버그로 보고 프로그램 끝에서 panic하지만(`project_ref_cycles.md`), 보내는 시점에는 아직 살아
   있다. 박스를 따라 재귀 복사하면 끝나지 않고 'Stack overflow.'로 죽는다.
3. 객체는 보내는 스레드의 힙에 있다. 힙은 그 스레드만 고친다는 규칙 때문에 객체를 옮기거나 두 스레드가 같이 쓸 수
   없다. 받는 힙에 새 객체를 만드는 길밖에 없다. 그 할당은 `heap.new_object_undef(type_id, size)`로 이미 할 수 있다
   (`new_buffer_undef2`가 쓰는 것).

## 다른 언어

| 언어 | 방식 | 공유 · 순환 |
| --- | --- | --- |
| Python `multiprocessing` | pickle로 직렬화해서 복사 | 한 번의 `dump` 안에서는 memo 표로 공유와 순환을 유지 |
| Dart isolate | `SendPort.send`가 객체 그래프를 깊은 복사 | 공유와 순환을 유지 |
| Erlang | 메시지 항을 복사 | 공유는 풀어서 복사(공유가 많은 항이 커지는 문제가 알려져 있음), 불변이라 순환이 없음 |
| Rust | `Arc<T>`는 `T: Send + Sync`면 공유, `Rc<T>`는 `!Send` | 힙이 하나라 복사하지 않고 공유 |
| Nim | `Isolated[T]`, `isolate()`가 그래프가 유일한지 검사하고 채널로 옮김 | 유일한 그래프만 |
| Swift | `Sendable` 클래스만 공유, region isolation(`sending`)은 떨어진 그래프를 옮김 | 옮기거나 불변으로 공유 |
| Zig | 언어 차원의 규칙 없음, 할당자와 포인터를 직접 넘김 | 프로그래머 책임 |

Cyber의 스레드는 격리 힙이라 Rust · Swift · Nim처럼 객체를 옮기거나 공유할 수 없다. 남는 것은 Python · Dart처럼 복사하는
방식이다. 그중에서 공유를 유지하는 쪽(Python · Dart)과 풀어서 복사하는 쪽(Erlang)을 고른다.

## 검토한 방법

1. 박스마다 따로 복사(memo 없음). 구현이 가장 단순하다. 하지만 같은 객체를 가리키던 두 박스가 받는 쪽에서는 다른
   객체가 되어 의미가 바뀐다. 공유가 많은 DAG는 지수적으로 커질 수 있고, 순환에서는 끝나지 않는다. 기각.
2. 유일한 박스만 보낸다(refcount가 1일 때만, 아니면 panic). Nim의 `isolate`와 비슷하다. 하지만 refcount는 실행 중에만
   알 수 있어서 컴파일 오류가 아닌 panic이 되고, `b := a` 한 줄로 결과가 달라진다. 옮기는 것도 아니고 어차피 복사하므로
   유일성을 요구할 이유가 없다. 기각.
3. 한 번의 전송 안에서 memo 표로 공유를 유지한다(Python · Dart 방식). 같은 원본 객체는 받는 힙에 한 번만 만들고, 다시
   만나면 그 복사본을 retain해서 돌려준다. 공유가 그대로 유지되고, 순환도 표에서 멈춰 끝난다. 채택.

## 결정

1. `^T`는 `T`를 보낼 수 있으면 보낼 수 있다. 받는 스레드의 힙에 `T`의 새 객체를 만들고 payload를 `@send`로 채운다.
   - `@sendable`은 `.ref` 타입을 그 child로 판단한다. 재귀 가드는 박스에서 소비하지 않는다(`Node{next ?^Node}`는
     `Node` → option → 박스 → `Node`에서 가드에 걸려 참이 된다).
   - payload가 `@deinit`이나 `NoCopy`를 가지면 `T`의 규칙을 그대로 따른다. `^os.File`은 `File.@send`로 보내고,
     `@send`가 없는 `@deinit` 타입의 박스는 거부한다. 같은 `^File`을 두 곳에서 가리키면 `File.@send`는 한 번만 불리고
     받는 쪽에서도 핸들 하나를 공유한다.
   - 크기가 타입마다 다른 객체(`@size`를 선언한 타입, `RawBuffer` · `StrBuffer` 같은 버퍼)의 박스는 거부한다. 새 객체의
     크기를 `type.size(T)`로 정할 수 없다. `^[]T` · `^str` · choice의 박스는 `type.id(T)`와 `type.size(T)`로 된다.
2. 공유는 한 번의 전송 안에서 유지한다. 전송 하나는 `spawn` 한 번의 인자 전체, 또는 결과 하나다.
   - `spawn f(a, a)`로 같은 박스를 두 번 넘기면 받는 쪽에서도 같은 객체다. `@send`는 `Ptr`로 읽기만 하고 원본을
     소비하지 않으므로, 인자 전체에 표 하나를 두어도 `NoCopy` 인자의 `move`와 부딪치지 않는다.
   - 전송이 다르면 독립된 복사다. 같은 박스를 두 `spawn`에 넘기면 두 스레드는 각자의 객체를 받는다.
   - 보낸 쪽과 받는 쪽은 객체를 공유하지 않는다. 받는 쪽에서 고쳐도 보낸 쪽 객체는 바뀌지 않는다. 문서에 "박스는
     복사되어 가고, 두 스레드가 같은 객체를 쓰지 않는다"로 적는다.
3. memo 표는 받는 스레드(`dst`)에 전송마다 하나씩 쌓는다(스택).
   - `@send(dst, src)`의 시그니처와 사용자 `@send` 메서드(`self.x.@send(dst)`)를 바꾸지 않고 모든 중첩 호출에서 닿으려면
     모든 호출이 받는 `dst`에 두는 것이 맞다.
   - 한 `dst`로 들어가는 전송이 겹칠 수 있다. `@send` 안의 `await`는 fiber가 실제로 suspend할 때만 panic하므로
     (`core.zig`의 `no_suspend` 검사), 결과 타입의 사용자 `@send`가 `spawn`하고 `await`하면 같은 스레드로 안쪽
     `@take_result`가 돈다. 그래서 표 하나를 두고 끝에서 비우면 바깥 전송의 공유와 순환 처리가 깨진다. 전송을 시작할
     때 새 표를 쌓고 끝날 때 내린다. 표는 처음 박스를 만날 때 만든다. 박스가 없는 전송은 비용이 없다.
   - 다른 OS 스레드와는 경쟁하지 않는다. 인자는 새 스레드가 시작하기 전에 보내는 스레드가 복사하고, 결과는 받는
     스레드가 자기 자신에게 복사한다.
   - 감싸는 곳은 세 군데다. `@spawn`의 인자 복사 루프, `Scope.spawn`의 인자 복사 루프(`@spawn`과 따로 있다), 결과를
     받는 `Future.@take_result`(`await`의 `@receive`와 `outcome()`이 둘 다 부른다).
   - 키는 원본 객체 주소, 값은 받는 힙의 객체 주소와 type id다. 표는 전송이 끝날 때까지 원본을 retain한다(Python
     pickle의 memo와 같다). 사용자 `@send`가 임시 박스를 만들어 보내고 해제하면, 그 주소가 다음 원소에서 다시 나와
     엉뚱한 복사본을 돌려줄 수 있기 때문이다. 찾을 때 type id도 맞춰 본다.
   - 전송 밖에서 사용자가 `@send(dst, ...)`를 직접 부르면 쌓인 표가 없다. 그때 박스는 그 호출 하나를 전송으로 보고
     임시 표를 쓴다.
4. memo가 두 번째로 돌려줄 때의 retain은 `dst` 힙에 한다. `@retain`은 실행 중인 스레드의 힙을 쓰므로, 인자 경로(보내는
   스레드가 실행)에서 `dst` 객체를 retain하면 Debug에서 'Retaining untracked heap object'로 abort한다. 스레드를 받는
   retain 바인딩(`@retain_in(thread, obj)`)을 더한다. 할당은 `new_buffer_undef2`처럼 `heap.new_object_undef`를 `dst`
   힙에서 부르면 된다.
5. 순환은 보내되 순환 그대로 복사한다. 원본의 순환이 이미 버그이고, 받는 스레드가 끝날 때 기존 순환 탐지가 같은 문구로
   보고한다(`Spawned thread panicked: Reference cycle: ...`). 보내는 시점에 따로 검사하지 않는다.
6. 전송 도중 panic.
   - 인자 경로: 새 스레드가 시작하지 않았으므로 `dropUnstarted`가 그 힙을 페이지째 해제한다. 표도 그 스레드와 함께
     해제한다.
   - 결과 경로: 받는 스레드 자신이 panic한다. spawn된 스레드면 그 panic은 부모의 `Outcome.panicked`가 되고, main
     스레드는 다음 eval(`prepEval`)에서 다시 쓰인다. 프로세스가 끝나지 않으므로 쌓인 표를 panic 정리와 `prepEval`에서
     비우고, 표가 잡은 원본의 retain을 푼다.
   - 순환을 위해 payload를 채우기 전에 표에 넣은 객체가 있다. panic 쓸기가 이런 객체를 undef인 payload로 destruct하지
     않게 한다. 객체를 만들 때 payload를 0으로 채우고 표에 "채우는 중"을 표시해, 쓸기는 그런 객체를 destruct 없이
     해제한다.
7. `@sendable`의 재귀 가드를 늘리는 것이 선행 작업이었다(2026-12-30 구현). 가드가 지나온 레코드 셋(`a` · `b` · `c`)이라
   레코드 넷이 도는 상호 재귀(`A → B → C → D → A`)는 슬라이스로도 'The calls at compile time are nested too deeply.'
   컴파일 오류였다. 박스의 주 용도인 AST(Expr · Stmt · Block · Decl)가 바로 이 모양이다.
   - comptime 값은 타입 목록이 될 수 없어서, 이미 본 레코드 · choice를 템플릿 타입 사슬 `SendSeen[R, Rest]`(끝은 `void`)로
     나타낸다. `@send_visit(T, seen)`은 DFS다. 늘어난 집합을 돌려주거나 실패 표시 타입 `SendFail`을 돌려주고, 필드
     루프가 그 집합을 이어받는다. 이미 본 타입은 그 자리에서 보낼 수 있다고 보고, 그 타입 자신의 검사(위에서 시작한
     것)가 나머지 필드를 본다. 실패는 어디서든 전체 실패라 건전하다.
   - 처음에는 지나온 경로(`SendPath`)만 넘겼다. 그러면 같은 타입을 단순 경로 수만큼 다시 검사해서, 레코드 N개가 서로를
     모두 담으면 컴파일이 폭발했다(리뷰 측정, Debug: K5 31 s, K6 3분 뒤 메모리 부족, 타입 15개 AST 55 s). 방문 집합으로
     바꾼 뒤에는 타입마다 한 번이다. ReleaseSafe에서 K8 0.09 s, 같은 AST 0.02 s. Debug에서 수 초가 드는 것은 안전
     할당자가 할당마다 스택을 되감는 비용이고, 기존 spawn 테스트도 같은 수준이다(변경 전후 같은 테스트 시간이 같다).
   - `@send_seen(T, seen)`은 inline eval에 `while`이 없어 재귀이고, 한 호출에 여덟 칸을 본다. 필드를 읽는 도우미도 한
     단계(`send_seen_part`)로 줄였다. comptime 호출 하나가 Debug에서 컴파일러 스택을 크게 먹어 깊이가 곧 한계다.
   - 잰 것: 서로 다른 레코드를 슬라이스로 순환 없이 중첩하는 깊이는 Debug에서 16단계(변경 전)에서 19단계로, ReleaseSafe는
     30단계 안팎이다. 고리는 변경 전 3타입이 한계였고, 지금은 같은 깊이 한계까지 된다.
8. 범위에서 뺀다.
   - 트레이트 객체 `^Dyn[Trait]`(`.ref_trait`): 구체 타입을 컴파일 타임에 알 수 없어 `@send`를 고를 수 없다. 'Expected
     sendable'로 남긴다. 2026-12-31에 타입으로 찾는 hook으로 열었다(`project_dyn_send.md`).
   - 클로저 `Func`(박스로 표시되는 함수 객체): child가 sendable이 아니라 규칙상 자연히 빠진다. 캡처 환경을 보내는 것은
     별도 문제로 `project_planned_features.md`에 남긴다. 2026-12-31에 열었다(`project_closure_send.md`).

## 구현에서 바꾼 것

결정 3 · 4 · 6은 구현하면서 더 단순한 방법으로 바꿨다. 아래가 최종이다.

1. memo는 받는 스레드가 아니라 전송을 돌리는 스레드에 둔다(`src/send_memo.zig`, `Thread.send_memo`). Zig 바인딩은
   실행 중인 스레드 `t`를 늘 받으므로 `@send`의 시그니처를 바꾸지 않고도 모든 중첩 호출에서 닿는다. 인자는 보내는
   스레드가, 결과는 받는 스레드가 돌리니 어느 쪽이든 그 스레드만 memo를 만진다. 전송이 겹치면 스택에 표를 하나씩 쌓는다.
   panic 뒤의 정리도 그 스레드 하나에서 끝난다(`VM.prepEval`, `Thread.deinit`).
2. 원본을 retain하지 않는다. 대신 전송 중에는 실행 중인 스레드의 힙이 객체를 해제할 때 memo에서 그 주소를
   지운다(`Heap.send_memo`, `freePoolObject` · `freeBigObject`의 한 줄). 원본을 retain하면 결과 경로에서 원본이 끝난 스레드의
   힙에 있어, 힙마다 따로인 Debug 추적과 panic 뒤 해제가 엇갈린다. 해제될 수 있는 것은 사용자 `@send`가 만든 임시 박스와,
   결과 경로에서 사용자 `@send`가 받았다 버린 복사본(받는 스레드의 힙)이다. 둘 다 실행 중인 스레드의 힙에 있으니, 표는
   원본 → 복사본과 복사본 → 원본을 함께 두고 어느 쪽이 해제돼도 그 쌍을 지운다. 추적을 끈 빌드의 `vm.c` `freeObject`는 풀 객체를 직접 해제하므로, 전송 중에는
   `Heap.c.sending`을 보고 `zFreePoolObject`로 돌린다(이것이 빠지면 ReleaseSafe에서만 'wrong copy'가 났다). 결과의 원본은 끝난 스레드의 힙에 있고, 그 힙은 전송 동안 아무것도 해제하지
   않는다. 훅을 끈 빌드에서는 임시 박스 테스트가 'wrong copy 199: 394'로 실패해, 테스트가 실제 주소 재사용을 잡는 것을
   확인했다.
3. memo가 두 번째로 돌려줄 때의 retain은 `@retain_in(dst, obj)`로 받는 스레드의 힙에 한다(결정 4 그대로).
4. 박스 객체는 `@new_box_in(dst, type.id(C), type.size(C))`로 만든다. `.lift`의 방출(`mir_bc.zig`)과 같은 type id ·
   크기이고, payload는 0으로 채운다. 원본은 `(as[Ptr[Ptr[void]]] src).*`로 retain 없이 읽는다.
5. 사용자 `@send`에서 박스 필드를 보내는 방법은 `dst.send(&self.field)`다(`fn (Thread) send(src &%T) -> T`). core의
   `@send`는 스크립트에서 부를 수 없고, `self.next.@send(dst)`는 메서드 호출이 박스를 벗겨 payload 타입의 `@send`를
   부른다. `dst.send`는 보낼 수 있는 아무 값이나 받는다. 전송마다 표에 `dst`를 적고(`@send_enter(dst)`), `dst.send`는
   전송 밖이거나 `dst`가 다르면 panic한다(`@send_check`). 그래서 `@send`가 저장해 둔 `Thread`를 나중에 써도 끝난
   스레드의 힙에 할당하지 않는다.
6. 더 거부하는 것: `^void`(불투명 핸들, `Table`)와 `RefChild`(포인터가 박스의 객체 안을 가리켜서, 복사하면 다른 힙을
   가리킨다). 박스 필드를 가진 std 타입은 모두 비공개라 사용자가 `spawn`으로 넘길 수 없다.
7. 박스를 "보낼 수 없는 예"로 쓰던 오류 테스트는 클로저를 쓰도록 바꿨다(`spawn_send_*_closure_error.cy`).
8. 인자를 보내는 `@send`가 복사본을 버리면(`_ = dst.send(&self.a)`) 보내는 스레드가 그것을 release한다(N-300). 전송
   표는 이 전송이 다른 스레드 힙에 만든 객체를 `foreign`에 적고(`@new_box_in`, `@new_buffer_undef(thread, ...)`), 전송
   동안 실행 중인 힙은 그 객체의 해제를 주인 힙으로 돌린다. 바이트 버퍼는 제 `buffers` 표에 없으면 `dst`의 힙에서
   해제한다. 추적 빌드의 refcount 검사와 개수도 주인 힙에서 센다(`Heap.traceOwner`, `zTraceOwner`). 새 스레드는 아직
   시작하지 않았으니 다른 OS 스레드에서 그 힙을 고쳐도 경합이 없다(인자를 그 힙에 할당하는 것과 같다). 그래서 인자의
   전송은 `@send_args`에서 끝나고, 스레드가 시작하기 전에 표를 닫는다. 바이트 버퍼는 모든 표의 `dst` 힙에서 찾는다
   (`bufferOwner`, 겹친 전송).
   남은 것(N-301): 복사본을 전송 밖에 두거나(global에 저장한 뒤 나중에 버림) 실행 중인 스레드에서 고치면(`c += x`)
   여전히 다른 힙이 섞인다. 표가 닫히면 기록이 없기 때문이다. 문서에 금지로 적었다.
9. 채우는 중인 복사본: 고리에서 `dst.send`가 돌려준 복사본은 payload가 아직 0일 수 있다. 사용자 `@send`가 그것을 읽으면
   0 값을 보고, `^T` 필드는 null 포인터다. 고리를 만들려면 그 복사본을 돌려줘야 하므로 막지 않고, 문서에 적는다.

## 바뀌는 다른 곳

- `Future.@receive`는 `#if @sendable(T)`로 `@send`를 인스턴스화할지 가른다. 호스트 future `Future[^T]`도 이제 `@send`를
  인스턴스화한다. 호스트 future는 spawn을 거치지 않으므로 그 분기는 실행되지 않지만 컴파일은 되어야 한다.
- `Future{inner ^FutureValue}`는 지금까지 박스 규칙으로 막혔다. 앞으로는 `FutureValue.@deinit`에 기대어 막히므로,
  `Future`를 `spawn`으로 보내는 것이 여전히 오류인지 회귀 테스트를 둔다.
- 박스 필드 때문에만 보내지 못하던 std 타입이 보낼 수 있게 된다. 의도한 것인지 전수 점검한다(`http_server.cy`,
  `coap.cy`의 박스 필드를 가진 타입 등). 자원을 가진 타입이면 `@deinit`이나 `NoCopy`로 막혀야 한다.
- 오류 문구에서 "a box `^T` cannot be sent yet"를 빼고, 트레이트 객체와 클로저를 못 보낸다는 안내로 바꾼다. 기존
  `spawn_send_box_field_error.cy` 계열 테스트가 바뀐다.

## 구현할 때 확인할 것

- 받는 힙에 만든 객체는 보내는 스레드에서 `^T`로 들면 안 된다. 그 스레드의 retain · release가 남의 힙 객체를 건드린다.
  `@init_ustr_undef(thread, ...)`처럼 `Ptr`로 다루고, 마지막에 refcount 1인 채로 `^T` 값에 넣는다.
- 깊이: 연결 리스트는 길이만큼 `@send`가 재귀한다. 기본 스택 128 MiB에서 몇 만 노드까지 되는지 재고 문서에 적는다.
  긴 목록은 슬라이스로 두는 것이 낫다는 기존 안내(Back references 절)와 같은 방향이다.
- 사용자 `@send`에서 박스 필드를 보내는 방법을 정한다. `self.next.@send(dst)`는 메서드 호출이 박스를 벗겨 `Node.@send`를
  부를 수 있다. 일반 `@send(dst, *self.next)`를 쓰게 할지, 박스 전용 메서드를 둘지 구현에서 확인하고 문서에 적는다.

## 테스트 계획

- `Node{next ?^Node}` 연결 리스트를 보내고 돌려받기, `?^Node`가 `none`인 경우.
- 공유 유지: 같은 박스를 두 필드에 넣은 레코드를 보낸 뒤 받는 쪽에서 한쪽으로 고치면 다른 쪽에서 보이는지.
  `spawn f(a, a)`와 `s.spawn`, `outcome()`으로 받은 결과도 같은지.
- 전송이 다르면 독립: 같은 박스를 두 `spawn`에 넘기고 각자 고친 값이 섞이지 않는지.
- 겹친 전송: 결과 타입의 사용자 `@send`가 `spawn`하고 `await`해도 바깥 전송의 공유가 유지되는지.
- 주소 재사용: 사용자 `@send`가 임시 박스를 만들어 보내고 해제하는 원소를 여럿 담은 리스트(ReleaseSafe에서도).
- `[]^T` · `Array[^T]` · `Map[str, ^T]` 안의 공유, 공유된 `^os.File`.
- 순환을 보내면 끝나고, 받는 스레드 끝에서 순환 보고가 나는지.
- 전송 도중 panic: 인자 경로와 결과 경로 각각, 순환 중간에서 panic, 그 뒤 main의 다음 eval.
- 레코드 넷 이상이 박스로 도는 AST 모양 타입.
- `^Dyn[T]`, 클로저, `@size` 타입의 박스, `Future`는 'Expected sendable' 오류.
- 깊은 리스트(수만 노드)에서 스택 한계, Debug refcount 검사로 누수 없음.
