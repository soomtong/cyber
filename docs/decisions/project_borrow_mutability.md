# 빌림의 쓰기 권한: `&T`를 읽기 전용으로 만들지 않는다 (2026-12-08)

상태: 결정됨, 사용자 결정(2026-12-08, "응 문서 수정하고 결정 문서로 남겨줘"). 코드 변경은 없고 매뉴얼 문구만 고쳤다.
같은 날 보강했다. 읽기 전용 span `[&const]T`가 다른 작업(findings N-3)으로 들어온다(아래 "보강" 절). `&T`를 읽기
전용으로 만들지 않는다는 결정과 `&const T`를 미룬다는 결정은 그대로다.

## 물음

두 가지 안이 나왔다.

- A안: `&T`는 읽기만 하고, `&&T`는 읽고 쓴다.
- B안: 지금 모델을 두고 읽기 전용 borrow `&const T`를 더한다.

## 지금 모델

`&`와 `&&`를 가르는 축은 쓰기 권한이 아니다. 다른 borrow를 무효로 만들 수 있느냐다(매뉴얼 "Choosing a receiver",
"Exclusive borrows").

- `&T`: 여럿이 함께 산다. 모두 읽을 수 있고, 관리되지 않는 값(`int` · `float` · `bool`, 그런 것들의 struct, slice
  원소)은 그 자리에서 쓸 수 있다.
- `&&T`: 하나만 산다. 버퍼를 다시 잡거나 해제하는 일(append · clear, `str` · slice · `Map` 교체)은 여기서만 된다.

관리되지 않는 값을 그 자리에서 쓰는 일은 다른 borrow가 가리키는 메모리를 해제하지 않는다. 그래서 `&T`를 통한 쓰기는 이미
메모리 면에서 안전하다.

## 비교

- Rust: `&T`는 읽기이고 `&mut T`는 쓰기와 배타다. 쓰기와 배타성이 한 축이라 공유 상태를 바꾸려면 `Cell` · `RefCell`이
  필요하다.
- Swift: `inout`은 배타 접근이다(exclusivity enforcement). 그 밖의 공유는 값 복사나 클래스 참조로 한다.
- C++ · Zig: `const T&` · `*const T`로 읽기 전용을 표시한다. 배타성은 검사하지 않는다.
- D: transitive `const`를 쓴다. 깊은 const라 참조 뒤도 못 바꾼다.

## 결정

A안도 B안도 택하지 않는다. 축은 "무효화 가능성" 하나로 둔다.

A안을 버린 까닭:

- 메모리 안전성이 늘지 않는다. 지금 규칙이 이미 막는다. 얻는 것은 "`&T`를 받는 함수는 값을 바꾸지 않는다"는 추론의
  편의뿐이다. no-alias 최적화는 바이트코드 VM 하나만 두는 방향(`project_direction.md`)에서 쓸 데가 거의 없다.
- 쓰기와 배타성이 묶인다. `for self.items |x|: self.n += 1`을 쓰거나 그 안에서 `self.inc()`를 부르면 `inc`가 `&&`가
  되고, 루프가 `self`를 빌리는 동안 'Expected exclusive access'가 난다. 스크립트에서 가장 흔한 "세면서 돌기"가 막힌다.
- 파급이 크다. 2026-12-08 기준으로 `src/std` · `src/builtins` · `examples`에 `fn (&X)` 수신자가 830개, `fn (&&X)`가
  305개 있다.

B안을 미룬 까닭:

- borrow가 세 종류가 되고 span도 `[&const]T`가 필요하다. 강제 변환(`&&T` → `&T` → `&const T`), 오버로드 순서, 제네릭
  `%T` 추론에 모두 손이 간다.
- 얕은 const와 깊은 const 모두 문제가 있다. 얕은 const면 `^T` 뒤에서 값이 바뀌어 보장이 샌다(지금도
  `self.node.xs.append(1)`은 검사하지 않는다). 깊은 const면 `^T`의 공유 의미와 부딪힌다.
- 얻는 것은 의도 표시 하나다. Python · Perl · Shell을 대신하는 스크립트 CLI에서 복잡도만큼의 값이 아니다.

## 함께 고친 것

- 매뉴얼 "Passing a slice to a function"의 'A function that only reads takes `[&]T`'는 `[&]T`가 읽기 전용이라는 오해를
  불렀다. "slice를 늘이거나 관리되는 원소를 바꾸지 않는 함수"로 고치고, `[&]T`가 읽기 전용이 아님을 적었다.
- "Choosing a receiver"에 두 가지를 적었다. 두 borrow는 쓰기 여부가 아니라 무효화로 갈린다. 읽기 전용 borrow는 없다.

## 다시 볼 때

