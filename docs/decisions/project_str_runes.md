# `str.runes()`: 문자열을 rune 단위로 돌기 (2026-11-28)

상태: 구현됨. 사용자 결정(2026-11-28): 권고 "`runes()` → `r32`"를 골랐다.

## 계기

`for s |c|`는 바이트를 준다. 두 예제가 잘못된 글자를 오류 문구에 보이려다 여러 바이트 글자의 첫 바이트만 얻어(`é` → `Ã`)
`s.rune_str_at(i)`로 피했다. Credit Card Validator(`examples/card_check.cy`)와 Number
Names(`examples/number_names.cy`)다. `project_str_byte.md` "남은 것"에 적어 둔 일이다.

## 비교

- Go: `for i, r := range s`가 rune과 바이트 위치를 준다. 잘못된 바이트는 `utf8.RuneError`(U+FFFD)이고 1바이트 나아간다.
- Rust: `s.chars()`가 `char`(코드포인트)를, `char_indices()`가 위치와 함께 준다. `&str`은 늘 올바른 UTF-8이라 잘못된
  경우가 없고, `String::from_utf8_lossy`가 U+FFFD로 바꾼다.
- Zig 0.17: `std.unicode.Utf8View.init(s)`로 검사한 뒤 `iterator().nextCodepoint()`가 `u21`을 준다.
- Nim: `unicode.runes(s)`가 `Rune`을, `utf8(s)`가 글자마다 `string`을 준다.
- Python: `for c in s`가 한 글자 `str`을 준다(코드포인트는 `ord(c)`).

## 결정

1. `fn (&str) runes() -> StrRunes`를 둔다. 원소는 `r32`다(Go · Rust · Zig · Nim). `rune_at` · `seek`의 `r32`와 같다.
2. 잘못된 UTF-8은 Go를 따른다. 올바른 시퀀스를 시작하지 않는 바이트(떨어진 continuation, 잘린 시퀀스, overlong,
   서로게이트, 0x10FFFF 너머)마다 U+FFFD 하나를 내고 그 다음 바이트에서 이어 간다. `str(bytes)`는 검사하지 않으므로 이
   경우가 생긴다.
3. `for s.runes() |i, r|`의 `i`는 `for`가 세는 번호(몇 번째 rune인지)다. 바이트 위치가 필요하면 `str.seek_pos(n)`을
   쓴다.
4. `StrRunes`는 `next()`로 직접 꺼낼 수도 있다(마지막 뒤에는 계속 `none`, `GeneratorTake`와 같다).
5. 글자로 찍기 위해 `str.init_rune(r r32)` 오버로드를 더했다(전에는 `int`만). `r32`의 `str(r)` · `print(r)`는 그대로
   16진수다. `r32`가 비트 값으로도 쓰이기 때문이다(`project_str_byte.md`). 전용 `Rune` 타입은 두지 않았다.
6. 숫자 비교는 글자 리터럴로 된다(`r >= '0' and r <= '9'`, `int(r - '0')`).

## 함께 고친 것

- `byte(r)`: `Raw[] :: @init`이 다른 raw 폭을 받지 않았다('Unsupported: r32'). 이제 넓히면 zero-extend하고, 좁히는 것은
  값이 맞을 때만 된다. 맞지 않으면 'The conversion to `byte` would lose data.' panic이고, 정수에서 오는 경우와 같다.
- core.cy의 `utf8_decode`가 `byte`인 채로 시프트해 3 · 4바이트 rune이 틀렸다(`🐶`이 0xFFFD로 나옴). 이제 각 바이트를
  `r32`로 넓힌 뒤 시프트한다. VM의 `rune_at` · `index_rune` · `index_any_rune`은 `#[bind]`라 네이티브가 돌아 드러나지
  않았다.

## 구현

- `src/builtins/core.cy`: `str.runes`, `StrRunes`, `str_next_rune`, `str.init_rune(r32)`, `Raw[] :: @init`의 `.raw`
  분기, `utf8_decode`.
- 테스트: `src/test/core/strings.cy`의 `runes()` 절, `byte.cy`의 raw 폭 변환, `raw_from_wider_raw_panic.cy`.
- 예제 `card_check.cy` · `number_names.cy`가 `for t.runes() |r|`로 돈다. 매뉴얼은 "String indexing."과 raw 정수 절에
  적었다.
