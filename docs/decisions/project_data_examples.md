# Data 예제 2차 (2026-12-26)

Data 범주의 1차(`table_convert` · `log_stats` · `table_join`, 2026-12-22) 뒤에 넷을 더한다. 사용자 결정(2026-12-26):
`text_diff` · `json_query` · `csv_check` · `col_stats`를 모두 만들고, 컴파일러와 런타임은 고치지 않는다. 언어 개선은 다른
세션이 하고 있어서다. 예제를 쓰다 걸린 곳은 우회하고 아래 "마찰"에 모아 그 세션에 넘긴다. 등록부의 N 번호는 두 세션이
겹치지 않도록 여기서 매기지 않는다.

작업은 worktree `.claude/worktrees/data-examples`(브랜치 `data-examples`)에서 한다. 예제마다 매뉴얼 절,
`behavior_test.zig`의 `compileCase`, `examples/README.md` 한 줄, `unreleased.md` 항목, Fable 리뷰를 함께 한다.

## 예제

| 예제 | 대신하는 것 | 확인 |
| --- | --- | --- |
| `text_diff.cy` | `diff -u`, Python `difflib.unified_diff` | 무작위 2,600쌍: 출력을 `patch`로 되돌려 새 파일과 같고, 바뀐 줄 수가 LCS로 센 최소와 같고, 바뀐 묶음마다 `-`가 `+`보다 앞이다. 손으로 만든 사례는 macOS `diff -u` · `-b -i -U1`과 같다 |
| `json_query.cy` | `jq`의 부분집합 | jq 1.8.2와 필터 60여 개(경로 · 슬라이스 · 비교 · 객체 · 함수 · 오류)를 `-c`, 들여쓰기, `-r`로 대조해 출력과 성공 · 실패가 같다. Fable 리뷰의 필터 약 400개에서 남은 차이는 지원하지 않는 문법(`//`, `?`, `as`, `..`, `+`, 끝 쉼표, 보간, 문자열 안의 날 탭 · 줄바꿈 등)과 수의 표기다. jq 1.8은 수의 원문을 지켜 `1e3`을 `1E+3`, `1.0`을 `1.0`으로 쓰고 `1.0`과 `1`을 정렬에서 가르지만, 예제는 `json`이 읽은 값으로 쓴다. 2^53을 넘는 `int`의 `add`는 예제가 정확한 `int`를 낸다. 동작의 차이 하나는 머리 주석에 적었다: jq는 실행 오류 뒤에도 다음 입력으로 가지만, 예제는 첫 오류에서 멈춘다(입력을 다 읽은 뒤에 필터를 돌리고, 결과를 오류 반환 대신 `os.exit`로 끝내므로). 오류 문구도 다르다 |
| `csv_check.cy` | 스키마 검사기(Python `pandera` · `frictionless`의 작은 몫) | 같은 규칙의 Python 참조 구현과 무작위 표 150개에서 문제의 (행, 열) 목록과 종료 코드가 같다 |
| `col_stats.cy` | `datamash`, pandas `describe` | Python `statistics`(`fmean` · `stdev` · `quantiles(method='inclusive')`)와 무작위 표 300개에서 개수 · 빈 칸 · 통계가 같다(유효 숫자 10자리로 찍고 상대 오차 1e-8로 비교). 히스토그램의 칸별 개수는 같은 규칙의 Python 계산과 같다 |

### text_diff의 탐색

처음에는 Myers의 기본형(라운드마다 `v`를 `trace`에 복사)으로 썼다. Fable 리뷰가 빈 파일 대 20,000줄에서 13초 · 5 GB,
전혀 다른 8,000줄 둘에서 10초 · 3.2 GB를 쟀다. d² 메모리가 원인이다. 두 가지로 고쳤다.

- 논문 4b절의 선형 공간 변형(양쪽 끝에서 탐색해 가운데 snake를 찾고 앞뒤 상자를 재귀로): 메모리가 줄 수에 비례한다.
- 다른 파일에 없는 줄은 남을 수 없으므로 탐색 전에 뺀다(GNU diff의 discard와 같은 생각). LCS가 그대로라 최소성은
  지킨다. 남는 줄끼리의 짝만 탐색이 주고, 짝 사이는 지우기 뒤에 더하기로 채우므로 `diff`처럼 `-`가 앞에 온다.

