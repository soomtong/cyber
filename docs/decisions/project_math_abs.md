# `math.abs`가 정수도 받는다 (2026-11-29)

상태: 구현됨. Fast Exponentiation 예제(`examples/fast_pow.cy`, 사용자: "다음 예제 진행해 (Fast Exponentiation)")에서
드러난 빈틈이다.

## 계기

밑 `a`의 절댓값을 큰 수로 바꾸려던 `Big.of(math.abs(a))`가 'Expected argument `int`, found `float`'였다. `math.abs`는
`fn abs(a float) -> float` 하나뿐이라 `math.abs(-3)`은 `3.0`이었고, 정수 절댓값은 표준 어디에도 없었다.

## 비교

- Rust: `i64::abs`(디버그에서 `i64::MIN`은 panic, `checked_abs` · `wrapping_abs` · `unsigned_abs`), `f64::abs`.
- Go: 정수 `abs`가 표준에 없다(`math.Abs`는 `float64`).
- Zig: `@abs`가 정수와 실수를 모두 받고, 정수면 부호 없는 타입을 돌려준다.
- Python: `abs(x)`가 타입을 지킨다.
- Nim: `abs`가 `SomeInteger` · `SomeFloat` 오버로드다.

## 결정

1. `fn abs(x %T) -> T` 하나로 `float` · `f32` · 정수(`int` · `i32` ...)를 받고 인자의 타입을 돌려준다(Python · Nim).
   `math.cos`처럼 제네릭이다. 오버로드 두 개(`float`, 제네릭)로 두면 정수 인자가 암시적 변환으로 `float` 쪽에 먼저 맞아
   정수 쪽이 쓰이지 않는다.
2. `int.min`은 `-int.min`처럼 'Integer overflow.' panic이다(Rust 디버그). 틀린 값을 조용히 넘기지 않는 정수 규칙과 같다.
3. 깨지는 변경이 둘 있다. `math.abs(-3)`이 `3.0`이 아니라 `3`이다. 그리고 함수 템플릿이 되어 `f := math.abs`처럼 값으로
   쓸 수 없다(`|x| math.abs(x)`로 쓴다).
4. `float`은 네이티브 `c_fabs`(`#[bind, extern='fabs']`)라 wasm에서도 FFI 없이 돈다.

## 구현

`src/std/math.cy` `abs`, `src/std/math.zig` `c_fabs`(옛 `abs` 바인딩 대신). 테스트 `src/test/modules/math.cy`,
`math_abs_int_min_panic.cy`.
