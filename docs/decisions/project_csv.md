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
