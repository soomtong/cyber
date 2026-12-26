# 예제의 마찰을 std에서 고치기 (2026-12-26)

[진행 중] 브랜치 `std-example-friction`. 데이터 예제 2차(`project_data_examples.md` "마찰" 절)가 모은 것 가운데 std 쪽 다섯
가지를 고친다. 컴파일러 쪽(`case` 필드 이름, 보간 상수, `!else |e|` 한 줄)과 `str.trim`은 이번에 다루지 않는다.

작업 방식: 항목 하나마다 구현 · 시험 · 문서를 하고 Fable 서브에이전트 리뷰를 받아 반영한 뒤 다음으로 간다. 마지막에 예제를
새 API로 바꾸고 `task verify` 뒤 커밋한다.

## 1. 목록의 술어 찾기: `any` · `all` · `index_by`

마찰: `[]T`에 술어로 찾는 것이 없어 `count(|x| ...) > 0`으로 썼다. 끝까지 센다.

| 언어 | 있는지 · 아무거나 | 모두 | 술어로 위치 |
| --- | --- | --- | --- |
| Rust | `iter().any(f)` | `all(f)` | `position(f)` |
| Zig | 없음(루프) | 없음 | `std.mem.indexOfScalar`는 값만 |
| Nim | `anyIt` · `any(s, f)` | `allIt` · `all(s, f)` | 없음(`find`는 값) |
| Python | `any(gen)` | `all(gen)` | 없음(`next(i for ...)`) |

결정: `xs.any(pred) -> bool`, `xs.all(pred) -> bool`, `xs.index_by(pred) -> ?int`. `count`처럼 `Slice` · `ConstSpan` · `Span` ·
`Array`에 두고, 복사할 수 없는 원소는 borrow로 넘긴다. 처음 맞는 원소에서 멈춘다. 이름은 값으로 찾는 `index(needle)`과
`sort_by_key` · `min_by_key`의 짝으로 `index_by`다. 빈 목록의 `all`은 참이다(네 언어 모두 같다).

## 2. `float.parse`가 받는 꼴

마찰: `float.parse`가 Zig의 `parseFloat`를 그대로 써서 `1_000`, `0x10`, `0x1p3`도 받는다. 표의 칸을 읽는 예제 둘이 `_`와
`x`를 따로 거른다.

| 언어 | `_` | 16진 | `inf` · `nan` |
| --- | --- | --- | --- |
| Rust `f64::from_str` | 거부 | 거부 | 받음(대소문자 무관, `infinity`) |
| Zig `parseFloat` | 받음 | 받음 | 받음 |
| Nim `parseFloat` | 받음 | 거부 | 받음 |
| Python `float()` | 받음(3.6부터) | 거부 | 받음 |

결정: 10진 꼴만 받는다. `[+-]` 뒤에 `숫자[.숫자]` 또는 `.숫자`, 그 뒤에 `e[+-]숫자`가 올 수 있다. `inf` · `infinity` · `nan`은
대소문자 없이 받는다. `_`와 `0x`는 거부한다(Rust와 같다). 데이터를 읽는 함수이지 리터럴을 읽는 함수가 아니다. `int.parse`도
`_`와 접두사를 받지 않으므로 맞춘다. `float(s)`(실패하면 0)도 같은 꼴만 읽는다.

## 3. `float.fmt`의 지수 표기

마찰: `fmt({digits: n})`에 지수가 없어 아주 큰 수가 수백 자리로 찍힌다. `col_stats`는 10^10 이상과 10^-5 미만을 손으로
`1.5e+20`처럼 쓴다. `digits`가 10이면 10^10부터는 채운 0이 유효 숫자처럼 보인다.

| 언어 | 늘 지수 | 크기 따라 |
| --- | --- | --- |
| Rust | `{:e}` → `1.5e20` | 없음 |
| Zig | `{e}` → `1.5e20` | 없음 |
| Nim | `formatFloat(x, ffScientific)` | `ffDefault` |
| Python | `'{:e}'` → `1.500000e+20` | `'{:g}'`(지수 < -4 또는 >= 정밀도면 지수) |

결정: `FloatFormatConfig`에 `exp ?bool`을 더한다.
- `exp: true`는 늘 지수로 쓴다. `false`는 쓰지 않는다.
- 주지 않으면 `digits`가 있을 때만 Python `g`처럼 고른다: 반올림한 값의 10진 지수가 -5 이하이거나 `digits` 이상(소수점 앞
  자리가 `digits`보다 많음)이면 지수다. `digits`가 없으면
  지금처럼 지수가 없다(`fmt()`와 `places`는 그대로).
