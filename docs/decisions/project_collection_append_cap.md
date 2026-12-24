# `Array` `+=` · `Slice` `<<`, `Slice.ensure_cap`, `Span.to_slice` (2026-11-29)

상태: 구현됨, 사용자 확인(2026-11-29). 예제 `sieve.cy` · `sorting.cy`에서 드러났다.

## 계기

- 덧붙이기 연산자가 타입마다 달랐다. `Slice`는 `xs += v`만, `Array`는 `xs << v`만 받았다. upstream이 `Slice`의
  덧붙이기를 `<<`에서 `+`로 바꾸면서(`ecb7df2c`, `project_slice_append_aliasing.md`) `Array`는 그대로 남았기 때문이다.
  예제를 두 타입 사이에서 옮기면 'Can not find the symbol `<<` for `[]int`.'가 난다.
- `Slice`에 덧붙이기 전에 자리를 잡아 둘 공개 메서드가 없었다. `Array`에는 `ensure_cap(new_cap)`이 공개로 있지만
  매뉴얼에 없었고, `Slice`에는 내부용 `reserve_own`만 있었다.
- 고정 크기 배열이나 span을 늘릴 수 있는 `Slice`로 바꾸는 말이 없었다. `sorting.cy`는 `[]str{} + Words[..]`처럼 빈
  slice에 더해서 만들었다.

## 비교

- 덧붙이기: Rust `v.push(x)` · `v.extend(..)`, Python `xs.append(x)` · `xs += ys`, Zig `list.append(x)`. C++ `<<`는
  스트림에 쓴다. Cyber는 `append` 메서드에 연산자 별칭을 둔다.
- 자리 잡기: Rust `Vec::reserve(additional)`(더할 개수) · `Vec::with_capacity(n)`, Zig `ensureTotalCapacity(n)`(전체) ·
  `ensureUnusedCapacity(n)`(더할 개수). Python에는 없다.
- span을 목록으로: Rust `slice.to_vec()`, Zig `allocator.dupe(T, s)`, Python `list(x)`, Go `slices.Clone(s)`.

## 결정

1. 두 타입 모두 `+=`와 `<<`를 받는다. `Array`에 `+=`(값 · span · `AsSpan`, `NoCopy` 원소는 값만), `Slice`에 `<<`를
   더했다. 어느 쪽도 지우지 않는다. 1.0 전이라 지울 수는 있지만 기존 코드와 문서가 둘 다 쓴다. 둘 다 `append`의 별칭이고
   제자리에서 바꾼다. `Slice`의 `+`는 그대로 새 slice를 만든다.
2. 이름은 `reserve`가 아니라 `ensure_cap`이다. `Array.ensure_cap(new_cap)`이 이미 공개라 같은 이름과 같은 뜻으로
   `Slice`에 더하고, 둘 다 매뉴얼에 적었다. 인자는 Zig의 `ensureTotalCapacity`처럼 전체 길이다. `reserve`를 따로 두면
   같은 일에 이름이 둘이 되고, Rust의 `reserve`는 더할 개수를 받으므로 뜻까지 갈린다. 버퍼를 나눠 가진 `Slice`나 부분
   slice는 혼자 가진 복사본을 얻는다. 덧붙이기가 어차피 할 일을 앞당기는 것이다.
3. `Span.to_slice()`를 더했다(Rust `to_vec`). `Words[..].to_slice()`, `arr[1..].to_slice()`처럼 쓴다.
   `[]str(Words[..])`처럼 생성자 호출로 쓰는 안(Python `list(x)`)은 고르지 않았다. `[]int(n, 0)`(길이 · 값)과 인자
   모양으로만 갈려 읽기 어렵기 때문이다. 메서드는 `.`으로 찾아지며 이어 쓸 수 있다. 이 메서드는 `Slice`가 원소를
   복사하므로 복사할 수 있는 원소에만 있다.

## 구현

`src/builtins/core.cy`: `Array` `+=` 세 overload, `Slice` `<<` 세 overload, `Slice.ensure_cap`(`reserve_own`),
`Span.to_slice`. 테스트는 `src/test/core/append_aliases.cy`다. 쓰는 곳은 `examples/sieve.cy`(소수 개수의 위 한계로
`ensure_cap`)와 `examples/sorting.cy`(`merge_sort`의 `merged.ensure_cap(xs.len())`, `Words[..].to_slice()`)다.
