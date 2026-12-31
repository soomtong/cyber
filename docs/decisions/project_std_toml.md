# toml 모듈

2026-12-08. API 빈틈 3순위의 셋째다(`project_std_gap_js_numpy.md`, 순서 "작은 것부터": 프록시 → `os.watch` → TOML). 설정
파일을 읽는 것이 주된 쓰임이고, 쓰기는 설정을 만들어 내놓는 정도다. 사용자 결정(2026-12-08)으로 쓰기도 처음부터 넣고,
주석과 서식 보존은 뺀다. 시험은 `toml-test` 사례를 저장소에 두고 한다.

## 판

TOML 1.1.0(2025-12-18)을 따른다. Python 3.15 `tomllib`도 1.1이다. 1.0과 다른 점은 다음과 같다.

- 인라인 테이블이 여러 줄에 걸칠 수 있고 끝 쉼표를 받는다.
- 기본 문자열에 `\xHH`(255까지)와 `\e` escape가 생겼다.
- 날짜시각과 시각의 초를 생략할 수 있다(`14:15`).
- 명확히 한 것이 있다. 주석은 테이블에 영향이 없고, 밀리초 아래 정밀도를 허용하며, 정수와 실수의 크기는 파서 마음이다.
  점 키가 테이블을 정의하는 곳과 여러 줄 리터럴 문자열의 줄바꿈 정규화도 분명히 했다.

`toml-test`에서 1.0의 valid 사례는 모두 1.1에서도 valid다. 1.1이 새로 거부하는 것은 여러 줄 문자열 안에 홀로 선 CR
정도다. 그래서 1.0 모드는 두지 않는다.

## 비교

| | 읽기 | 타입으로 풀기 | 쓰기 | 날짜시각 | 오류 위치 |
| --- | --- | --- | --- | --- | --- |
| Python `tomllib` | `loads` · `load` → `dict` | 없음 | 없음(밖의 `tomli-w`) | `datetime`(aware/naive) · `date` · `time` | `TOMLDecodeError` 줄 · 칸 |
| Rust `toml` | `Table` · `Value` enum | serde `from_str::<T>` | `to_string` · `to_string_pretty` | `Datetime{date?, time?, offset?}` 하나 | span |
| Rust `toml_edit` | 문서 트리 | | 주석 · 서식 보존 편집 | | |
| Go `BurntSushi/toml` | `Decode(data, &v)` | 리플렉션 | `Encoder` | `time.Time`, 지역 값은 특별한 `Location` | `ParseError` 줄 · 칸, `MetaData.Undecoded()` |
| Nim `parsetoml` | `parseString` → `TomlValueRef` | 없음 | `toTomlString` | `TomlDateTime` 객체 | 예외 메시지 |
| Zig std | 없음(밖의 `zig-toml` 등) | | | | |
| Bun | `import x from './a.toml'`, `Bun.TOML.parse` | 없음 | 없음 | 문자열 | |

배울 것:

- 타입으로 풀기가 설정 읽기의 주된 꼴이다(Rust serde, Go). 동적 값(`Value`)은 모양을 모를 때만 쓴다.
- 지역 날짜시각을 따로 나타내야 한다. Rust는 선택 필드 셋이 있는 구조체 하나를, Python은 언어의 naive 타입을, Go는 가짜
  시간대를 쓴다.
- 설정의 오타 키를 조용히 넘기면 찾기 힘든 버그가 된다. 이를 막는 것이 Go의 `Undecoded()`(풀지 않은 키 목록)와 serde의
  `deny_unknown_fields`다.
- 쓰기에는 순서 문제가 있다. TOML은 `[table]` 머리 뒤의 키가 그 테이블에 속한다. 그래서 한 테이블의 단순 값을 먼저 쓰고
  하위 테이블과 테이블 배열을 뒤에 쓴다(Rust · Go · `tomli-w` 모두).

## 결정

