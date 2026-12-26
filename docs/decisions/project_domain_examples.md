# 범주별 도메인 예제 (2026-12-26)

기존 예제를 두 원칙으로 다시 쓴 버전을 `examples/<범주>/`에 둔다. 원본 `examples/*.cy`는 고치지 않는다(사용자 결정).

- 효과를 드러낸다. Cyber에는 effect system이 없으므로 함수의 매개변수와 `E!T`로 의존과 실패를 나타내고, 순수한 함수와
  화면 · 디스크 · 네트워크 · 시계를 쓰는 함수를 나눈다. 프레임워크나 범용 wrapper는 만들지 않는다.
- 도메인을 먼저 쓴다. 규칙과 불변식은 newtype, choice, 오류 집합, private 필드로 나타낸다. Entity · Repository 같은
  패턴 이름은 도메인에 그런 개념이 있을 때만 쓴다.

## 모양

한 예제는 파일 하나다. 절은 Domain, Reading(글을 도메인 값으로), Words(도메인 값을 글로), Disk나 Network, Program
순서이고, 필요 없는 절은 쓰지 않는다. 앞의 세 절에는 `print` · `os` 호출이 없다. 컴파일러가 이 경계를 검사하지는
않는다. 범주마다 `domain_test.cy`가 도메인 함수를 입출력 없이 시험한다.

파일을 나누지 않은 까닭은 스크립트 하나를 복사해 쓸 수 있어야 하기 때문이다. `ask`나 돈의 표기가 파일마다 되풀이되는
것은 그 대가다. 아래 "std를 병합할 때"의 표가 그 자리를 모은다.

## 고른 기준

도메인 규칙이 있고 효과가 섞여 있던 17개를 먼저 옮겼고(PR 20), Data 예제의 std 개선(PR 19)이 들어온 뒤 6개를 더
옮겼다(`csv_check`, `col_stats`, `table_join`, `table_convert`, `family_tree`, `ip_country`). 나머지는 다음 까닭으로
두었다.

- 바꿀 것이 거의 없다: 순수한 알고리즘과 자료 구조(`sorting`, `sieve`, `lru_cache` 등), 언어 기능 하나를 보이는 예제
  (`hello`, `ffi`, `commands`, `stream_lines`, `monads`, `typed_errors` 등). 여기에 도메인 타입을 씌우면 기계적인 적용이
  된다.
- 알고리즘이나 파서가 중심이다: `json_query`, `text_diff`, `ciphers`, `shortest_path`. 같은 까닭으로 옮기지 않는다.
- 아직 정하지 않았다: `tree_size`(재귀 `s.spawn`을 보이는 것이 핵심이다), `inverted_index`, `coin_flip`(규칙이 적다).

## 원본과의 대조

`task test:examples`(`src/tools/check_domain_examples.py`)가 원본과 새 버전을 같은 인자 · stdin · 파일로 돌려 stdout ·
stderr와 그 순서 · 종료 코드 · 남긴 파일(내용 · 수정 시각 · 권한)을 비교하고 `domain_test.cy`를 돌린다. 경우가 없는 새 예제는 실패로
친다. 포트와 걸린 시간, 알람의 시각은 지우고 비교한다. `task verify`에는 넣지 않았다. behavior test의 "Compile."은 새
파일을 모두 컴파일한다.

대조하지 못하는 것: 터미널에서 다시 묻는 흐름, 알람의 카운트다운, 실제 인터넷의 `whois` · 웹 사이트.

원본과 일부러 다른 점은 여섯이다. 가운데 셋은 원본의 결함이고, 원본은 고치지 않기로 했으므로 새 버전만 바르다.

- `site_checker`와 `port_scanner`는 `spawn` 대신 `scope`의 fiber로 기다린다. 처음에는 아래 마찰의 choice 항목
  때문이었고, 고친 뒤에도 기다리는 일이라 fiber가 맞다.
