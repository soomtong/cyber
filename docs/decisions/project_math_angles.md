# 각도 변환 `deg_to_rad` · `rad_to_deg` (2026-11-28)

상태: 구현됨. Distance Between Two Cities 예제(`examples/distance.cy`)가 계기다(사용자: "다음 예제 진행해 (Distance
Between Two Cities)"). haversine 식에 위도 · 경도를 라디안으로 바꿔 넣어야 했다. 그런데 `math.deg_to_rad`는 `f32`만 받아
`float` 좌표의 자릿수를 잃었고(37.5665°가 `f32`로 7자리), 방위각을 도로 바꿀 `rad_to_deg`가 없었다.

## 비교

- Rust: `f64::to_radians()` · `to_degrees()`. `f32`에도 같은 메서드가 있다.
- Zig: `std.math.degreesToRadians(x)` · `radiansToDegrees(x)`. 부동소수 타입에 제네릭이다.
- Python: `math.radians(x)` · `math.degrees(x)`.
- Nim: `degToRad(x)` · `radToDeg(x)`. 부동소수 타입에 제네릭이다.

## 결정

1. `fn deg_to_rad(deg %T) -> T`와 `fn rad_to_deg(rad %T) -> T`를 둔다. `sin` · `cos`처럼 `float` · `f32`에 제네릭이다.
   이름은 있던 `deg_to_rad`(0.4.14)에 짝을 맞췄다.
2. 계산은 `deg * T(pi / 180)`이다. 상수 곱 하나라 `deg_to_rad(180.0)`이 `pi`와 비트까지 같다. `f32`는 상수를 `f32`로
   바꿔 곱한다.
3. `int` 인자는 `int` 오버로드 `fn deg_to_rad(deg int) -> float` · `fn rad_to_deg(rad int) -> float`가 받아, `float`로
   계산해 `float`를 돌려준다(`deg_to_rad(90)`은 `1.5707963267948966`). 제네릭만 있을 때는 `T`가 `int`가 되어 상수
   `T(pi / 180)`이 정수로 잘렸기 때문이다(`deg_to_rad(90)`이 `0`). 0.5.2에서 더했다(`docs/releases/0.5.2.md`).
4. `float` · `f32`를 넘기던 호출은 그대로 같은 타입을 돌려받는다. `float`를 넘기면 전에는 타입 오류였다.
