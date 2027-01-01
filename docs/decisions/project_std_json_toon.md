# 표준 모듈 `json` · `toon` (2026-11-15)

## 배경

LLM 코딩 에이전트는 도구 입출력을 JSON으로 주고받는다. 이 저장소의 방향(`project_direction.md`)은 에이전트가 스크립트를
써서 실행하는 CodeAct 계열인데, 표준 라이브러리에 JSON 파서 · 직렬화가 없었다(`project_tars_agent_runtime_review.md`
"없는 순수 라이브러리").

TOON(Token-Oriented Object Notation)은 JSON과 같은 데이터 모델을 프롬프트 토큰이 적게 들도록 적는 형식이다. 들여쓰기,
선언된 배열 길이, 균일한 객체 배열의 표 머리를 쓴다. 사양 v4.4(Working Draft, 2026-10-08,
https://github.com/toon-format/spec)를 따른다.

## 참고한 설계

- Rust `serde_json`: `Value` enum(`Null` · `Bool` · `Number` · `String` · `Array` · `Object`)을 쓴다. `v["a"]["b"]`가
  없으면 `Null`이고 `get` · `as_*`는 `Option`이다. `to_string` · `to_string_pretty`가 있다. 오류에 줄과 칸이 있고, 재귀
  한도는 128이며, 중복 키는 마지막 값이 이긴다. `preserve_order` 기능으로 키 순서를 유지한다. `Serialize` derive가 있다.
- Zig `std.json`: `Value` union(`integer` · `float` · `number_string` 분리)을 쓴다. `ObjectMap`은 삽입 순서를 지키는
  `ArrayHashMap`이다. `parseFromSlice` · `stringify`(whitespace 옵션)가 있고, 실패 위치는 호출자가 넘기는
  `Diagnostics`에 담는다.
- TOON 참조 구현(TypeScript)과 공식 구현 목록(Go · .NET · Java 등 4.4, Python 4.2, Rust · Swift 4.1, 커뮤니티 Zig 3.0).

## 결정

- 두 모듈 모두 순수 Cyber(`src/std/json.cy` · `toon.cy`)로 쓴다. `json.zig` · `toon.zig`는 소스를 내주는 바인드만
  한다(`test` 모듈과 같은 꼴). 라이브러리 기본 로더(`compiler.zig` `mods`)와 CLI(`cli.zig`) 양쪽에 등록하고, C API에
  `cl_mod_bind_json` · `cl_mod_bind_toon`을 둔다. 표준 모듈이므로 `deny_raw_ptrs` 예외 목록에도 들어가지만 원시 포인터는
  쓰지 않는다.
- 데이터 모델은 `json.Value` 하나를 두 모듈이 같이 쓴다. 수는 Zig처럼 `int`와 `float`를 나눈다. 자세한 규칙은 아래 "큰
  수 · 고정밀 수"에 있다.
  - 소수부 · 지수가 없고 `int`에 맞으면 `int`다. ID 같은 큰 정수가 2^53을 넘어도 정확하다.
  - 소수부 · 지수가 있으면 `float`다.
  - `int` 범위 밖 정수와 `float` 범위 밖의 수는 원문을 그대로 든 `number`(Zig `number_string`에 해당)로 두어 손실이
    없다.
- 객체는 `json.Object{entries []Entry}`로 삽입 순서를 지킨다(TOON은 키 순서 보존이 MUST). 조회는 선형 탐색이다. 파싱 중
  중복 키 찾기만 16개를 넘으면 임시 `Map[str, int]`를 쓴다. 중복 키는 serde처럼 마지막 값이 이기고 위치는 첫 번째다(TOON
  비엄격과 같다).
- 오류는 Zig `Diagnostics`처럼 호출자가 넘기는 `json.Diag`에 `msg` · `line` · `col` · `pos`를 쓴다. 언어에 오류
  payload가 없기 때문이다(`docs.md` "Errors" 절. 2026-11-24 계획에서도 뺐다, `project_planned_features.md`). 오류 값은
  `error.Syntax`와 `error.Unicode`(UTF-8 아님) 둘뿐이다. 문구는 에이전트가 고칠 수 있게 무엇을 기대했고 무엇을 찾았는지
  말한다.
- 중첩 한도는 256이다(serde 128보다 넉넉하다). 파서가 재귀라 VM 스택을 지키려는 것이다.
- 직렬화의 수는 TOON §2의 정규형을 JSON에도 쓴다(JS `JSON.stringify`와 같다). `1e-6 <= |x| < 1e21`과 0은 지수 없는
  소수로 쓰고 `.0`을 붙이지 않는다. `-0`은 `0`이고, 범위 밖은 `1e-7` · `1e+21`처럼 쓴다. 자릿수는 `f64_fmt`(Zig
  `std.fmt.float.render` decimal, 최단 왕복)의 결과를 잘라 만들어 바인딩을 더하지 않았다. `float` 1.0이 `1`로 나가 다시
  읽으면 `int`가 되지만, `as_float`가 `int`도 받으므로 쓰는 쪽은 같다(serde는 `1.0`을 남긴다. 여기서는 JS · TOON과
  맞췄다).
- 리플렉션 변환 `json.from(x)` · `json.encode(x)`는 serde `Serialize` 대신 `type.info` · `#for` · `meta.access`(core
  `dump_str`과 같은 방식)를 쓴다. `Map`은 `NoCopy`라 borrow로 받고(`json.encode(&map)`), 키는 정해진 출력을 위해
  정렬한다. choice는 serde의 외부 태그 꼴(`"case"`, `{"case": payload}`)이다. 반대 방향은 아래 "`Value` → 타입 역변환"에
  있다.
- `Value`의 동등성은 `Value.eq`로 묻는다(숫자는 값, 객체는 키 순서 무관). `==`는 연산자 메서드로 정의할 수 없고 core
  `@eq`가 choice를 지원하지 않기 때문이다. 문서에는 `== none` 대신 `?else` · `if |x|`를 쓰라고 적었다. core `@eq`에
  choice를 더하는 것은 따로 판단한다(slice `==`의 의미가 먼저 정해져야 한다).
- TOON 인코더는 사양의 형식 선택 순서를 따른다: 원시값 → 빈 배열 → 원시 배열(인라인) → 표(균일 원시 열 또는 중첩 균일
  열, 필드 그룹 `customer{name,country}`) → 키 표(항목 둘 이상, 객체 필드 · 루트 위치) → 목록.
  - 목록 항목 객체는 첫 필드를 하이픈 줄에 둔다. 첫 필드의 범위는 +2, 나머지 필드는 +1이다.
  - 목록 안의 키 없는 배열에는 표를 쓰지 않는다(키 없는 표 머리는 루트에서만 유효).
  - 문자열 · 키 인용은 §7.2 · §7.3 열 가지 조건 그대로다.
  - 사양은 짝 없는 서로게이트의 거부를 MUST로 요구한다. Cyber `str`은 UTF-8 바이트이므로 이것을 "UTF-8이 아닌 문자열"로
    옮겼다. 그래서 `toon.encode`가 `!str`로 `error.Unicode`를 돌려준다. `json.stringify`는 검사하지 않는다.
- TOON 디코더는 줄 준비(BOM · CRLF · 뒤 공백 · 주석 · 빈 줄) 뒤 재귀 하강이다.
  - 헤더 span은 첫 항목부터라 머리와 첫 행 사이의 빈 줄은 허용한다. 열린 span의 바깥쪽 내용 깊이 이상인 줄 앞의 빈 줄은
    엄격 모드에서 오류다.
  - 표 행 판별은 §9.3을 따른다(구분자가 콜론보다 앞이면 행). 키 표에서는 콜론 있는 줄이 모두 행이다.
  - 비엄격 복구 다섯 가지(개수 · 중복 키 · 탭 들여쓰기 · 빈 줄 · 깊이 점프)를 모두 넣었다.
  - 수 토큰은 JSON 수 문법일 때만 수다. `float` 범위를 넘으면(`1e400`) 참조 구현과 달리 문자열이 아니라
    `number`다(사양이 정책 문서화를 요구, 아래 "큰 수 · 고정밀 수").
- 적합성은 공식 fixture로 확인한다. fixture(spec 커밋 `009074d`, 인코드 160 · 디코드 404)를
  `src/test/assets/toon-spec`에 MIT 라이선스와 함께 두고, `modules/toon_spec.cy`가 우리 `json` 모듈로 읽어
  돌린다(564/564). 파일을 읽어야 해서 `os.cy`와 같은 조건(FFI, MSVC · wasm 제외)에서만 돈다. `modules/json.cy` ·
  `modules/toon.cy`는 모든 대상에서 돈다.

## 성능

ReleaseFast에서 1.5 MB JSON(객체 1만 개)의 파싱이 약 0.15초, 직렬화가 약 0.14초다(약 10 MB/s). 에이전트가 다루는 KB 단위
문서에는 충분하다. 더 큰 입력이 필요하면 바이트 스캔(문자열 끝 · 공백)을 Zig 바인딩으로 옮기는 것이 첫 단계다.

## 작업 중 찾은 결함

- F-141(수정): `.?` · `!`로 임시 옵션 · 결과에서 꺼낸 관리 값을 `==`나 `for`가 빌리면 해제되지 않았다.
  `for v['a'].as_array().? |x|`가 JSON 코드의 흔한 꼴이라 같이 고쳤다(`sema.zig` `.unwrap` · `.unwrap_res`에서, move해
  온 결과를 `addressable = false`로).
- F-142(수정): `Int.parse`가 넘침을 검사하지 않았다. 이제 `json.parse_int`와 같이 음수로 누적하며 `error.Overflow`를
  돌려준다.
- F-143(수정): wasm32에서 `str.is_utf8`이 포인터 칸의 위 32비트를 읽어 panic했다. `json.parse`가 입력 검사로 부르면서
  드러났다.

## `Value` → 타입 역변환 (2026-11-15)

`json.to(T, v)` · `json.to(T, v, &diag)`, `json.decode(T, src)` · `json.decode(T, src, &diag)`를 둔다. serde
`Deserialize`의 기본 동작을 따랐다.

- 받는 타입은 `from`과 같다(`Array` · 고정 길이 배열 제외). struct 필드는 있어야 한다(옵션 필드만 없으면 `none`). 필드가
  아닌 멤버는 무시한다(serde 기본, `deny_unknown_fields` 없음). 필드 기본값(`x int = 3`)은 2026-11-22부터 쓴다(아래
  "필드 기본값").
- 수: 정수 타입은 정수 `float`(`3e2`)도 받는다(serde는 거부). 에이전트가 쓴 JSON에 흔하고, 우리 `stringify`가 `1.0`을
  `1`로 쓰는 것과 짝이다. 범위 밖은 `error.Overflow`다(`int.parse`와 같은 이름). 실수 타입은 정수도 받는다.
- 오류는 `error.Type`(다른 종류 · 모르는 case 이름), `error.MissingField`, `error.Overflow`다. `Diag`에 `path` 필드를
  더해 `$.users[1].id` 꼴로 적는다. 경로는 성공 경로에서 만들지 않고, 실패가 올라오면서 앞에 붙인다. 식별자 꼴이 아닌
  키는 `["a b"]`로 적는다.
- struct는 `var res T = undef`에 필드를 하나씩 `@ptr_init`한다. 중간에 실패하면 실패한 필드부터 끝까지 0 값(`zero(T)`,
  받는 타입마다 정의)으로 채워 `res`를 온전하게 만든 뒤 보통처럼 해제한다. `meta.consume`로 버리는 길은 택하지 않았다.
  하위 블록에서 쓸 수 없기 때문이다(move와 같은 규칙, `else` 분기의 consume이 뒤까지 죽은 상태로 남음).
- 컴파일러 제약 둘을 같이 고쳤다.
  - `!else`(식 · 블록 꼴)는 호출이 돌려준 결과에서도 payload를 복사해, `!Map[...]` 같은 `NoCopy` 결과를 쓸 수
    없었다(`!`는 move한다). 이제 소유한 결과면 move한다(`sema.zig` `semaMoveOrCopyResultPayload`).
  - `meta.access(T, name)`의 `T`가 `%T type` 템플릿 인자면
    `Unsupported expansion of compile-time value of type: type`였다. 이제 타입 심볼로 찾는다(`semaAccessExpr3`).
- 아직 컴파일 타임 `#for x |v|`(EvalBuffer 반복)는 `#case` 바로 아래 문장으로 못 쓴다(`for_iter_stmt`).
  `#for 0..n |i|`로 돈다.

## 큰 수 · 고정밀 수 (2026-11-15, 사용자 결정: 안 2)

구현 전에는 소수부 · 지수 없는 수가 `int`에 맞으면 `int`, 나머지는 `float`(가장 가까운 값)였다. 그래서 오류 없이 값이
바뀌었다. `9223372036854775808`은 `9223372036854776000`이 되었고, 17자리를 넘는 소수는 잘렸다. 읽고 다시 쓰면 원문과
달랐다(TOON 인코드도 같다).

다른 구현:
- Go `encoding/json`: `Decoder.UseNumber()`면 수를 `json.Number`(원문 문자열 타입)로 두고 `Int64()` · `Float64()`로
  바꾼다. 기본은 `float64`다.
- Rust `serde_json`: 기본은 `u64` · `i64` · `f64`다. `arbitrary_precision` 기능을 켜면 `Number`가 원문 문자열을 들고
  직렬화도 원문 그대로 한다.
- Zig `std.json`: `Value.number_string`이 있다. `int`에 안 맞는 정수와 `parse_numbers = false`일 때의 모든 수를 원문으로
  둔다.
- Python `json`: `parse_int` · `parse_float` 훅이 있다(`decimal.Decimal`). 기본 `int`는 임의 정밀도라 정수는 손실이
  없다.
- JavaScript `JSON.parse`: 모두 `number`다(손실). TOON 참조 구현도 이것을 따른다.

사용자가 안 2를 골랐다. 고려한 안은 셋이다.

- 안 1: 그대로 두고 문서에 손실을 적는다. 비용은 없지만 거래 ID · 해시 같은 큰 정수를 다루는 에이전트 코드가 조용히
  틀린다.
- 안 2(채택): `Value`에 `case number str`(원문 10진 텍스트)을 더한다. 큰 정수 타입이 std에 없으므로 원문 문자열이 유일한
  무손실 출구다. 규칙은 아래 "구현"에 있다.
- 안 3: 모든 수를 원문으로 둔다(serde `arbitrary_precision`). 가장 정확하지만 `as_int` · 산술마다 파싱이 들어 느리고
  쓰기 번거롭다.

`Value`에 case를 더하면 `Value`를 빠짐없이 `switch`하는 사용자 코드가 깨지므로, `json`이 처음 나가는 0.4.12 전에 넣었다.

### 구현

- `Value.number str`은 원문 텍스트를 그대로 들고, `stringify`도 그대로 쓴다. 사용자가 직접 만들면 JSON 수 문법을 지켜야
  한다(검사하지 않음).
- 파서:
  - 소수부 · 지수 없는 정수가 `int`에 안 맞으면 언제나 `number`다(전에는 `float`으로 근사).
  - 소수 · 지수가 있는 수는 `float`이고, `float` 범위 밖(`1e999`, 전에는 `error.Syntax`)은 `number`다.
  - `ParseOptions{exact: true}`면 소수 · 지수가 있는 수는 모두 `number`다. `int`에 맞는 정수는 `exact`여도
    `int`다(`as_int`가 그대로 쓰이게).
- `fmt_number(text)`는 원문을 `fmt_float`과 같은 꼴(1e-6 <= |x| < 1e21은 지수 없는 소수, 밖은 `d.ddde+N`)로 모든
  자릿수와 함께 쓴다. 문자열 연산만 쓴다. `int`에 안 맞는 지수(`1e99999999999999999999`)는 원문 그대로 둔다. TOON
  인코더와 `number_text()`가 이 함수를 쓴다. `eq`는 한쪽이 `number`면 양쪽의 `number_text()`를 비교한다(`float` 0.1은
  `0.1`, 그 값의 정확한 십진 전개가 아니다).
- 접근자: `as_int`는 `none`(`float`처럼 바꾸지 않음), `as_float`는 가장 가까운 값을 주고 범위 밖이면 `none`이다.
  `kind()`는 `number`다.
- `json.to`: 정수 타입은 `number_text()`가 지수 없는 정수일 때만 받고(`3.0e2`는 300), 넘치면 `error.Overflow`다. 실수
  타입은 근사하고, 범위 밖은 `error.Overflow`다. `str` 타입은 `number`의 원문과 `int` · `float`의 텍스트를 받는다. ID가
  작으면 `int`, 크면 `number`로 읽히므로 `str` 필드가 크기와 관계없이 받을 수 있어야 한다.
- TOON 디코더는 `json.parse_number(t, exact)`를 써서 같은 규칙을 따른다. 옵션은 `DecodeOptions{exact}`다. 참조 구현과
  달리 `1e400`은 문자열이 아니라 수다(사양은 이 정책을 문서화하라고 한다. `toon.cy` 머리 주석과 docs.md에 적음). 공식
  fixture는 그대로 564/564다.

## 남은 일

- core `@eq`의 choice 지원 여부. 결정(2026-11-20, 사용자): 0.5에 넣는다. 넣었다(core `@eq`의 `.choice` 분기, case 비교
  뒤 payload `==`).

## 필드 기본값 (2026-11-22)

`json.to`는 없는 멤버에 필드 기본값을 쓴다(serde `#[serde(default)]`를 필드마다 단 것과 같다). 옵션 필드에 기본값이
있으면, 없는 멤버는 기본값이 되고 `null`은 `none`이 된다.

- meta에 `has_field_default(T, name)`(컴파일 타임 bool)와 `field_default(T, name)`(기본값 식을 부르는 자리에서 검사)를
  더했다. struct 분기는 `#{has_default} and !o.contains(name)`이면 기본값으로, 아니면 전처럼 `field_to`로 채운다. 멤버가
  있을 때 기본값을 미리 만들지 않는다.
- 컴파일러 결함도 같이 고쳤다. 기본값 식이 struct 리터럴을 쓴 청크에서 해석되어 세 가지가 틀렸다.
  - 다른 모듈의 리터럴은 선언 모듈의 private 이름을 못 찾았다('Undeclared variable').
  - 템플릿 struct의 `v T = ...`는 `T`를 못 찾았다.
  - 리터럴을 쓴 함수의 같은 이름 지역 변수가 기본값의 이름을 가렸다(`K := 100` 뒤 `A{}`의 `x int = K`가 100).

  이제 `sema_init.semaFieldDefault`가 struct 심볼의 해석 문맥(`pushSymResolveContext`)을 쌓고,
  `Chunk.hide_locals_below`로 그때까지의 proc 지역 변수를 감춘다(`lookupIdent2`). 기본값 안의 람다는 자기 지역 변수를
  본다. 컴파일 타임 리터럴(`cte`)도 같은 문맥을 쌓는다.

## 엄격한 디코드 (2026-12-31)

`examples/tasks_api.cy`에서 `{"title": 5}`가 제목 `"5"`가 되었다. 기본 규칙(숫자 → `str`, 정수형이 `2.0`을 받음, 모르는
멤버 무시, 두 번 나온 키는 마지막 값)은 남이 쓴 JSON을 읽는 데 맞으므로 두고, 옵션을 더했다.

| | 타입 엄격 | 모르는 멤버 | 두 번 나온 키 |
| --- | --- | --- | --- |
| Rust serde | 기본 엄격(숫자 → 문자열 없음) | 무시, `deny_unknown_fields` | derive한 struct는 오류, map은 마지막 값 |
| Go `encoding/json` | 엄격, `,string` 태그 | 무시, `DisallowUnknownFields` | 마지막 값 |
| pydantic v2 | lax 기본(그래도 숫자 → `str`은 거부), `strict` | 무시, `extra='forbid'` | 마지막 값 |
| Zig `std.json` | 엄격 | 기본 오류, `ignore_unknown_fields` | 기본 오류(`duplicate_field_behavior`) |
| Nim `std/json` `to` | 엄격 | 무시 | 마지막 값 |

- `DecodeOptions{strict bool = false, ignore_unknown bool = true}`. 둘을 나눈 것은 serde · Go · pydantic처럼 "타입이
  틀림"과 "앞으로 생길 멤버"가 다른 결정이어서다. 요청 본문에는 둘 다 켠다.
- `strict`: `str`은 문자열만, 정수형은 분수 · 지수 없이 쓴 수만(`Value.float`이면 거부, 원문이 없어 메시지는 "a number
  with a fraction or an exponent"), `decode`에서 두 번 나온 키는 `error.Syntax`(파서 차이 공격을 막음). 정수 → float는
  모두가 허용하므로 둔다.
- `ignore_unknown: false`: 새 오류 `UnknownField`, `diag.path`는 그 멤버. 오류 집합에 이름이 하나 늘었다(1.0 전이라 바로).
- 파서에는 `ParseOptions.unique_keys`를 더했다. 16개 넘는 객체의 색인을 그대로 쓴다.
- `toon.DecodeOptions.strict`는 기본이 켜짐이고 `json`은 꺼짐이다: TOON은 이 모듈이 처음 읽는 꼴이고, JSON은 남이 쓴
  큰 생태계라 지금의 느슨함에 기대는 코드가 있다.
- Fable 리뷰: 두 번 나온 키를 값보다 먼저 검사해 위치가 키를 가리킨다. 입력이 고른 키는 64바이트를 넘거나 제어 문자 ·
  backtick이 있으면 메시지에 넣지 않는다(`diag.path`가 따옴표로 보여 줌). 다시 쓰는 `Diag`의 `path` · `line` · `col`을
  `parse` · `to`가 지운다. 모르는 멤버 검사가 필드 변환보다 먼저라 빠진 필드보다 이긴다(문서에 적음).
- 확인: `src/test/modules/json_strict.cy`.

## JSONC 옵션 · JSON Lines (2027-01-01)

계획 `docs/specs/2026-12-31-std-node-bun-plan.md` 3.3.

### 비교

| | 주석 · 끝 쉼표 | JSON Lines |
| --- | --- | --- |
| Bun | `Bun.JSONC.parse`(주석 · 끝 쉼표) | `Bun.JSONL.parse`(배열), 조각 단위 파싱 |
| Node | 없음 | 없음(줄 루프) |
| Python | 없음(`commentjson` 등 패키지) | 없음(줄 루프 + `json.loads`) |
| Rust | `serde_jsonc`, `json5` 크레이트 | `serde_json::Deserializer::into_iter`(공백으로 나뉜 값 흐름) |
| Go | `tailscale/hujson`(표준화 뒤 파싱) | `json.Decoder`의 값 흐름 |
| Zig · Nim | 없음 | 없음 |
| VS Code `jsonc-parser` | `allowTrailingComma` 옵션, 주석은 늘 허용 | |

### 정한 것

1. `ParseOptions`와 `DecodeOptions`에 `comments` · `trailing_commas`를 따로 둔다. `json.parse_jsonc` 같은 함수를 따로 두지
   않는다. 둘 다 기본은 끈다. 설정 파일은 `decode`로 읽으므로 `DecodeOptions`에도 둔다.
2. 주석은 `//`(`\n`까지)와 `/* */`(중첩 없음)이다. `//`를 `\r` 단독에서도 끝내면(jsonc-parser) `Diag.line`과
   `parse_lines`가 세는 줄과 어긋나서 `\n`만 본다. 줄 단위에서 `/*`는 그 줄 안에서 닫혀야 한다. 공백이 올 수 있는 곳에만 온다. `/*`가 닫히지 않으면
   `error.Syntax`다. JSON5(따옴표 없는 키, 작은따옴표, `NaN`)는 하지 않는다.
3. 끝 쉼표는 값이나 멤버가 하나 이상 있을 때만이다. `[,]` · `[1,,]` · `{,}`는 여전히 오류다.
4. 옵션 없이 주석이나 끝 쉼표를 만나면 메시지가 그 옵션 이름을 알려 준다.
5. 속도: `skip_ws`는 오류를 돌려주지 않게 두었다. 오류를 돌려주게 하면 `bench/json/roundtrip.cy`가 6.7% 느려졌다. 닫히지
   않은 주석은 `pos`를 `/`에 두고 메시지를 `comment_msg`에 남긴다. 그 `/`에서 바로 실패하는 `fail`이 그 메시지를 쓴다.
   바꾼 뒤 본문 시간은 같다.
6. `parse_lines(src)` · `decode_lines(T, src)`: `\n`으로 나누고(`\r\n`의 `\r`은 공백), 빈 줄과 주석만 있는 줄은
   건너뛴다. 값이 줄을 넘을 수 없다. `diag.line`은 파일의 줄이고, `decode_lines`는 변환 실패에도 그 레코드의 줄을 넣는다.
   메시지는 'the end of input' 대신 'the end of the line'이라고 쓴다.
7. 맨 앞 UTF-8 BOM은 `parse`와 `parse_lines`가 건너뛴다(Windows 편집기, `csv` · `.env`와 같다). 전에는 'found byte
   0xef' 오류였다.
8. 큰 파일용 반복자는 두지 않았다. `io.Scanner(&file).next_line(limit)` 뒤에 줄마다 `json.parse`를 부르면 되고, 줄 길이
   상한도 `next_line`이 맡는다. 매뉴얼에 그 꼴을 적었다. 같은 일을 하는 타입을 하나 더 두지 않으려는 것이다.

### 확인

- behavior 테스트 `modules/json_lines.cy`: 주석 · 끝 쉼표의 허용과 메시지, 닫히지 않은 주석의 열, 빈 쉼표, `decode`의
  두 옵션, `parse_lines`의 `\r\n` · 빈 줄 · 주석 줄, 줄 · 열 · `pos`, UTF-8 오류, `decode_lines`의 변환 실패 줄과 경로,
  `ignore_unknown: false`.