1. API는 `json`과 짝을 맞춘다. `json`을 쓴 사람이 그대로 쓸 수 있다.
   ```
   toml.parse(src) -> ParseError!Table            -- 문서는 언제나 테이블
   toml.parse(src, diag &&Diag)
   toml.decode(T, src) -> Error!T                 -- 주된 꼴: 설정 struct로
   toml.decode(T, src, diag &&Diag)
   toml.to(T, v Value) -> ConvertError!T
   toml.from(x) -> Value
   toml.encode(x) -> EncodeError!str              -- struct · Map · Table → 문서
   toml.stringify(t Table) -> str
   ```
2. 값:
   ```
   type Value enum:
       case str    str
       case int    int
       case float  float
       case bool   bool
       case datetime       OffsetDateTime    -- 오프셋 있는 날짜시각
       case local_datetime LocalDateTime
       case local_date     time.Date
       case local_time     LocalTime
       case array  []Value
       case table  Table
   type Table:  entries []Entry               -- 문서 순서, 키는 유일
   type LocalDateTime: date time.Date, time LocalTime
   type LocalTime: hour int, minute int, second int, nsec int
   type OffsetDateTime: local LocalDateTime, offset int      -- 분, UTC 동쪽
   ```
   - 오프셋 있는 값도 `toml`의 타입이다(Rust `toml`의 `Datetime`과 같다). `time.Time`은 어떤 오프셋에서도 날짜가 `Date`
     범위 안에 들도록 양끝을 하루씩 줄였다(`0001-01-02` ~ `9999-12-30`). 그런데 `toml-test`의 `valid/datetime/edge`는
     `0001-01-01T00:00:00Z`와 `9999-12-31T23:59:59Z`를 쓴다. `to(time.DateTime)`은 `to_time()`으로 바꾸고, 범위 밖이면
     `Overflow`다.
   - `time`에 없는 지역 시각과 지역 날짜시각은 `toml`에 둔다. `time`에 넣으면 `time`의 결정(암묵적 로컬 없음,
     `project_std_time.md` 결정 1)과 다른 개념을 들이게 되고, 지금 쓰는 곳은 TOML뿐이다. 다른 모듈이 필요로 하면 그때
     `time`으로 옮긴다.
   - `null`이 없다(TOML에 없다). 정수는 부호 있는 64비트(`int`)이고, 넘으면 `Syntax`다. 실수는 `inf`와 `nan`을 받는다.
3. `to`와 `decode`의 변환은 `json.to`의 규칙을 따른다. struct, 기본값 있는 필드, optional(없으면 `none`), `Map[str, T]`,
   slice, enum(case 이름), choice를 받는다. 여기에 `time.DateTime`(오프셋 있는 값), `time.Date`(지역 날짜),
   `LocalDateTime`, `LocalTime`을 더한다. `Duration`은 TOML에 꼴이 없어 받지 않는다. 문자열로 받아
   `time.parse_duration`을 쓴다.
4. 모르는 키는 `json`처럼 무시하되, `Diag.unknown []str`에 경로를 모은다(Go `Undecoded`). 경로는 `$.server.prot`처럼
   `diag.path`와 같은 꼴이다. 엄격하게 하려면 `if diag.unknown.len() > 0`으로 확인한다. 기본을 오류로 하면 앞뒤 버전이
   설정 파일을 나눠 쓸 수 없다.
5. 쓰기(`encode` · `stringify`):
   - 테이블마다 단순 값과 인라인 배열의 키를 먼저 쓰고, 그다음에 인라인이 아닌 것을 쓴다. `[a.b]` 하위 테이블과
     `[[a.c]]` 테이블 배열이다.
   - 테이블이 아닌 값의 배열은 한 줄로 쓴다(`[1, 2]`). 테이블이 섞인 배열 안의 테이블은 인라인 `{ }`로 쓴다.
   - optional `none`인 필드는 키를 쓰지 않는다. `Map`은 키 순서로 쓴다(json과 같음). 키는 bare 꼴이 되면 bare로, 아니면
     `"..."`로 쓴다.
   - 문자열은 기본 문자열 하나로만 쓴다(`"..."`, 제어 문자는 escape). 여러 줄 문자열이나 리터럴 문자열을 고르게 하지
     않는다.
   - 최상위가 테이블이 아닌 값(`toml.encode(3)`)은 `EncodeError.Type`이다. `nan`과 `inf`는 `nan` · `inf`로 쓴다.
   - 주석 · 서식 보존 편집(`toml_edit` · `tomlkit`)은 하지 않는다. 읽고 고쳐 쓰면 주석이 사라진다고 문서에 적는다.
