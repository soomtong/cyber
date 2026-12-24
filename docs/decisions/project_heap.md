# `Heap[T]`: 우선순위 큐 (2026-12-03)

상태: 구현됨, 사용자 결정(2026-12-03, "core에 Heap[T] 추가").

## 계기

karan Graph 예제(`examples/shortest_path.cy`의 Dijkstra, `examples/spanning_tree.cy`의 Prim)는 가장 가까운 곳을 꺼내는
우선순위 큐가 필요하다. std와 core에 우선순위 큐가 없어서 예제마다 이진 힙을 다시 짜야 했다.

## 비교

- Python `heapq`: 리스트 위의 함수다(`heappush` · `heappop` · `heapify` · `heapreplace` · `nsmallest`). 최소 힙이고
  원소의 `<`로 비교한다. 우선순위는 튜플 `(dist, node)`로 붙인다.
- Rust `BinaryHeap<T: Ord>`: 최대 힙이다. 최소 힙으로 쓰려면 `Reverse(x)`로 감싼다. `push` · `pop -> Option<T>` · `peek`
  · `len` · `into_sorted_vec`가 있고, `From<Vec<T>>`가 O(n) heapify다.
- Zig `std.PriorityQueue(T, Context, compareFn)`: 비교 함수와 문맥을 타입 인자로 받는다. `add` · `remove` ·
  `removeOrNull` · `peek` · `count`가 있다.
- Nim `heapqueue.HeapQueue[T]`: 원소의 `<`로 비교하는 최소 힙이다. `push` · `pop` · `[0]` · `len` · `toHeapQueue`가
  있다.
- Go `container/heap`: 쓰는 쪽이 `heap.Interface`(Len · Less · Swap · Push · Pop)를 구현한다.

## 결정

1. core의 `Heap[T]`는 `T`의 `<`로 비교하는 이진 최소 힙이다(Nim · Python과 같다). `pop`이 가장 작은 원소를 낸다. 다른
   순서가 필요하면 원소 타입에 `<`를 선언한다(``fn (&Step) `<`(o &Step) -> bool``). 큰 것부터 꺼내려면 거꾸로 비교하는
   `<`를 선언하거나 부호를 바꾼 수를 넣는다.
2. 메서드: `Heap[T]{...}`(`@init_sequence`, O(n) heapify), `push(val)`, `pop() -> ?T`, `peek() -> ?T`, `len()`,
   `clear()`. 이름은 Rust · Nim을 따랐다.
3. `Heap[T]`는 `NoCopy`이고 `Array[T]`를 쥔다(`Array`처럼 복사하지 않는다).
4. 원소는 복사할 수 있어야 한다(`Array.pop`과 같은 제약). `NoCopy` 원소와 `<`가 없는 원소는 만드는 자리에서 각각 다음
   오류가 난다: '`Heap` needs elements that can be copied, and `Array[int]` is `NoCopy`.', '`Heap` orders its elements
   with `<`, and `Q` has none. Declare ``fn (&Q) `<`(o &Q) -> bool``.'
5. 같은 원소가 나오는 순서는 정하지 않는다(안정하지 않다). 들어온 차례가 필요하면 원소에 번호를 넣어 `<`에서 비교한다.

## 하지 않은 것

- Zig · HashMap식 비교 함수 타입 인자(`Heap[T, LESS]`). 필요해지면 `Map`/`HashMap`처럼 따로 더한다.
- `decrease_key`. Dijkstra는 같은 곳을 다시 넣고, 꺼낼 때 오래된 것을 건너뛴다.
- `push_pop` · `replace`, 정렬된 꺼내기(`into_sorted`), 순회.
- `NoCopy` 원소.

## 구현

`src/builtins/core.cy` `Heap`(`sift_down` · `swap`은 내부). 테스트는 `src/test/core/heap.cy`, 오류 테스트는
`core/heap_nocopy_error.cy` · `core/heap_no_less_error.cy`다.

## 알게 된 것

- `sink`는 매개변수 수식어(`sink T`)라 메서드 이름으로 쓸 수 없다('ParseError: Expected a name.').
- 검사를 따로 함수(`Self.check()`)로 두면 그 함수가 특수화되기 전에 본문의 다른 오류가 먼저 나온다. 그래서 진입 메서드
  맨 앞에 `#if`로 둔다.
