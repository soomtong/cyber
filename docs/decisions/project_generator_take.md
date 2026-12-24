# 제너레이터의 `take` (2026-11-27)

상태: 구현됨. 사용자 결정(2026-11-27)이다. `map` · `filter` · `take` · `reduce` 가운데 무엇이 값어치가 있느냐는 질문에
다음과 같이 권고했고, 사용자가 "ok agree let's go"로 받았다.

- `take`만 넣는다.
- `map` · `filter`는 클로저 캡처 규칙과 함께 다시 본다.
- `reduce`는 넣지 않는다.

계기는 Next Prime Number 예제(`examples/next_prime.cy`)다. 끝없는 generator의 앞 N개를 꺼내려고 `gen := primes()` 뒤에
`for 0..count: print(gen.next().?)`로 썼다.

## 비교

- Rust: `Iterator::take(self, n) -> Take<Self>`. 지연 평가이고 원본을 옮겨 받는다. 원본을 이어 쓰려면
  `by_ref().take(n)`을 쓴다. 원본이 먼저 끝나면 그보다 적게 낸다.
- Python: `itertools.islice(it, n)`. 지연 평가다. 원본 반복자를 함께 전진시켜 뒤에 이어 쓸 수 있다. 음수는
  `ValueError`다.
- Zig 0.17.1: 반복자 어댑터가 없다. `while (it.next()) |x|`에 카운터를 둔다.
- Nim: 표준 라이브러리에 반복자의 지연 `take`가 없다(`sequtils`는 seq를 다룬다). 카운터를 둔 `for`를 쓴다.

## 결정

1. `Generator`에만 둔다: `fn (^Generator[]) take(n int) -> GeneratorTake[FnPtr]`. generator 호출은 `^Generator`를
   돌려주므로 수신자도 `^Generator`다. slice 등 컬렉션에는 두지 않는다(`xs[0..n]`이 있다). 다른 반복자로 넓히는 것은
   쓰는 곳이 생기면 본다.
2. 지연 평가한다. 결과를 돌 때만 generator를 재개한다. 그래서 끝없는 generator에도 쓴다.
3. 결과는 generator를 공유한다(Python `islice` 쪽). 변수에 담긴 generator는 꺼낸 값 뒤에서 이어 간다(Rust의 `by_ref()`가
   따로 필요 없다). 결과만 들고 있던 generator는 결과가 사라질 때 끝난다(`Generator.@deinit`).
4. 원본이 먼저 끝나면 그보다 적게 낸다. 마지막 값 뒤의 `next`는 계속 `none`이고, 원본의 'The generator is already done.'
   panic을 내지 않는다.
5. 음수 `n`은 panic 'Expected a count of 0 or more, found -1.'이다. Python과 같이 오류로 보고, 조용히 0개로 보지 않는다.
6. `GeneratorTake`는 `NoCopy`가 아니다. 복사본은 같은 generator를 공유하고 남은 개수는 따로 센다.

## 하지 않은 것

- `map` · `filter`: 2026-11-25 결정(설계 원칙 3.7 D, `for` 루프로 쓴다)을 그대로 둔다. 그때의 걸림돌은 람다가 `^T` ·
  `&T`만 캡처하는 것이었다. `|x| x > limit`를 쓰려면 먼저 `l := &limit`이 필요했다. 이 걸림돌은 2026-11-27 값 캡처로
  풀려 `|x| x > limit`가 된다(`project_closure_copy_capture.md`). `map` · `filter`를 넣을지는 사용자 결정으로 남았다.
- `reduce`: 누적 변수를 둔 `for`가 더 읽기 쉽다. 필요해지면 `sum` · `min` · `max`처럼 이름 있는 메서드를 본다.

## 구현

- `src/builtins/core.cy`에 `Generator.take`와 `GeneratorTake`(`next` · `iterator` · `next(idx)`)가 있다. `for`는 공유
  borrow로 `next(idx)`를 부르므로 수신자는 `&`다. 남은 개수(`int`)는 관리형이 아니라서 `&`로도 쓸 수 있다.
- 테스트는 `src/test/concurrency/generator_take.cy`와 `generator_take_negative_panic.cy`다. 뒤의 것은 trace에 `core:` 줄
  번호가 있어 `core.cy`의 그 앞부분이 바뀌면 고친다. 매뉴얼은 Generators "Taking the first values."다.