- `dup_finder`는 읽지 못한 파일을 만날 때마다가 아니라 찾기가 끝난 뒤에 알린다. 도메인 함수가 출력하지 않기 때문이다.
- `mortgage payment 5 100 50`처럼 작은 대출에 이자가 큰 경우 원본은 `.?`에서 panic한다. 새 버전은 갚지 못하는 까닭을
  알리고 종료 코드 1로 끝난다.
- `alarm -1:30`을 원본은 '`-1:30` does not happen on the local clock today or tomorrow.'라고 한다. 새 버전의 `Clock`은
  음수를 받지 않아 시각의 꼴이 아니라고 한다.
- `csv_check`의 원본은 `int`와 `float` 열에서 `pattern`과 `one_of`를 검사하지 않는다. 머리 주석은 모든 종류에 적용한다고
  적었지만 `check_cell`이 범위만 보고 돌아온다. 새 버전은 적은 대로 검사한다. 대조 경우에는 이 조합을 넣지 않았고
  `data/domain_test.cy`가 시험한다.

- `ip_country`는 캐시에서 읽은 범위도 정렬하고 이웃을 합치며 나라 코드를 검사한다. `Registrations`가 언제나 정렬되어
  있다는 약속을 지키기 위해서다. 원본이 쓴 캐시에서는 결과가 같다. 손으로 고친 캐시에서만 달라진다. 틀린 나라 코드가 있으면
  원본은 그대로 쓰고 새 버전은 다시 내려받는다. 범위 13만 개의 캐시에서 조회가 0.23초에서 0.36초가 된다.

대조할 때 `HOME`을 실행마다의 디렉터리로 바꿔 사용자의 캐시를 읽지 않는다. `ip_country`의 다운로드가 실패하는 경로는
네트워크를 막고 손으로 견주었다(2026-12-26). `Delivery`로 옮긴 뒤에는 로컬 서버로 성공 · 404 · 범위 없는 파일 ·
UTF-8이 아닌 파일 · 연결 거절을 견주었고 출력과 캐시가 원본과 같았다.

## std를 병합할 때

다른 세션이 예제에 필요한 표준 라이브러리를 고치고 있다(2026-12-26). 이 브랜치에서는 그 내용을 볼 수 없었으므로 이름을
미리 짐작하지 않고, 바꿀 만한 자리만 모은다. 이 브랜치는 `src/std`와 `src/builtins`를 고치지 않는다.

| 손으로 쓴 것 | 있는 곳 | std에 생기면 |
| --- | --- | --- |
| 맞는 답이 나올 때까지 묻기(`read`, `read_amount`, `read_wait`) | `money/tax` · `change` · `mortgage`, `measure/units` · `distance` · `alarm` | 여섯 함수를 지운다 |
| 센트를 돈으로 쓰기(`Cents.text`) | `money/tax` · `change` · `mortgage` · `vending_machine`, `records/library` | 고정 소수점 표기나 `Decimal`로 바꾼다 |
| 고정 소수점 읽기(`parse_fixed`, `Amount.parse`) | `money/tax` · `change` | `Decimal`의 parse로 바꾼다 |
| 바이트 크기의 표기(`size`, `size_text`) | `files/copy_tree`(KiB), `data/log_stats`(KB) | 단위가 둘이라 둘 다 되는지 본다 |
| 백분위수(`percentile`) | `data/log_stats` | nearest rank인지 확인한다. 보간하면 출력이 달라진다 |
| 오류를 모으는 디렉터리 순회 | `files/dup_finder` · `copy_tree` | 순회가 오류 뒤에 이어지는지 본다 |
| 실패를 기대하는 `eq_err` | `domain_test.cy` 넷(`money` · `records` · `measure` · `network`) | `test`의 함수로 바꾼다 |

PR 19(`project_example_friction_std.md`)는 병합했다. `records/library`의 `find`는 `index_by`로, `files/bulk_rename`의
`is_name`은 `any`로 옮겼다. `float.parse`가 십진수만 읽게 된 것과 `float.fmt`의 지수는 원본과 새 버전에 같이 걸려 대조가
그대로 통과한다. `units 1e10 m m`처럼 큰 값의 출력은 두 버전에서 함께 바뀐다.