- 꼴은 Rust · Zig처럼 `1.5e20`, `2.5e-7`이다(Cyber 리터럴로 다시 읽힌다). 가수의 끝 0은 고정 표기처럼 `.0`까지
  지운다(`1.0e20`).
- 깨지는 변경: `123456.789.fmt({digits: 3})`이 `123000.0`에서 `1.23e5`가 된다. 앞의 것은 없는 정밀도를 있는 것처럼 보였다.

## 4. 표시 폭: `term.display_width`

마찰: `str.count()`는 코드 포인트를 세므로 한글 같은 전각 문자가 든 칸은 표에서 열이 어긋난다.

| 언어 | 함수 |
| --- | --- |
| Rust | `unicode-width` 크레이트 `UnicodeWidthStr::width` |
| Zig | std에 없음(`zg` 라이브러리의 `DisplayWidth`) |
| Nim | std에 없음 |
| Python | std에 없음(`unicodedata.east_asian_width`로 직접, `wcwidth` 패키지) |
| Go | `golang.org/x/text/width`, `go-runewidth` |

결정: `term.display_width(text str) -> int`. 코드 포인트마다 East Asian Width가 W · F면 2, 결합 문자(Mn · Me)와 서식
문자(Cf), 제어 문자, 줄 · 문단 구분자(U+2028 · 2029), 풀어 쓴 한글의 중성 · 종성(U+1160..11FF, U+D7B0..D7FF)은 0,
나머지는 1이다. Cf 가운데 소프트 하이픈(U+00AD)과 숫자 앞에 붙는 기호(U+0600..0605 등)는 `wcwidth`처럼 1이다. 앞 글자에
붙는 이모지 둘: 전각 글자 뒤의 피부색 수식자(U+1F3FB..1F3FF)는 0, 1칸 글자 뒤의 VS16(U+FE0F)은 그 글자를 2로 넓힌다(키캡
`1️⃣`이 2). ANSI 이스케이프(`term.style`이 붙인 것)는 `term.strip`처럼 건너뛴다. 표는 `regex_unicode.zig`와 같은 UCD
18.0.0에서 `src/tools/gen_term_width.cy`로 만든다(Python 17.0.0 데이터와 W · F 집합이 같고 18.0.0에서 990자가 늘었다).
한계: 이모지 ZWJ 묶음은 이모지마다 센다. VS16은 이모지 변형이 없는 글자 뒤에서도 넓힌다.

## 5. `csv`의 행별 줄 번호와 빈 줄

마찰: `csv.parse`가 행마다 줄 번호를 내놓지 않는다(안의 `read_rows`는 모은다). 여러 줄 칸이 있으면 행 번호와 줄 번호가
다르다. 열이 하나인 표에서는 빈 줄이 빈 칸인데 건너뛴다.

| 언어 | 줄 번호 | 빈 줄 |
| --- | --- | --- |
| Python `csv.reader` | `reader.line_num`(읽은 줄 수) | 빈 행 `[]`으로 돌려줌 |
| Go `encoding/csv` | `Reader.FieldPos(i)` | 건너뜀 |
| Rust `csv` | `StringRecord::position().line()` | 건너뜀 |

결정: `csv.parse_rows(text, ...) -> Error![]Row`, `type Row: line int; fields []str`. `parse`와 같은 네 겹쳐 쓰기를 둔다.
`Options.keep_blank bool = false`를 더해, 참이면 빈 줄을 빈 칸 하나인 행(`{''}`)으로 돌려준다. `decode`도 같은 행을
읽으므로 열이 둘 이상인 표의 빈 줄은 `FieldCount`이고, 열이 하나면 빈 칸(기본값 · `none`)인 레코드다.

## 진행

| 단계 | 상태 |
| --- | --- |
| 1 `any` · `all` · `index_by` | 구현 · Fable 리뷰 반영 |
| 2 `float.parse` | 구현 · Fable 리뷰(문제 없음) |
| 3 `fmt`의 `exp` | 구현 · Fable 리뷰 반영(문서의 임계 설명) |
| 4 `term.display_width` | 구현 · Fable 리뷰 반영(피부색 수식자, VS16, 예외 Cf) |
| 5 `csv.parse_rows` · `keep_blank` | 구현 · Fable 리뷰 반영(문서) |
| 예제 바꾸기 · 문서 · verify | col_stats · csv_check · text_diff · json_query 갱신, Fable 리뷰 반영, verify 통과 |
