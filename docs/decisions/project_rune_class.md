# 룬 분류 · `str(runes)` · `split()` (2026-12-03)

상태: 구현됨, 사용자 결정(2026-12-03, 셋 다 권장안: "r32 메서드, Go식", "인자 없는 split()", "str(runes) 추가").

## 계기

karan Text 범주(회문, 낱말 세기, 문자열 뒤집기)의 초안에서 드러났다.

- 룬이 글자인지 숫자인지 유니코드로 물을 수 없었다. `str.is_ascii_alpha` · `is_ascii_digit`뿐이라 `Été` · `세계`가
  글자가 아니었다.
- 공백 여러 개로 나누는 방법이 없었다. `split(sep)`는 구분자 하나라 `'a  b\tc'`에서 빈 문자열이 나온다.
- 룬을 모아 문자열로 만들 때는 룬마다 `out += str.init_rune(int(r))`를 해야 했다.

## 비교

- Go: `unicode.IsLetter` · `IsDigit` · `IsNumber` · `IsSpace` · `IsUpper` · `IsLower` · `IsPunct`(일반 범주 기준),
  `unicode.ToUpper(r)`(단순 매핑), `strings.Fields(s)`, `string([]rune)`.
- Rust: `char::is_alphabetic`(Alphabetic 속성) · `is_numeric` · `is_whitespace` · `is_uppercase` · `is_lowercase`,
  `to_uppercase()`는 반복자(전체 매핑), `split_whitespace()`, `iter.collect::<String>()`.
- Python: `str.isalpha` · `isdigit` · `isnumeric` · `isspace` · `isupper`(문자열 단위), `s.split()`, `''.join(chars)`.
- Nim: `unicode.isAlpha(Rune)` · `isWhiteSpace` · `isUpper` · `toUpper(Rune)`, `strutils.splitWhitespace`, `$seq[Rune]`.
- Zig: std에 유니코드 분류가 없다(`std.ascii`만). 공백 나누기는 `std.mem.tokenizeAny`.

## 결정

1. 분류는 `r32`의 메서드로 두고, 이름은 Go를 따른다: `is_letter`(L), `is_digit`(Nd), `is_number`(N),
   `is_space`(White_Space), `is_upper`(Lu), `is_lower`(Ll), `is_punct`(P). 일반 범주라 `regex`의 `\p{L}` 등과 같은
   표(Unicode 18.0)를 쓴다. `#[cond=Bits == 32]`라 `byte`에는 없다(`byte`는 `str.is_ascii_*`).
2. `r.upper()` · `r.lower()`는 룬 하나를 룬 하나로 바꾼다(UnicodeData의 단순 매핑, Go `unicode.ToUpper`). `ß`는
   그대로다. 문자열 전체 매핑(`ß` → `SS`, 끝 시그마)은 `str.upper` · `lower`가 맡는다.
3. `str(runes)`는 `[]r32` · `[&]r32`를 UTF-8로 바꾼다. 룬이 아닌 값(서로게이트, `0x10FFFF` 너머)은 'Invalid rune N.'
   panic이다.
4. 인자 없는 `s.split()`은 White_Space의 연속에서 나누고 빈 문자열을 버린다(Python `s.split()`, Go `strings.Fields`).
   공백뿐이면 빈 slice를 준다. ASCII 바이트는 바로 판정하고 그 밖은 `is_space`로 판정한다.

## 하지 않은 것

- 자소 클러스터 분할(UAX #29). `e` + U+0301은 룬 둘이라 뒤집으면 표시가 어긋난다. 매뉴얼에 적었다.
- Rust식 속성(`Alphabetic` · `Uppercase`)과 `is_alphanumeric`, 룬의 전체 매핑, 문자열 단위 `is_*`.
- `s.reversed()`. `str(rs)` 뒤 `rs.reverse()`로 쓴다.
- `split(sep)`의 끝 빈 문자열은 이번에 보지 않았다(`'a,'.split(',')`가 `{'a'}`, Python은 `['a', '']`).

## 구현

`src/builtins/core.cy` `Raw[]`의 `is_*` · `upper` · `lower`, `str :: rune_in` · `rune_case` · `init_runes`,
`(&str) split()`. `src/builtins/string.zig` `runeIn`(`regex_unicode.zig`의 표, `rune_tables`) ·
`runeCase`(`unicode_case.zig`) · `initRunes`. 테스트 `core/rune_class.cy`.

## 후속: `str(r)` · `is_rune` · `len_utf8` · `\u{H..}` (2026-12-03)

사용자 결정(2026-12-03, 권장안: "룬을 출력", "len_utf8 추가", "\u{} 추가"). Text 예제 초안의 마찰에서 나왔다.

- `str(r32)`(그래서 `print`와 보간)는 룬의 글자다. 전에는 `0x1f436`이었다. `byte`가 이미 룬의 글자를 내므로(Go의
  `string(rune(b))`) 같은 규칙이다. 숫자는 `r.fmt()`(`0x1f436`) · `int(r)`로 얻는다. 룬이 아닌 값은 U+FFFD로 쓴다(Go
  `string(rune)`과 같다). `str(runes)`는 그대로 panic한다. 문자열 하나를 만드는 변환에서 잘못된 룬은 버그에 가깝기
  때문이다.
- `r.is_rune()`은 서로게이트와 `0x10FFFF` 너머가 아니면 참이다(Go `utf8.ValidRune`, Rust `char::from_u32`).
- `r.len_utf8()`은 UTF-8 바이트 수 1..4, 룬이 아니면 U+FFFD의 3(Go `utf8.RuneLen`은 -1, Rust `char::len_utf8`)을 준다.
  문자열을 만들지 않고 바이트 오프셋을 움직일 수 있어, 예제의 `str.init_rune(r).len()`을 대신한다.
- `\u{H..}` 이스케이프는 16진 1..6자리의 룬을 UTF-8로 쓴다(Rust `\u{1F600}`, Zig `\u{1F600}`). Go · Python의 `\u`+4자리
  · `\U`+8자리 대신 하나로 둔다. 서로게이트와 `10FFFF` 너머는 컴파일 오류다. `byte` 룬 리터럴에서 `FF`를 넘으면 `'😀'`과
  같은 타입 오류다.

구현: `core.cy` `str :: @init(x %T)`의 `r32` 분기, `Raw[]`의 `is_rune` · `len_utf8`; `src/sema_lit.zig`의
`CharAdvance.write` · `unescapeSeq`의 `'u'` · `reportEscapeError`. 테스트 `core/rune_class.cy`,
`core/escape_sequences.cy`, `syntax/string_escape_rune_error.cy` · `string_escape_rune_range_error.cy` ·
`string_escape_rune_byte_error.cy`.
