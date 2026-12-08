# 읽기 전용 span `[&const]T` (2026-12-08)

findings N-3(`binary` 리뷰): `str.span()`이 쓰기 가능한 `Span[byte]`를 돌려줘 `fn w(d [&]byte): d[0] = 'J'`가 문자열
리터럴을 바꿨다(다음 `print('hello')`가 `Jello`, Map 키도 깨짐). core에는 `#[unsafe]`와 'TODO: readonly Span' 주석, 빈
`type ConstSpan[T Const]` 자리가 있었다.

## 결정 (사용자: "[&const]T 타입", 권장안)

Cyber의 공유 빌림(`&T`, `[&]T`)은 "해제를 막는 빌림"이라 관리되지 않는 원소는 쓸 수 있다(Zig `[]u8`과 같다). 그래서
읽기 전용은 별도 표시가 필요하다.

| 언어 | 읽기 전용 | 쓰기 가능 |
| --- | --- | --- |
| Rust | `&[u8]` | `&mut [u8]` |
| Zig | `[]const u8` | `[]u8` |
| Nim | `openArray[T]` | `var openArray[T]` |
| Python | `bytes` · `memoryview(readonly)` | `bytearray` |

- 고른 꼴: Zig처럼 타입에 const를 붙인 `[&const]T`, 내부 이름 `ConstSpan[T]`(upstream 자리를 채움, `T Any`).
- 버린 안: `[&]T`를 읽기 전용으로 하고 `[&&]T`를 더하기(`&T`가 쓰기를 허용하는 지금 규칙과 어긋나고 sort · reverse ·
  decode 버퍼 등 쓰는 곳을 모두 바꿔야 함), str 전용 뷰(다른 읽기 전용 요구에 다시 풀어야 함).

## 동작

- 파서: `[&const]T`는 `span_type` 노드의 `is_const`. sema · cte가 `ConstSpan[T]`로 푼다. 이름 출력 `[&const]T`.
- 필드 `-base &T` · `-length int`는 비공개(core만). 메서드: `@index`(복사, `@index_addr` 없음 → 원소 쓰기는 'Can not write
  an element of `[&const]int`, a read only span. ...'), `@slice` 셋, `len`, `iterator` · `next`, `==`, `contains`, `index`,
  `join`, `max` · `min` · `*_by_key`(복사 가능 T), `starts_with` · `ends_with`, `to_slice`, `as_bytes`, `const_span`,
  `ptr()`(C에 넘길 원시 포인터, 쓰면 미정의), `@init_sequence`(리터럴 `{1, 2}`).
- 변환: `[&const]T` 매개변수에 `[]T` · `Array[T]` · `[N]T`(`span()`을 거쳐) · `[&]T`(`const_span()`)를 암묵으로 빌려준다
  (`sema_func.spanArg`). 반대는 오류. `[&const]%T` 추론은 `[&]T` 인자에서도 `T`를 묶는다.
- `str.span()` → `scope [&const]byte`(`#[unsafe]` 뗌).
- 읽기만 하는 매개변수를 `[&const]`로: core `Slice` · `Array` · `ArrayStore`의 `append` · `+=` · `<<` · `+` · `appended`,
  `Span.set` · `init`의 원본, `Wyhash`, `str(bytes)` · `from_utf8` · `from_utf8_lossy` · `is_utf8` · `index_any*`, std
  `io.Writer.write`, `File.write`, `net` `send_to` · `Conn.write`, `encoding` encode, `hash`, `compress`, `binary.read`,
  `test.eq_span`. Zig 바인딩은 span의 메모리 꼴만 읽어 `.cy` 선언만 바꿨다.
- 함정: `AsSpan[T]` overload 본문의 `self.append(arr.span())`는 `[&]T`가 `[&const]T`보다 `AsSpan`에 정확히 맞아 자기
  자신을 다시 불렀다(스택 넘침). `.span().const_span()`으로 고쳤다. 변환이 제네릭 `%T` overload보다 밀리므로
  `str(x %T)`가 있는 `str` 생성자는 `[&]byte` · `[&]r32` overload를 남겼다.
- 깨지는 변경: `s.span()`을 `[&]byte` 매개변수(쓰기 가능)에 넘기던 코드는 컴파일 오류. 사용자 `io.Writer` 구현은
  `write(bytes [&const]byte)`로 바꾼다.

## 남은 것

- `ConstSpan`은 `AsSpan[T]`를 구현하지 않는다(`span()`이 쓰기 가능한 `[&]T`를 줘야 함). `AsSpan`만 받는 함수(`os.cmd`,
  `path.join`, `File.write_all` 등)는 `[&const]` overload가 없으면 받지 않는다.
- `str`를 `[&const]byte` 매개변수에 암묵으로 넘기지 않는다(`s.span()`을 쓴다).
- 인덱싱은 원소의 복사라, 복사할 수 없는 원소(`[&const]Array[int]`)는 읽을 길이 없고 빌림 원소(`[&const][&]int`)의 `@index`는
  `scope`가 없어 오류다. `c[0].bump()`(`&` 메서드)와 `c[0][1] = 9`(원소가 `[3]int`)는 임시 복사본에 적용되고 원본은 그대로다.
  읽기 전용 빌림 인덱스(`&T`를 주되 쓰기를 막는)가 필요하다.
- 암묵 변환은 인자 자리에서만: `var c [&const]int = xs.span()` · 반환 · 필드 초기화는 `.const_span()`을 쓴다.
  `?[&const]T` 매개변수는 슬라이스를 받지 않는다.
- 사용자가 `f([&]int)`와 `f([&const]int)`를 둘 다 두면 `f(xs)`(슬라이스)는 모호하다.
- `ptr()`는 원시 포인터라 쓰면 리터럴이 바뀐다(`s.ptr`도 같다). 미정의 동작으로 문서에 적었다.

## 리뷰 반영 (Fable)

- `[&const]T` 리터럴을 지역에 담으면 임시 벡터가 문장 끝에 죽어 댕글링이었다(`semaInitLitTarget`의 수명 연장이 `Span`에만).
  `isSpanLike`로 넓혔다.
- HEAD에서 되던 호출: `Span.starts_with` · `ends_with`(`target [&const]T`), `[&]T`와 `[&const]T`의 `==`(양쪽 overload),
  `io.index_newline`, `File.write_all(s.span())`(`[&const]byte` overload), `csv.format_row` · `encode`.
- `cy` 모듈의 AST 사본 `SpanType`에 `is_const`.
- 기존 결함(HEAD도): 원소에 임시가 든 span 리터럴 `[&]str{'a' + str(1)}`을 지역에 담으면 'Expected next IR local to be 1,
  got 2.' 컴파일 오류, `H{c={11, 22, 33}}`(`c [&]int` 필드)는 댕글링, `[&][&]int`의 `inner := c[0]` 뒤 소유자 재대입.

