# 룬 분류 · `str(runes)` · `split()` (2026-12-03)

상태: 구현됨, 사용자 결정(2026-12-03, 셋 다 권장안: "r32 메서드, Go식", "인자 없는 split()", "str(runes) 추가").

## 계기

karan Text 범주(회문, 낱말 세기, 문자열 뒤집기)의 초안에서 드러났다.

- 룬이 글자인지 숫자인지 유니코드로 물을 수 없었다. `str.is_ascii_alpha` · `is_ascii_digit`뿐이라 `Été` · `세계`가 글자가 아니었다.
- 공백 여러 개로 나누는 방법이 없었다. `split(sep)`는 구분자 하나라 `'a  b\tc'`에서 빈 문자열이 나온다.
- 룬을 모아 문자열로 만들 때 룬마다 `out += str.init_rune(int(r))`였다.

## 비교

- Go: `unicode.IsLetter` · `IsDigit` · `IsNumber` · `IsSpace` · `IsUpper` · `IsLower` · `IsPunct`(일반 범주 기준),
  `unicode.ToUpper(r)`(단순 매핑), `strings.Fields(s)`, `string([]rune)`.
- Rust: `char::is_alphabetic`(Alphabetic 속성) · `is_numeric` · `is_whitespace` · `is_uppercase` · `is_lowercase`,
  `to_uppercase()`는 반복자(전체 매핑), `split_whitespace()`, `iter.collect::<String>()`.
- Python: `str.isalpha` · `isdigit` · `isnumeric` · `isspace` · `isupper`(문자열 단위), `s.split()`, `''.join(chars)`.
- Nim: `unicode.isAlpha(Rune)` · `isWhiteSpace` · `isUpper` · `toUpper(Rune)`, `strutils.splitWhitespace`, `$seq[Rune]`.
- Zig: std에 유니코드 분류가 없다(`std.ascii`만). 공백 나누기는 `std.mem.tokenizeAny`.

## 결정

1. `r32`의 메서드, 이름은 Go를 따른다: `is_letter`(L), `is_digit`(Nd), `is_number`(N), `is_space`(White_Space),
   `is_upper`(Lu), `is_lower`(Ll), `is_punct`(P). 일반 범주라 `regex`의 `\p{L}` 등과 같은 표(Unicode 18.0)를 쓴다.
   `#[cond=Bits == 32]`라 `byte`에는 없다(`byte`는 `str.is_ascii_*`).
2. `r.upper()` · `r.lower()`는 룬 하나를 룬 하나로(UnicodeData의 단순 매핑, Go `unicode.ToUpper`). `ß`는 그대로다.
   문자열 전체 매핑(`ß` → `SS`, 끝 시그마)은 `str.upper` · `lower`.
3. `str(runes)`: `[]r32` · `[&]r32`를 UTF-8로. 룬이 아닌 값(서로게이트, `0x10FFFF` 너머)은 'Invalid rune: N' panic.
4. 인자 없는 `s.split()`: White_Space의 연속에서 나누고 빈 문자열을 버린다(Python `s.split()`, Go `strings.Fields`).
   공백뿐이면 빈 슬라이스. ASCII 바이트는 바로 판정하고 그 밖은 `is_space`.

## 하지 않은 것

- 자소 클러스터 분할(UAX #29): `e` + U+0301은 룬 둘이라 뒤집으면 표시가 어긋난다. 매뉴얼에 적었다.
- Rust식 속성(`Alphabetic` · `Uppercase`)과 `is_alphanumeric`, 룬의 전체 매핑, 문자열 단위 `is_*`.
- `s.reversed()`: `str(rs)` 뒤 `rs.reverse()`로 쓴다.
- `split(sep)`의 끝 빈 문자열(`'a,'.split(',')`가 `{'a'}`, Python은 `['a', '']`)은 이번에 보지 않았다.

## 구현

`src/builtins/core.cy` `Raw[]`의 `is_*` · `upper` · `lower`, `str :: rune_in` · `rune_case` · `init_runes`, `(&str) split()`.
`src/builtins/string.zig` `runeIn`(`regex_unicode.zig`의 표, `rune_tables`) · `runeCase`(`unicode_case.zig`) · `initRunes`.
테스트 `core/rune_class.cy`.
