# csv 모듈

2026-12-07. API 빈틈 검토(`project_std_gap_js_numpy.md`) 2순위의 첫 항목.

## 비교

| | 읽기 | 레코드 | 쓰기 | 엄격함 |
| --- | --- | --- | --- | --- |
| Python `csv` | `reader` · `DictReader`, dialect | 없음(dict) | `writer`(QUOTE_MINIMAL, `\r\n`) | 관대: `"a"b` → `ab` |
| Go `encoding/csv` | `Reader`(`Comma` · `Comment` · `TrimLeadingSpace` · `LazyQuotes` · `FieldsPerRecord`) | 없음 | `Writer`(`UseCRLF`) | 엄격: 따옴표 밖 `"`도 오류, 칸 수가 첫 줄과 달라도 오류 |
| Rust `csv` | `Reader`(`flexible` · `trim` · `comment`) | serde `deserialize` | `Writer` · `serialize` | 관대, 레코드는 칸 수 검사 |
| Nim `parsecsv` | `CsvParser.readRow` · `readHeaderRow` · `rowEntry` | 없음 | 없음 | 관대 |
| Zig std | 없음 | | | |

## 결정

- `parse(text) -> [][]str`와 `format(rows)`, `decode(T, text) -> []T`와 `encode(records)`를 둔다. `json.decode(T, src)`
  · `json.from`과 같은 짝이다. 스트리밍 Reader는 두지 않는다. 스크립트의 CSV는 메모리에 들어가고, 큰 출력은
  `format_row`로 줄마다 쓴다.
- 읽기는 Rust와 Python처럼 관대하다. 따옴표로 시작하지 않은 칸의 `"`는 글자로 보고, 칸 수가 달라도 된다. 다만 닫는 `"`
  뒤에 글자가 있거나 따옴표가 닫히지 않으면 Go처럼 `Syntax`다. 조용히 칸을 붙이면 데이터가 틀린다.
- `decode`는 Rust처럼 헤더와 칸 수가 다른 줄을 `FieldCount`로 거절한다. 헤더에 없는 열은 무시한다.
- 줄 끝은 `\n`이 기본이고(Go), `crlf`를 주면 RFC 4180과 Python의 `\r\n`이다. 빈 칸 하나뿐인 줄은 빈 줄과 구별되도록
  `""`로 쓴다(Python).
- `trim`은 Go의 `TrimLeadingSpace`와 Rust의 `trim`을 합친 것이다. 읽을 때는 양쪽 공백을 없애고, 쓸 때는 앞뒤에 공백이
  있는 칸을 따옴표로 감싸서 왕복이 된다.
- 순수 Cyber로 구현한다. 구현 중에 `&&[]T` 매개변수의 `xs.* += x`가 전체를 복사한다는 것을 찾아 언어에서
  고쳤다(`sema_call.isPlainPlace`).

## `strict` · `ignore_unknown` (2026-12-31)

`json` · `toml` · `cbor`의 `DecodeOptions`와 같은 두 이름을 둔다. `csv`는 읽기 · 쓰기가 한 `Options`라 따로 타입을
만들지 않고 그 안에 둔다(`comment` · `keep_blank`도 읽기 전용이다). 호출 모양 `decode(T, text, {strict: true,
ignore_unknown: false}, &&diag)`은 다른 모듈과 같다.

- 비교: Rust `csv` + serde는 bool을 `true` · `false`로만 읽고 공백을 지우지 않는다(`Trim` 옵션). Go `strconv.ParseBool`은
  `1` · `t` · `TRUE` 등을 받는다. Python `csv.DictReader`는 타입이 없고 남는 열은 `restkey`로 모은다. pandas는 `True` ·
  `TRUE`를 받는다. 지금 기본은 Go · pandas처럼 너그럽고, `strict`는 Rust처럼 `encode`가 쓰는 꼴만 받는다.
- `strict`: bool은 `true` · `false`만, `str`이 아닌 칸의 앞뒤 공백 거부(`trim: true`면 읽을 때 지워져 통과), 헤더에 두 번
  나온 열은 `error.Syntax`(기본은 첫 열을 읽어 둘째가 조용히 버려진다). float의 `inf` · `nan`은 그대로 받는다: 값의 범위이지
  꼴의 문제가 아니다.
- `ignore_unknown: false`: 필드가 없는 열을 헤더에서 `error.UnknownField`로, 행보다 빠진 열보다 먼저. 철자가 틀린 열은
  그대로면 빠진 열(`MissingField`)이나 조용한 기본값이 되므로 그 이름을 먼저 보여 준다. 이름은 `diag.column`에 둔다.
- 변환되지 않은 칸의 글은 입력이라, 64바이트 이하이고 제어 문자 · backtick이 없을 때만 메시지에 넣는다(`json` 키와 같은
  기준).
- Fable 리뷰: `?str` 필드가 컴파일되지 않던 회귀를 고쳤다(옵션은 `cell`에서 풀고 `?str`은 공백을 지킨다). 두 번 나온
  열 검사를 필드 이름에만 한다: 헤더 전체를 서로 비교하면 넓은 헤더에서 O(n²)이고(4만 열에 5초), 아무 필드도 읽지 않는
  빈 열 둘(`a,b,,`)까지 막았다. 모르는 열의 이름은 입력이라 `shows` 기준(64바이트 이하 UTF-8, C0 · DEL · C1 · backtick
  없음)을 넘으면 `diag.column`을 비우고 메시지가 몇째 열인지 말한다. `+1` · `007` · `inf`는 `strict`에서도 받는다고 적었다.
- 확인: `src/test/modules/csv_strict.cy`.
