# `Array` `+=` · `Slice` `<<`, `Slice.ensure_cap`, `Span.to_slice` (2026-11-29)

상태: 구현됨, 사용자 확인(2026-11-29). 예제 `sieve.cy` · `sorting.cy`에서 드러났다.

## 계기

- 덧붙이기 연산자가 타입마다 달랐다. `Slice`는 `xs += v`만, `Array`는 `xs << v`만 받았다. upstream이 `Slice`의 덧붙이기를
  `<<`에서 `+`로 바꾸면서(`ecb7df2c`, `project_slice_append_aliasing.md`) `Array`는 그대로 남았다. 예제를 두 타입 사이에서 옮기면
  'Can not find the symbol `<<` for `[]int`.'가 난다.
- `Slice`에 덧붙이기 전에 자리를 잡아 둘 공개 메서드가 없었다. `Array`에는 `ensure_cap(new_cap)`이 공개로 있지만 매뉴얼에 없었고,
  `Slice`에는 내부용 `reserve_own`만 있었다.
- 고정 크기 배열이나 span을 늘릴 수 있는 `Slice`로 바꾸는 말이 없었다. `sorting.cy`는 `[]str{} + Words[..]`로 빈 슬라이스에
  더해서 만들었다.

## 비교

- 덧붙이기: Rust `v.push(x)` · `v.extend(..)`, Python `xs.append(x)` · `xs += ys`, Zig `list.append(x)`. C++ `<<`는 스트림.
  Cyber는 `append` 메서드에 연산자 별칭을 둔다.
- 자리 잡기: Rust `Vec::reserve(additional)`(더할 개수) · `Vec::with_capacity(n)`, Zig `ensureTotalCapacity(n)`(전체) ·
  `ensureUnusedCapacity(n)`(더할 개수), Python은 없다.
- span을 목록으로: Rust `slice.to_vec()`, Zig `allocator.dupe(T, s)`, Python `list(x)`, Go `slices.Clone(s)`.

## 결정

1. 두 타입 모두 `+=`와 `<<`를 받는다. `Array`에 `+=`(값 · span · `AsSpan`, `NoCopy` 원소는 값만), `Slice`에 `<<`를 더했다.
   어느 쪽도 지우지 않는다(1.0 전이라 지울 수는 있지만 기존 코드 · 문서가 둘 다 쓴다). 둘 다 `append`의 별칭이고 제자리에서
   바꾼다. `Slice`의 `+`는 그대로 새 슬라이스를 만든다.
2. 이름은 `reserve`가 아니라 `ensure_cap`이다. `Array.ensure_cap(new_cap)`이 이미 공개라 같은 이름 · 같은 뜻(Zig의
   `ensureTotalCapacity`처럼 전체 길이)을 `Slice`에 더하고 둘 다 매뉴얼에 적었다. `reserve`를 따로 두면 같은 일에 이름이
   둘이고, Rust의 `reserve`는 더할 개수라 뜻까지 갈린다. 버퍼를 나눠 가진 `Slice`나 부분 슬라이스는 혼자 가진 복사본을 얻는다
   (덧붙이기가 어차피 할 일을 앞당긴다).
3. `Span.to_slice()`를 더했다(Rust `to_vec`). `Words[..].to_slice()`, `arr[1..].to_slice()`. `[]str(Words[..])`처럼
   생성자 호출로 쓰는 안(Python `list(x)`)은 `[]int(n, 0)`(길이 · 값)과 인자 모양으로만 갈려 읽기 어렵고, 메서드는 `.`으로
   찾아지며 이어 쓸 수 있다. 복사할 수 있는 원소에만 있다(`Slice`는 원소를 복사한다).

## 구현

`src/builtins/core.cy`: `Array` `+=` 세 overload, `Slice` `<<` 세 overload, `Slice.ensure_cap`(`reserve_own`), `Span.to_slice`.
테스트 `src/test/core/append_aliases.cy`. 쓰는 곳: `examples/sieve.cy`(소수 개수의 위 한계로 `ensure_cap`),
`examples/sorting.cy`(`merge_sort`의 `merged.ensure_cap(xs.len())`, `Words[..].to_slice()`).
