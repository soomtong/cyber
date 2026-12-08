# toml 모듈

2026-12-08. API 빈틈 3순위의 셋째(`project_std_gap_js_numpy.md`, 순서 "작은 것부터": 프록시 → `os.watch` → TOML).
설정 파일을 읽는 것이 주된 쓰임이고, 쓰기는 설정을 만들어 내놓는 정도다. 사용자 결정(2026-12-08): 쓰기도 처음부터 넣고
주석 · 서식 보존은 뺀다. 시험은 `toml-test` 사례를 저장소에 둔다.

## 판

TOML 1.1.0(2025-12-18)을 따른다. Python 3.15 `tomllib`도 1.1이다. 1.0과 다른 점:

- 인라인 테이블이 여러 줄에 걸치고 끝 쉼표를 받는다.
- 기본 문자열에 `\xHH`(255까지)와 `\e` escape.
- 날짜시각 · 시각의 초를 생략할 수 있다(`14:15`).
- 명확히 한 것: 주석은 테이블에 영향이 없다, 점 키가 테이블을 정의하는 곳, 여러 줄 리터럴 문자열의 줄바꿈 정규화,
  밀리초 아래 정밀도 허용, 정수 · 실수 크기는 파서 마음.

`toml-test`에서 1.0의 valid 사례는 모두 1.1에서도 valid다. 1.1이 새로 거부하는 것은 여러 줄 문자열 안의 홀로 선 CR
정도다. 1.0 모드는 두지 않는다.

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

- 타입으로 풀기가 설정 읽기의 주된 꼴이다(Rust serde, Go). 동적 값(`Value`)은 모양을 모를 때만.
- 지역 날짜시각을 따로 나타내야 한다. Rust는 선택 필드 셋의 구조체 하나, Python은 언어의 naive 타입, Go는 가짜 시간대.
- 설정의 오타 키를 조용히 넘기면 찾기 힘든 버그가 된다. Go의 `Undecoded()`(풀지 않은 키 목록), serde의
  `deny_unknown_fields`.
- 쓰기의 순서 문제: TOML은 `[table]` 머리 뒤의 키가 그 테이블에 속하므로, 한 테이블의 단순 값을 먼저 쓰고 하위 테이블
  · 테이블 배열을 뒤에 쓴다(Rust · Go · `tomli-w` 모두).

## 결정

1. API는 `json`과 짝을 맞춘다. `json`을 쓴 사람이 그대로 쓴다.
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
   - 오프셋 있는 값도 `toml`의 타입이다(Rust `toml`의 `Datetime`과 같다). `time.Time`은 어떤 오프셋에서도 날짜가
     `Date` 범위 안이도록 양끝을 하루씩 줄였는데(`0001-01-02` ~ `9999-12-30`), `toml-test`의 `valid/datetime/edge`가
     `0001-01-01T00:00:00Z` · `9999-12-31T23:59:59Z`를 쓴다. `to(time.DateTime)`은 `to_time()`으로 바꾸고, 범위 밖이면
     `Overflow`.
   - `time`에 없는 지역 시각 · 지역 날짜시각은 `toml`에 둔다. `time`에 넣으면 `time`의 결정(암묵적 로컬 없음,
     `project_std_time.md` 결정 1)과 다른 개념을 들이게 되고, 지금 쓰는 곳은 TOML뿐이다. 다른 모듈이 필요로 하면
     그때 `time`으로 옮긴다.
   - `null`이 없다(TOML에 없다). 정수는 64비트 부호(`int`), 넘으면 `Syntax`. 실수는 `inf` · `nan`을 받는다.
3. `to` · `decode`의 변환은 `json.to`의 규칙을 따른다(struct, 기본값 있는 필드, optional은 없으면 `none`, `Map[str, T]`,
   슬라이스, enum은 case 이름, choice). 더하는 것: `time.DateTime`(오프셋 있는 값), `time.Date`(지역 날짜),
   `LocalDateTime` · `LocalTime`, `Duration`은 받지 않는다(TOML에 꼴이 없다, 문자열로 받아 `time.parse_duration`).
4. 모르는 키: `json`처럼 무시하되 `Diag.unknown []str`에 경로(`$.server.prot`, `diag.path`와 같은 꼴)를 모은다(Go `Undecoded`). 엄격하게 하려면
   `if diag.unknown.len() > 0`. 기본을 오류로 하면 설정 파일을 앞뒤 판이 나눠 쓸 수 없다.
5. 쓰기(`encode` · `stringify`):
   - 테이블마다 단순 값 · 배열 · 인라인이 아닌 것의 순으로: 단순 키 먼저, 그다음 `[a.b]` 하위 테이블, `[[a.c]]` 테이블 배열.
   - 테이블이 아닌 값의 배열은 한 줄 `[1, 2]`. 테이블이 섞인 배열 안의 테이블은 인라인 `{ }`.
   - optional `none`인 필드는 키를 쓰지 않는다. `Map`은 키 순(json과 같음). 키는 bare 꼴이 되면 bare, 아니면 `"..."`.
   - 문자열은 기본 문자열 하나(`"..."`, 제어 문자는 escape). 여러 줄 문자열 · 리터럴 문자열 선택은 하지 않는다.
   - 최상위가 테이블이 아닌 값(`toml.encode(3)`)은 `EncodeError.Type`. `nan` · `inf`는 `nan` · `inf`로.
   - 주석 · 서식 보존 편집(`toml_edit` · `tomlkit`)은 하지 않는다. 읽고 고쳐 쓰면 주석이 사라진다고 문서에 적는다.
