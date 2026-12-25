# float의 소수 자릿수 `fmt` (2026-11-27)

상태: 구현됨. Find Cost of Tile 예제(`examples/tile_cost.cy`)가 계기다. 사용자 요청은 "다음 예제 진행해 (Find Cost of
Tile)"였고, 예제가 드러낸 빈틈은 spec · std에서 고친다는 이전 지시를 따랐다.

돈 `187.056`을 `187.06`으로 찍을 방법이 없었다. `float.fmt()`는 가장 짧은 자릿수(`187.056`)만 내고, 정수의
`fmt(format, config)`는 float에 없었다. `math.round(x * 100) / 100`은 `187.06`이 되지만 `10.0`을 `10.0`(`10.00`이
아니라)으로 찍는다.

## 비교

- Rust: `format!("{:.2}", x)`, `{:>8.2}`. 정확한 이진 값을 반올림한다(`2.675`는 `2.67`). 자릿수 구분자는 없다.
- Python: `format(x, ',.2f')`. 정확한 이진 값을 반올림한다(`2.675`는 `2.67`). `,` · `_` 구분자와 너비 · 채움을 지원한다.
- Zig 0.17.1: `std.fmt.float.render(buf, x, .{ .mode = .decimal, .precision = 2 })`, `{d:.2}`. 가장 짧은 자릿수를 0에서
  먼 쪽으로 반올림한다(`2.675`는 `2.68`). 구분자는 없다.
- Nim: `formatFloat(x, ffDecimal, 2)`, `strformat`의 `&"{x:.2f}"`. C의 `snprintf`처럼 이진 값을 반올림한다.

## 결정

1. `fn (Float[]) fmt(config FloatFormatConfig) -> str`을 더한다. `FloatFormatConfig`는 `NumberFormatConfig`의 `pad` ·
   `width` · `sep`에 `places ?int`를 더한 것이다. 정수의 `fmt(.dec, config)`와 같은 꼴이지만 진법 인자는 없다(float는
   10진수만). `places`를 정수 쪽 설정에 넣지 않은 것은 정수에서 뜻이 없어서다.
2. 반올림은 Zig를 따른다. `print`가 보이는 자릿수를 0에서 먼 쪽으로 반올림한다. `2.675`라고 쓰고 `2.675`로 찍히는 값이
   `2.68`이 되는 편이 읽은 대로다. 특히 돈에서 그렇다. `fmt()`의 "가장 짧은 자릿수" 원칙과도 맞는다. Python · C와 다른
   점은 매뉴얼에 적었다.
3. `places`가 없으면 `fmt()`와 같은 자릿수(정수 값의 `.0` 포함)에 구분자 · 너비만 더한다.
4. `sep`은 소수점 앞의 3자리씩만 묶는다(Python과 같다). 너비는 구분자와 부호를 세고, `0` 채움은 부호 뒤에 온다(정수와
   같다).
5. `places`는 0 ~ 100이다. 벗어나면 'Invalid places -1. Expected 0 to 100.' panic이다(정수의 `width` · `pad` 검사와 같은
   자리). 100은 스택 버퍼를 묶는 한도이고, 의미 있는 자릿수(17)보다 넉넉하다.
6. `inf` · `nan`은 이름 그대로 찍는다(구분자는 없고 너비 · 채움만 따른다).
7. `f32`는 자기 가장 짧은 자릿수를 반올림한다(`f64`로 넓히지 않는다).

## 하지 않은 것

- 문자열 보간의 서식 지정(`'%{x:.2}'`): 보간 문법을 넓히는 일이라 따로 본다. 지금은 `'%{x.fmt({places: 2})}'`로 쓴다.
- 지수 꼴(`1.5e10`) 출력. 쓰는 곳이 없다.

## 예제에서 함께 본 것

- slice `const`(`const Fields = []Field{...}`)는 막혀 있었다. 사용자 결정(2026-11-27)으로 고정 배열 `const`에 `str`을
  허용하고, slice `const`에는 전용 오류를 냈다: `project_const_aggregates.md`.

## 유효 숫자 `digits` (2026-11-28)

Unit Converter 예제(`examples/units.cy`)가 계기다(사용자: "다음 예제 진행해 (Unit Converter)"). `5 km`는
`3.1068559611866697 mi`로 찍혔다. `places`로는 `1 mm = 0.000000621371 mi`와 `100 lb = 45.3592 kg`을 한 설정으로 다룰 수
없었다(크기를 모르는 값).

다른 언어와 비교하면 다음과 같다.

- Python: `format(x, '.6g')`(유효 숫자, 큰 · 작은 값은 지수, 끝 0 제거). C `%g`도 같다.
- Rust: 유효 숫자 서식이 없다(`{:e}`의 정밀도).
- Zig: `std.fmt.float.render(.scientific, precision)`(지수 꼴).
- Nim: `formatFloat(x, ffDefault, 6)`(유효 숫자, 필요하면 지수).

결정:

1. `FloatFormatConfig.digits ?int`는 유효 숫자의 최대 개수이고 1 ~ 17이다. 17은 어떤 두 `f64`도 가르는 자릿수다. Zig가
   가장 짧은 자릿수를 반올림하므로 17이면 `fmt()`와 같다. 벗어나면 'Invalid digits 0. Expected 1 to 17.' panic이다.
2. 반올림은 `places`와 같다(보이는 자릿수를 0에서 먼 쪽으로). 구현은 Zig의 scientific 렌더링을 10진 표기로 펼친다.
3. 지수를 쓰지 않는다. `fmt()`가 지수를 쓰지 않는 원칙(`1e21`은 `1000000000000000000000.0`)을 따른다. `%g`와 다른
   점이다.
4. 소수부 끝의 0은 지우고 `.0`까지 남긴다(`37.0`, `1200.0`). "최대 N자리"라는 뜻이고, 자릿수를 맞춰 찍을 때는 `places`를
   쓴다.
5. `places`와 함께 주면 'Give `places` or `digits`, not both.' panic이다. 둘 중 하나를 고르는 규칙을 정하지 않는다.