순서:

1. master를 이 브랜치에 병합한다. 겹칠 수 있는 파일은 `src/behavior_test.zig`("Compile." 목록), `Taskfile.yml`,
   `examples/README.md`, `docs/releases/unreleased.md`, `docs/decisions/INDEX.md`, `HANDOFF.md`이고, 모두 줄을 더한 것이라 양쪽을
   남기면 된다.
2. `task build:release` 뒤 `task test:examples`를 돌린다. 병합만으로 실패하면 std의 동작이 바뀐 것이다. 원본과 새
   버전이 같이 바뀌면 대조에는 드러나지 않으므로 `domain_test.cy`의 결과도 본다.
3. 표를 한 줄씩 옮기고 그때마다 `task test:examples -- <범주>/<이름>`을 돌린다. 옮긴 줄은 지운다.
4. 그 세션이 원본 예제의 출력을 고쳤으면 새 버전도 같은 커밋에서 맞춘다.

## 마찰 (언어 · std 세션에 넘김)

- (2026-12-26 고침) `const` 안에 newtype을 쓸 수 없었다. `const One = Cents{5}`와 표의 `c: Cents{5}`는 'This
  compile-time expression is not supported: `init_expr`.', `{5}`는 `init_lit`이었다. `cte.evalInitTuple`이 tuple을 만들고,
  고정 배열은 원소를 먼저 평가해 오류 뒤에 배열이 남지 않는다. `tax`의 세율 표와 `change`의 화폐 표가 이제 `Rate` ·
  `Cents`를 담는다. `library`의 연체료, `mortgage`의 최장 기간, `port_scanner`의 서비스 표, `distance`의 지구 반지름 ·
  도시 · 단위 표도 같다. 표의 리터럴은 `Port.of`나 `Point.at`의 검사를 거치지 않으므로 표를 쓰는 사람이 맞춘다.
- (2026-12-26 고침) payload에 `str` · 슬라이스나 그것을 가진 구조체가 있는 choice는 `spawn`의 결과가 되지 못했다
  ('Expected sendable: `A`. ...'). `core.cy`의 `@sendable`이 choice를 case마다(`@sendable_cases`), `@send`가 payload마다
  보낸다. `site_checker`와 `port_scanner`는 기다리는 일이라 fiber를 그대로 둔다. `ip_country`는 내려받은 파일을 그
  스레드에서 읽고 결과를 `Delivery`로 돌려준다. 파일 다섯에 범위 30만 개를 로컬 서버에서 받을 때 1.20초(원본)가
  0.79초다(한 번 잰 값).
- `s.start`는 future를 돌려주지 않는다. 결과를 모으려면 `^[]T`에 직접 적어야 한다. `s.spawn`은 future를 준다.
- `test`에 오류를 기대하는 함수가 없다.
- 오류 집합에는 값이 딸리지 않는다. 줄 번호나 셀을 알려야 하는 실패는 `TableRead`, `SchemaRead`처럼 결과와 실수를 case로
  둔 choice를 예제마다 새로 만들고, `!`로 넘길 수 없어 `switch`로 받는다. 둘째 묶음 6개 가운데 5개가 그렇다.
- `NoCopy` payload(`Map`을 가진 구조체 등)는 choice에서 꺼낼 수 없다. 임시 값의 `switch`에서 `case .tree |t|`도 'Cannot
  copy `Tree`: ...'다. 옵션의 `if` 캡처는 옮겨 준다. `|&t|`로 빌려 쓰면 되지만 함수가 돌려줄 수는 없다.
- `if` 식에는 캡처가 없다(`if (o |x|) f(x) else y`는 'Expected `)`.'). 문장으로 풀어 쓴다.
- 초기화 리터럴의 필드 값에 `x() !else return none`을 쓰고 쉼표를 붙이면 'A function returns one value. ...'다. 쉼표가
  `return`의 두 번째 값으로 읽힌다. 괄호로 싸거나 먼저 변수에 담는다.