6. 오류는 `json`과 같은 꼴: `ParseError{Syntax, Unicode}`, `ConvertError{Type, MissingField, Overflow}`,
   `Error`(둘의 합), `Diag{msg, line, col, pos, path, unknown}`. 키 재정의 · 테이블 재정의 · 정적 배열에 덧붙이기 등 명세가
   금하는 것은 모두 `Syntax`, 메시지에 처음 정의된 줄을 넣는다('`a` is already a value defined at line 3.').
7. 순수 Cyber(`json.cy` · `csv.cy`처럼). `use toml`을 하는 스크립트만 시작 비용을 낸다. 파서는 바이트 단위 손 파서,
   UTF-8은 먼저 입력 전체를 검사한다(`Unicode`, 위치는 첫 잘못된 바이트).
8. 시험: `toml-test`(MIT, 2.2.0 뒤 `96fd088`)의 `files-toml-1.1.0` 목록 전체(valid 218 · invalid 502, TOML 약 110 KB)를
   `src/test/assets/toml-test/`에 LICENSE와 함께 둔다. 시험 스크립트는 valid마다 `parse`한 값을 기대 JSON의 태그
   (`{"type": "integer", "value": "42"}`)와 하나씩 맞춰 보고(`matches`), invalid마다 `parse`가 실패하는지 본다. 그 밖의 `decode` · `encode` 왕복은 `src/test/modules/toml.cy`.

## 범위 밖

- 주석 · 서식 보존 편집, 스트리밍 읽기, 1.0 전용 모드.
- `use 'config.toml'` 같은 가져오기(Bun). 필요하면 `toml.decode(T, os.read_file(p)!)` 한 줄이다.

## 구현 (2026-12-08)

- `src/std/toml.cy` 약 1500줄. 파서는 노드 배열(`Parser.nodes`)에 테이블 · 배열 · 값을 쌓고 끝에 `Value`로 바꾼다. 정의
  규칙은 Python `tomli`의 플래그를 노드에 옮겼다: `explicit`(헤더가 정의, 또는 끝난 구역의 점 키가 정의 → 다시 헤더로도,
  다른 구역의 점 키로도 못 늘림), `frozen`(인라인 테이블 · 배열 값과 그 안 → 아무것도 못 더함). 점 키가 만든 테이블은
  구역이 끝날 때(다음 헤더) `explicit`가 된다. 배열 테이블은 원소마다 노드라 tomli의 `unset_all`이 따로 필요 없다.
- 노드에 `Map`을 두면 `NoCopy`라 `[]Node`에 못 담는다: 16키가 넘는 테이블의 색인은 파서 하나의 `Map['표:키']`.
- `toml-test` 1.1 사례 720개 모두 통과(`modules/toml_suite.cy`, 기대 JSON의 실수는 `300` · `-0`처럼 적혀 수로 비교).
- 시작 비용: `use toml` +3.0 ms(그중 `time` 1.8 ms, `json`은 1.2 ms). 225 KB 문서 읽기 95 ms, 쓰기 26 ms(ReleaseSafe).
- 범위: 연도 0000과 윤초 `:60`은 `time`이 담지 못해 `Syntax`(`toml-test`의 valid에 없다).

## 리뷰 반영 (Fable)

- 헤더가 지나며 만든 테이블(`[a.b.c]`의 `a.b`)을 다른 구역의 점 키가 늘린 뒤 `[a.b]` 헤더로 다시 정의할 수 있던 것:
  점 키가 지나간 기존 테이블도 구역이 끝나면 `explicit`(tomli는 지나간 모든 키를 pending에 넣는다). `toml-test`에 없다.
- `Value.eq`가 큰 테이블에서 제곱(키 8000개 469 ms): 17키부터 색인. 중첩 배열의 `freeze`가 닫을 때마다 안을 다시 돌던 것:
  이미 얼린 자식에서 멈춘다.
- `stringify`가 손으로 만든 잘못된 값(시각 24시, 오프셋 25시간, 나노초 10억, 같은 키 둘)에 panic하거나 다시 못 읽는
  문서를 쓰던 것: `EncodeError!str`로 바꾸고 `Type`. `LocalTime` · `OffsetDateTime`의 `text()`는 panic하지 않는다.
- `Diag`를 호출마다 비운다(실패 뒤 성공해도 옛 `msg`가 남던 것). `Unicode`도 줄 · 칸을 준다.
- 점 키 메시지가 구역 기준 경로(`b.c`)였던 것: 헤더를 붙인 전체 경로(`a.b.c`).
- 맨 앞 BOM을 건너뛴다. 명세는 말이 없고 `tomllib`은 거부하지만, Windows 편집기가 붙이고 `toml-test`의
  `invalid/encoding/bom-not-at-start-*`는 맨 앞을 허용으로 본다(Rust `toml` · Go `BurntSushi`도 건너뜀).
- 시험: valid마다 `parse(stringify(doc))`가 같은 값인지, 목록이 218 · 502개 다 돌았는지.
- 남긴 것: 헤더 · 점 키 중첩에는 `MaxDepth`가 없다(노드 배열이라 재귀가 아니다, 20만 단계도 읽는다). `Table.get` · `set`은
  선형이다(json `Object`와 같음).
