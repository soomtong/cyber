# 정수의 진법 파싱과 음수의 진법 `fmt` (2026-11-28)

상태: 구현됨. Binary to Decimal and Back Converter 예제(`examples/binary.cy`)가 계기다. 사용자 요청은 "다음 예제 진행해
(Binary to Decimal and Back Converter)"였고, 예제가 드러낸 빈틈은 spec · std에서 고친다는 이전 지시를 따랐다.

빈틈 둘:

- `int.parse(s)`는 10진수만 읽었다. 2진수 문자열을 정수로 바꿀 방법이 없어 예제가 자릿수 루프를 손으로 써야 했다.
- `(-5).fmt(.bin)`은 64비트 2의 보수(`111...1011`)를 찍었다. 그 문자열은 어떤 파싱으로도 `-5`로 돌아오지 않는다(넘침).
  `i8(-5).fmt(.bin)`도 `int`로 넓힌 64자리가 나왔다. 2의 보수를 찍는 `ufmt`가 따로 있어 둘의 뜻이 겹쳤다.

## 비교

- Rust: `i64::from_str_radix(s, 2)`. 부호는 허용하고 접두사 · `_`는 없다. `format!("{:b}", -5i64)`는 2의 보수(타입
  너비)이고 `{:#b}`가 `0b`를 붙인다.
- Zig 0.17.1: `std.fmt.parseInt(i64, s, 2)`. 부호와 `_`를 허용하고, 접두사는 base 0일 때만 받는다. `{b}`로 음수를 찍으면
  `-101`이다.
- Go: `strconv.ParseInt(s, 2, 64)`. 접두사 · `_`는 base 0일 때만 받는다. `strconv.FormatInt(-5, 2)`는 `-101`이다.
- Python: `int(s, 2)`. 같은 진법의 접두사(`0b`)와 `_`를 허용한다. `format(-5, 'b')`는 `-101`, `bin(-5)`는 `-0b101`이다.
- Nim: `parseBinInt` · `fromBin`. `toBin(x, len)`은 비트 모양을 찍는다.

## 결정

1. `fn Int[] :: parse(s str, format NumberFormat) -> !Self`를 더한다. 기존 `parse(s)`는 `parse(s, .dec)`다. 진법은 정수
   기수 인자 대신 `fmt`가 이미 쓰는 `NumberFormat`으로 받는다. 쓸 수 있는 진법이 넷뿐이고 `fmt`와 짝이 맞기 때문이다.
   모든 `Int[N]`에 붙는다.
2. `fmt(format)`이 찍는 것을 그대로 읽는 것이 기준이다. 부호(`-` · `+`) 한 글자를 받고, 16진수는 대 · 소문자를 모두
   받는다. 접두사(`0b` · `0o` · `0x`)와 `_`는 받지 않는다(Rust · Go · Zig의 기수 지정 꼴과 같다, 기존 10진 `parse`도
   `_`를 받지 않는다).
3. 오류는 기존과 같은 `error.InvalidCharacter` · `error.Overflow`다. 모든 자릿수를 먼저 검사하므로 나쁜 글자는 넘침보다
   앞선다.
4. `.ch`는 진법이 아니라 panic이다('`.ch` is not a base to parse digits in.'). 오류 값이 아니라 panic인 것은 입력이
   아니라 프로그램의 잘못이라서다(`fmt`의 잘못된 `sep` · `width`와 같다).
5. 깨지는 변경: 정수의 `fmt(.bin/.oct/.hex)`는 음수를 `-`와 크기의 자릿수로 찍는다(Python · Zig · Go). 그래서 `parse`와
   왕복하고 `i8` 등 좁은 타입도 같은 글꼴이다. 비트 모양은 `ufmt`(접두사가 붙는다)가 맡는다. 저장소에서 음수에 진법
   `fmt`를 쓰는 곳은 없었다(`json` · `toon`의 `cp.fmt(.hex)`는 코드 포인트라 음수가 아니다).

## 하지 않은 것

- 접두사로 진법을 알아내는 꼴(Zig · Go의 base 0, Python의 `int(s, 0)`). 필요하면 `NumberFormat`과 다른 인자로 넣는다.
- `Raw[N]`(`byte`, `r64`)의 `parse`. 쓰는 곳이 나오면 같은 꼴로 넣는다.
- `Raw.fmt(.bin)`은 `0b`를 붙이고 `Int.fmt(.bin)`은 붙이지 않는다. 이 차이는 그대로 둔다.
