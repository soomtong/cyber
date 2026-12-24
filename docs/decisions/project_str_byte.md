# `str(byte)`는 같은 값의 rune (2026-11-28)

상태: 결정 · 구현. 사용자가 "글자로 바꿈"을 골랐다(깨지는 변경, 1.0 전이라 경고 단계 없음).

## 계기

Credit Card Validator 예제(`examples/card_check.cy`)에서 문자열을 돌며 얻은 `byte`를 오류 문구에 넣자 `str(c)`가
`0x78`이었다. `str :: @init`의 `byte` 분기가 `x.fmt(.hex)`였고, `print` · 보간 · slice 표시가 모두 이 분기를 거친다.
매뉴얼의 `print(a[1]) --> 0x62`도 같았다.

## 다른 언어

- Go: `string(b)`(`byte`)는 `string(rune(b))`다. 그래서 0x80 이상은 U+0080 ~ U+00FF의 두 바이트 UTF-8이 된다.
- Rust: `char::from(u8)`도 Latin-1 대응이다. `u8`의 `Display`는 숫자다.
- Zig: `u8`은 정수라 `{c}` 지정자로만 글자가 된다.
- Python: `bytes[i]`는 `int`이고 `chr(b)`가 글자다.

## 결정

- `str(b)`는 `str.init_rune(int(b))`다. ASCII는 한 바이트, `0x80` ~ `0xff`는 U+0080 ~ U+00FF다(Go · Rust와 같다). 결과는
  늘 올바른 UTF-8이다. 바이트 하나를 그대로 담는 꼴(Zig)은 잘못된 UTF-8 `str`을 만들어 고르지 않았다.
- `print(b)` · `'%{b}'` · `print([]byte{72, 105})`(`{H, i}`)도 따라 바뀐다. 16진수는 `b.fmt()`, 숫자는 `b.fmt(.dec)`로
  얻는다.
- `r16` · `r32` · `r64`는 그대로 16진수다. `rune_at` · `seek`의 `r32` rune은 비트 값으로도 쓰여 이번에 바꾸지 않았다.

## 남은 것

문자열을 바이트로 돌면 여러 바이트 글자의 첫 바이트만 보인다(`é`의 `0xc3`은 `Ã`). 그래서 `card_check.cy`는 잘못된 글자를
`t.rune_str_at(i)`로 보인다. rune 단위로 도는 길은 따로 본다.

2026-11-28: `str.runes()`로 풀었다(`project_str_runes.md`). 두 예제는 `for t.runes() |r|`로 돈다.
