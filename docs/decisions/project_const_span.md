# 읽기 전용 span `[&const]T` (2026-12-08)

findings N-3(`binary` 리뷰)은 `str.span()`이 쓰기 가능한 `Span[byte]`를 돌려주는 구멍이다. 그래서
`fn w(d [&]byte): d[0] = 'J'`가 문자열 리터럴을 바꿨다. 다음 `print('hello')`가 `Jello`를 찍고 Map 키도 깨졌다. core에는
`#[unsafe]`와 'TODO: readonly Span' 주석, 빈 `type ConstSpan[T Const]` 자리가 있었다.

## 결정 (사용자: "[&const]T 타입", 권장안)

Cyber의 공유 borrow(`&T`, `[&]T`)는 "해제를 막는 borrow"다. 그래서 관리되지 않는 원소는 쓸 수 있고(Zig `[]u8`과 같다),
읽기 전용은 별도 표시가 필요하다.

| 언어 | 읽기 전용 | 쓰기 가능 |
| --- | --- | --- |
| Rust | `&[u8]` | `&mut [u8]` |
| Zig | `[]const u8` | `[]u8` |
| Nim | `openArray[T]` | `var openArray[T]` |
| Python | `bytes` · `memoryview(readonly)` | `bytearray` |

- 고른 꼴: Zig처럼 타입에 const를 붙인 `[&const]T`다. 내부 이름은 `ConstSpan[T]`다(upstream 자리를 채움, `T Any`).
- 버린 안은 둘이다.
  - `[&]T`를 읽기 전용으로 하고 `[&&]T`를 더하기: `&T`가 쓰기를 허용하는 지금 규칙과 어긋난다. sort, reverse, decode
    버퍼 등 쓰는 곳도 모두 바꿔야 한다.
  - str 전용 뷰: 다른 읽기 전용 요구가 나오면 다시 풀어야 한다.

## 동작

- 파서에서 `[&const]T`는 `is_const`가 붙은 `span_type` 노드다. sema와 cte가 `ConstSpan[T]`로 푼다. 이름은 `[&const]T`로
  출력한다.
- 필드 `-base &T` · `-length int`는 비공개다(core만). 메서드는 다음과 같다.
  - `@index`: 원소를 복사해 준다. `@index_addr`가 없어 원소 쓰기는 'Can not write an element of `[&const]int`, a read
    only span. ...' 오류다.
  - `@slice` 셋, `len`, `iterator` · `next`, `==`, `contains`, `index`, `join`
  - `max` · `min` · `*_by_key`(복사 가능 T)
  - `starts_with` · `ends_with`, `to_slice`, `as_bytes`, `const_span`
  - `ptr()`: C에 넘길 원시 포인터다. 쓰면 미정의다.
  - `@init_sequence`: 리터럴 `{1, 2}`에 쓴다.
- `[&const]T` 매개변수에는 `[]T` · `Array[T]` · `[N]T`(`span()`을 거쳐)와 `[&]T`(`const_span()`)를 암묵으로
  빌려준다(`sema_func.spanArg`). 반대는 오류다. `[&const]%T` 추론은 `[&]T` 인자에서도 `T`를 묶는다.
- `str.span()`은 `scope [&const]byte`를 돌려준다(`#[unsafe]` 뗌).
- 읽기만 하는 매개변수를 `[&const]`로 바꿨다. Zig 바인딩은 span의 메모리 꼴만 읽으므로 `.cy` 선언만 바꿨다.
  - core: `Slice` · `Array` · `ArrayStore`의 `append` · `+=` · `<<` · `+` · `appended`, `Span.set` · `init`의 원본,
    `Wyhash`, `str(bytes)` · `from_utf8` · `from_utf8_lossy` · `is_utf8` · `index_any*`
  - std: `io.Writer.write`, `File.write`, `net` `send_to` · `Conn.write`, `encoding` encode, `hash`, `compress`,
    `binary.read`, `test.eq_span`
- 구현에 함정이 둘 있었다.
  - `AsSpan[T]` overload 본문의 `self.append(arr.span())`가 자기 자신을 다시 불러 스택이 넘쳤다. `[&]T`가
    `[&const]T`보다 `AsSpan`에 정확히 맞기 때문이다. `.span().const_span()`으로 고쳤다.
  - 변환이 제네릭 `%T` overload보다 밀린다. 그래서 `str(x %T)`가 있는 `str` 생성자는 `[&]byte` · `[&]r32` overload를
    남겼다.
- 깨지는 변경이 있다. `s.span()`을 `[&]byte` 매개변수(쓰기 가능)에 넘기던 코드는 컴파일 오류다. 사용자 `io.Writer`
  구현은 `write(bytes [&const]byte)`로 바꾼다.

## 남은 것

- `ConstSpan`은 `AsSpan[T]`를 구현하지 않는다(`span()`이 쓰기 가능한 `[&]T`를 줘야 함). `AsSpan`만 받는 함수(`os.cmd`,
  `path.join`, `File.write_all` 등)는 `[&const]` overload가 없으면 받지 않는다.
- `str`를 `[&const]byte` 매개변수에 암묵으로 넘기지 않는다(`s.span()`을 쓴다).
- 인덱싱은 원소의 복사다. 여기서 세 가지 제약이 나온다. 이를 풀려면 읽기 전용 borrow 인덱스(`&T`를 주되 쓰기를 막는)가
  필요하다.
  - 복사할 수 없는 원소(`[&const]Array[int]`)는 읽을 길이 없다.
  - borrow 원소(`[&const][&]int`)의 `@index`는 `scope`가 없어 오류다.
  - `c[0].bump()`(`&` 메서드)와 `c[0][1] = 9`(원소가 `[3]int`)는 임시 복사본에 적용되고 원본은 그대로다.
- 암묵 변환은 인자 자리에서만 된다. `var c [&const]int = xs.span()`, 반환, 필드 초기화는 `.const_span()`을 쓴다.
  `?[&const]T` 매개변수는 slice를 받지 않는다.
- 사용자가 `f([&]int)`와 `f([&const]int)`를 둘 다 두면 `f(xs)`(slice)는 모호하다.
- `ptr()`는 원시 포인터라 쓰면 리터럴이 바뀐다(`s.ptr`도 같다). 미정의 동작으로 문서에 적었다.

## 리뷰 반영 (Fable)

- `[&const]T` 리터럴을 지역 변수에 담으면 임시 벡터가 문장 끝에 죽어 댕글링이었다. `semaInitLitTarget`의 lifetime 연장이
  `Span`에만 있었다. `isSpanLike`로 넓혔다.
- HEAD에서 되던 호출을 다시 되게 했다: `Span.starts_with` · `ends_with`(`target [&const]T`), `[&]T`와 `[&const]T`의
  `==`(양쪽 overload), `io.index_newline`, `File.write_all(s.span())`(`[&const]byte` overload), `csv.format_row` ·
  `encode`.
- `cy` 모듈의 AST 사본 `SpanType`에 `is_const`를 더했다.
- 기존 결함도 드러났다(HEAD도 같다).
  - 원소에 임시가 든 span 리터럴 `[&]str{'a' + str(1)}`을 지역 변수에 담으면 'Expected next IR local to be 1, got 2.'
    컴파일 오류가 난다.
  - `H{c: {11, 22, 33}}`(`c [&]int` 필드)는 댕글링이다.
  - `[&][&]int`의 `inner := c[0]` 뒤에 소유자를 재대입하는 경우.