결과(ReleaseSafe, M 시리즈 Mac): 빈 파일 대 20,000줄 0.06초, 전혀 다른 8,000줄 둘 0.05초, 50,000줄 중 300줄 변경
0.09초, 모두 30 MB 아래. 같은 줄을 다른 순서로 가진 파일은 여전히 O((n + m) · d)라 4,000줄과 그 역순이 3초다. GNU diff는
이런 경우 비용 한도를 넘으면 최소성을 포기하는 경험칙을 쓴다. 예제는 최소성을 지키고 주석에 한계를 적었다.

## 마찰 (언어 세션에 넘김)

- 필드 이름 `case`: `type R:` 안의 `case bool = false`가 'Expected the end of the line or file, found case_k.'다. 예약어라는
  말이 없고 토큰 이름(`case_k`)이 그대로 나온다. `ignore_case`로 피했다.
- 보간이 든 문자열 상수: `const X = '''a %{y}'''`가 'This compile-time expression is not supported: `stringt_multi`.'다.
  상수는 보간할 수 없다는 것과 raw 리터럴(```` ``` ````)을 쓰라는 말이 있으면 좋다. 매뉴얼("Raw string literal")에 raw로
  쓰라고 적었다.
- `!else |err| fail(...)`: 같은 줄에는 `return` · `break` · `continue`만 오고, `never`를 돌려주는 함수 호출은 오지 못한다
  ('Expected `:`. `!else |e|` takes a block, ...'). `?else fail(...)`과 `!else fail(...)`(캡처 없이)은 되므로 캡처가 있을
  때만 블록을 써야 하는 셈이다. `never` 호출도 같은 줄에 받으면 오류 처리 한 줄이 짧아진다.
- `csv.parse`가 행마다 줄 번호를 주지 않는다. 안에서는 `read_rows`가 `lines`를 모으지만 밖에 내놓지 않는다. 여러 줄 칸이
  있으면 행 번호와 줄 번호가 다르고, 빈 줄은 건너뛰므로 스프레드시트의 행 번호와도 다르다. 검사기는 머리 줄을 1로 두고
  빈 줄을 세지 않는다. 열이 하나인 표에서는 빈 줄이 빈 칸인데 건너뛰므로 `required`가 잡지 못한다(Fable 리뷰). `parse`에 줄
  번호를 돌려주는 판(`csv.parse_lines`나 `Diag`류 출력)이 있으면 편집기 위치로 바로 갈 수 있다. 해결: `csv.parse_rows`와
  `Options.keep_blank`(`project_example_friction_std.md`). csv_check는 줄 번호로 알리고 열이 하나면 빈 줄을 빈 칸으로 본다.
- `[]T`에 술어로 찾는 `index_by` · `any`가 없어 `count(|c| ...) > 0`으로 썼다. 끝까지 세므로 찾는 용도로는 낭비다. 해결: `any` · `all` · `index_by`.
- 표시 폭을 재는 함수가 std에 없다. `str.count()`는 코드 포인트를 세므로 한글 같은 전각 문자가 든 칸은 표에서 열이 어긋난다
  (col_stats, Fable 리뷰). `term`에 `display_width`(East Asian Width) 같은 것이 있으면 표를 그리는 예제가 모두 쓸 수 있다. 해결:
  `term.display_width`, col_stats가 쓴다.
- `float.fmt({digits: n})`에 지수 표기가 없어 아주 큰 수가 수백 자리로 찍힌다. col_stats는 10^15 이상을 손으로 `1.5e+20`처럼
  쓴다. `float.parse`가 Cyber 리터럴 꼴(`1_000`, `0x10`, `0x1p3`)도 받아서, 표의 칸을 읽을 때는 `_`와 `x`를 따로 걸러야 한다. 해결: `fmt`의 `exp`와 `digits`의 자동 지수, `float.parse`는 10진만
  받는다. 두 예제의 우회를 걷었다.
- `str.trim(delim str)`은 문자 집합이 아니라 문자열 하나를 벗긴다. Python의 `strip('0123456789')`처럼 쓰려다 틀렸다.
