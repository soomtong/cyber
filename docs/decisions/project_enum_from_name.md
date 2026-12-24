# `E.from_name`, 키워드 case, 시간 타입의 `Display` (2026-12-04)

상태: 구현됨. 사용자 지시(2026-12-04, "예제는 우아하게, Pythonic하게 못나지 않게, 구현 뒤 Fable 서브 에이전트 리뷰")에서
나온 변경이다.

## 계기

Classes 예제가 명령(`list`, `insert` ...), 도형 종류, 성별, 로그 동작을 문자열 `switch`로 다뤘다. 문자열에서 enum으로 가는
길이 없어 각 예제가 `parse_action` 같은 표를 손으로 적었다. Fable 리뷰는 `return`이 키워드라 `Action`의 case가 못 된다는
문서와 달리 선언은 되고 dot 리터럴 · `switch`에서만 막힌다는 점, `time.Date`가 `Date{days=20514}`로 찍혀 `.format()`이
여기저기 붙는다는 점을 짚었다.

## 비교

- Zig: `std.meta.stringToEnum(T, s) ?T`. 선언 이름 그대로.
- Rust: 표준에 없고 strum의 `#[derive(EnumString)]`(`FromStr`). 키워드는 `r#return`.
- Nim: `parseEnum[T](s)`는 없으면 `ValueError`, `parseEnum(s, default)`. 스타일 무시 비교.
- Python: `E[name]`은 `KeyError`, `E(value)`는 값으로.
- 시간 타입의 출력: Python `str(date)`는 ISO, Rust chrono `Display`, Go `Time.String()`.

## 결정

- 모든 enum에 `E.from_name(name str) -> ?E`(Zig처럼 옵션, 선언 이름 그대로 비교, 대소문자 구분). `EnumFns`에 있어
  enum이 같은 이름을 선언하면 그쪽이 먼저다. choice(payload 있는 case)에는 없다.
- 키워드 이름의 case는 backtick으로 선언하고(`case `return``) dot 리터럴 `.`return``과 `Action.`return``에서도 backtick으로
  쓴다. `from_name('return')`은 backtick 없는 이름. `ast.Literal.as_dot_infer_name`이 backtick을 벗기고, `cte`의 접근식이
  raw string 이름을 받는다.
- `time`의 `Time` · `DateTime` · `Date` · `Duration`이 `with Display`이고 `text()`는 `format()`이다. 깨지는 변경:
  `str(d)`가 레코드 꼴에서 ISO 텍스트가 된다.

## 한계 · 남은 것

- case 이름이 `from_name`이나 `cases`이면 `E.from_name(...)`이 'A symbol of this kind cannot be called: `enum_case`.'다(문구가 원인을
  말하지 않는다).
- 사용자 `fn E :: from_name(n int)`이 있으면 한 글자 리터럴 `E.from_name('x')`가 rune으로 추론되어 그 함수가 불린다.
- (2026-12-13 `e.name()`, `project_seq_access_args.md`) 이름 → case는 생겼지만 case → 이름은 `meta.enum_name(c)`뿐이다(`str(e)`는 `Kind.circle`).
- 리뷰가 낸 std 후보(정하지 않음): 한 번 자르는 `str.split_once` 류(익명 튜플이 없어 반환형이 문제), 범위 밖이면 `none`인
  `xs.first()` · `xs.get(i)`(2026-12-13 `get(i)`, `first()`는 panic), `str.strip_prefix(p) -> ?str`, 조건 세기 `count(pred)`(2026-12-13 구현).