예제에서 "함수가 값을 몰래 바꿔서 생긴 버그" 같은 마찰이 실제로 나오면 B안을 다시 연다. 그때 정할 것은 얕은 const와 깊은
const의 선택, span 꼴, 강제 변환과 오버로드 순서다.

## 보강: 읽기 전용 span `[&const]T` (2026-12-08)

### 계기

계기는 findings N-3이다(`docs/study/10-findings-register.md`, 2026-12-07 `binary` 리뷰). `str.span()`이 쓰기 가능한
`[&]byte`를 줬다. 그래서 `s := 'hello'; w(s.span())`을 부르면 `fn w(d [&]byte): d[0] = 'J'`이 리터럴을 바꿨다. 다음
`print('hello')`는 `Jello`를 찍었고, 그 문자열을 키로 쓴 `Map`도 깨졌다.

`byte`는 관리되지 않는 값이고, 이 쓰기는 아무것도 해제하지 않는다. 그래도 구멍이다. 위 "결정"의 첫 근거("메모리 안전성이
늘지 않는다")는 borrow가 가리키는 주인이 쓸 수 있는 값이라는 전제를 깔고 있었다. 주인이 불변이면 그 전제가 깨진다.

- `str`은 불변이다. 리터럴은 정적 데이터를 공유하고, 같은 문자열이 버퍼를 나누며, `Map` 키의 해시가 내용에 묶인다.
- `const` 집합 값도 같은 문제가 있었다. 읽기 전용 slice 타입이 없어 slice를 막았다(`project_const_aggregates.md`의 "왜
  슬라이스는 아닌가", "하지 않은 것"의 읽기 전용 슬라이스 타입).

정리하면 쓰기 권한의 축은 둘이다.

| 축 | 누가 정하나 | 꼴 |
| --- | --- | --- |
| 다른 빌림을 무효로 만들 수 있나 | 빌리는 쪽이 하려는 일 | `&T` / `&&T` |
| 주인을 쓸 수 있나 | 주인의 성질(`str`, 상수) | `[&]T` / `[&const]T` |

첫 축만 있던 앞의 결정은 그대로 맞다. `&T`의 쓰기는 두 번째 축이 "쓸 수 있음"일 때 안전하다. 두 번째 축이 필요한 곳은
지금 연속된 원소의 뷰, 곧 span뿐이다. 그래서 span에만 읽기 전용 꼴을 둔다.

### 정한 것 (사용자 결정, HANDOFF의 findings 결정)

- 꼴은 `[&const]T`이고 내부 타입은 `ConstSpan[T]`다(Zig `[]const T` 식). 앞서 미룬 B안의 `[&const]T`가 이 꼴이다.
- `str.span()`은 `[&const]byte`를 돌려준다.
- `ConstSpan`에는 `@index_addr`가 없다. `xs[i]`는 복사본을 읽고, 원소에 쓰거나 원소의 주소를 얻지 못한다.
- `[&]T` → `[&const]T`는 암묵 변환이고, 반대는 오류다. 인자 자리에서는 `[]T` · `Array[T]` · `[N]T` · `[&]T`를
  `[&const]T` 매개변수에 빌려줄 수 있다(`project_span_arg.md`의 span 변환을 잇는다). 제네릭 `[&const]%T`는 `[&]T`에서도
  `T`를 묶는다.
- 읽기만 하는 std 함수의 매개변수를 `[&const]T`로 바꾼다. 그러면 `str`의 바이트와 slice를 같은 함수가 받는다.

### 그대로 두는 것

- `&T`는 읽기 전용이 아니다. 앞의 A안을 버린 근거(쓰기와 배타성의 결합, "세면서 돌기", 수신자 830개)는 그대로다.
- 단일 값의 `&const T`는 여전히 미룬다. 불변 주인을 `&T`로 빌리는 길이 생길 때 다시 본다. 지금은 `str`을 `&str`로 빌려도
  `str` 자체가 관리되는 값이라 `&T`를 거쳐 바꾸지 못한다('Cannot replace a managed value through a shared borrow.').
  바이트에 닿는 길은 span뿐이었다.
- 얕은 const와 깊은 const 가운데 span은 얕은 쪽이다. `[&const]^Node`의 원소 뒤 `Node`는 `^T`의 규칙을 따른다.
  `&const T`를 다시 열 때 이 선택을 같이 본다.

### 매뉴얼에서 맞출 것

`3f370133`에서 쓴 문장 둘이 `[&const]T`와 어긋난다. `[&const]T`를 매뉴얼에 넣을 때 함께 고친다.

- "Choosing a receiver"의 'There is no read-only borrow': 수신자 `&T`의 이야기로 좁히고 `[&const]T`를 가리키게 한다.
- "Passing a slice to a function"의 표와 끝 문단: 읽기만 하는 함수는 `[&const]T`, 원소를 그 자리에서 쓰는 함수는
  `[&]T`를 받는다고 쓴다.