6. 오류는 `json`과 같은 꼴이다. `ParseError{Syntax, Unicode}`, `ConvertError{Type, MissingField, Overflow}`,
   `Error`(둘의 합), `Diag{msg, line, col, pos, path, unknown}`을 둔다. 키 재정의, 테이블 재정의, 정적 배열에 덧붙이기
   등 명세가 금하는 것은 모두 `Syntax`다. 메시지에는 처음 정의된 줄을 넣는다('`a` is already a value defined at line
   3.').
7. `json.cy`와 `csv.cy`처럼 순수 Cyber로 쓴다. `use toml`을 하는 스크립트만 시작 비용을 낸다. 파서는 바이트 단위로 읽는
   손 파서다. UTF-8은 먼저 입력 전체를 검사한다(`Unicode`, 위치는 첫 잘못된 바이트).
8. 시험에는 `toml-test`(MIT, 2.2.0 뒤 `96fd088`)를 쓴다. `files-toml-1.1.0` 목록 전체(valid 218 · invalid 502, TOML 약
   110 KB)를 `src/test/assets/toml-test/`에 LICENSE와 함께 둔다. 시험 스크립트는 valid마다 `parse`한 값을 기대 JSON의
   태그(`{"type": "integer", "value": "42"}`)와 하나씩 맞춰 보고(`matches`), invalid마다 `parse`가 실패하는지 본다. 그
   밖의 `decode` · `encode` 왕복은 `src/test/modules/toml.cy`에서 본다.

## 범위 밖

- 주석 · 서식 보존 편집, 스트리밍 읽기, 1.0 전용 모드.
- `use 'config.toml'` 같은 가져오기(Bun). 필요하면 `toml.decode(T, os.read_file(p)!)` 한 줄이다.

## 구현 (2026-12-08)

- `src/std/toml.cy`는 약 1500줄이다. 파서는 노드 배열(`Parser.nodes`)에 테이블, 배열, 값을 쌓고 끝에 `Value`로 바꾼다.
  정의 규칙은 Python `tomli`의 플래그를 노드에 옮긴 것이다.
  - `explicit`: 헤더가 정의했거나, 끝난 구역의 점 키가 정의한 테이블이다. 다시 헤더로도, 다른 구역의 점 키로도 늘리지
    못한다. 점 키가 만든 테이블은 구역이 끝날 때(다음 헤더) `explicit`가 된다.
  - `frozen`: 인라인 테이블과 배열 값, 그리고 그 안의 것이다. 아무것도 더하지 못한다.
  - 배열 테이블은 원소마다 노드라 tomli의 `unset_all`이 따로 필요 없다.
- 노드에 `Map`을 두면 `NoCopy`가 되어 `[]Node`에 담지 못한다. 그래서 16키가 넘는 테이블의 색인은 파서 하나의
  `Map['표:키']`에 둔다.
- `toml-test` 1.1 사례 720개를 모두 통과한다(`modules/toml_suite.cy`). 기대 JSON의 실수는 `300` · `-0`처럼 적혀 있어
  수로 비교한다.
- 시작 비용은 `use toml`이 +3.0 ms다(그중 `time` 1.8 ms, `json`은 1.2 ms). 225 KB 문서를 읽는 데 95 ms, 쓰는 데 26 ms가
  걸린다(ReleaseSafe).
- 연도 0000과 윤초 `:60`은 `time`이 담지 못해 `Syntax`다(`toml-test`의 valid에 없다).

## 리뷰 반영 (Fable)

- 헤더가 지나며 만든 테이블(`[a.b.c]`의 `a.b`)을 다른 구역의 점 키가 늘린 뒤 `[a.b]` 헤더로 다시 정의할 수 있었다. 이제
  점 키가 지나간 기존 테이블도 구역이 끝나면 `explicit`가 된다(tomli는 지나간 모든 키를 pending에 넣는다). 이 경우는
  `toml-test`에 없다.
- `Value.eq`가 큰 테이블에서 제곱 시간이 걸렸다(키 8000개 469 ms). 이제 17키부터 색인을 쓴다. 중첩 배열의 `freeze`는
  닫을 때마다 안을 다시 돌았다. 이제 이미 얼린 자식에서 멈춘다.
- `stringify`가 손으로 만든 잘못된 값(시각 24시, 오프셋 25시간, 나노초 10억, 같은 키 둘)에 panic하거나 다시 못 읽는
  문서를 썼다. 반환을 `EncodeError!str`로 바꾸고 이런 값에는 `Type`을 준다. `LocalTime`과 `OffsetDateTime`의 `text()`는
  panic하지 않는다.
- 실패한 뒤 성공해도 `Diag`에 옛 `msg`가 남았다. 이제 호출마다 비운다. `Unicode`도 줄과 칸을 준다.
- 점 키 메시지가 구역 기준 경로(`b.c`)를 적었다. 이제 헤더를 붙인 전체 경로(`a.b.c`)를 적는다.
- 맨 앞 BOM을 건너뛴다. 명세는 말이 없고 `tomllib`은 거부한다. 하지만 Windows 편집기가 BOM을 붙이고, `toml-test`의
  `invalid/encoding/bom-not-at-start-*`는 맨 앞을 허용으로 본다(Rust `toml` · Go `BurntSushi`도 건너뜀).
- 시험에 두 확인을 더했다. valid마다 `parse(stringify(doc))`가 같은 값인지, 그리고 목록이 218 · 502개 다 돌았는지 본다.
- 남긴 것이 둘 있다. 헤더와 점 키의 중첩에는 `MaxDepth`가 없다(노드 배열이라 재귀가 아니다, 20만 단계도 읽는다).
  `Table.get`과 `set`은 선형이다(json `Object`와 같음).

## `DecodeOptions` (2026-12-31)

`json.DecodeOptions`(`project_std_json_toon.md` "엄격한 디코드")와 맞췄다. TOML은 타입이 있어 `json`의 `strict`가
거부하는 것(숫자 → 문자열, `2.0` → 정수, 두 번 나온 키)을 이미 거부하므로 `strict`는 두지 않고 `ignore_unknown`만
둔다. 정수 → float는 `json`과 같이 허용한다.

- 끄면 `error.UnknownField`. `json`은 필드 변환 전에 검사하지만 `toml`은 변환이 끝난 뒤 `diag.unknown`의 첫 경로를
  `diag.path`로 준다: 설정 파일은 사람이 고치므로 모르는 키를 한 번에 다 보여 주는 것이 낫다. 그래서 타입 오류가 먼저다.
- 메시지에는 키를 넣지 않는다(경로가 보여 줌, `json`과 같은 이유).
- Fable 리뷰: 모르는 키 검사를 필드 변환 앞으로 옮겼다. 필수 키의 철자가 틀리면 `MissingField`와 함께 그 키가
  `diag.unknown`에 남고(본 데까지), 한 표의 제 키가 안쪽 표의 키보다 앞선다. `to`가 `msg`도 지운다. 정수 → float의
  반올림을 문서에 적었다.
- 확인: `src/test/modules/toml.cy`(경로, 둘 다 나열, 고친 문서, 타입 오류가 먼저, `to`, 빠진 필드와 함께 나열, 순서,
  `Map` 값의 struct, 다시 쓴 `Diag`).
