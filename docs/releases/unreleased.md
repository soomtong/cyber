# 0.5.4 이후 변경 (미릴리스)

0.5.4(2026-11-30) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.


## `error` set 타입 (2026-11-30)

호환성: 깨지는 변경. 컴파일되던 일부 코드가 컴파일 오류가 된다.

- `type E error:`로 오류 이름의 집합을 선언하고(`case Name` 줄), 결과 타입에 `E!T`로 붙인다. 집합은 정적 정보뿐이라
  `E!T`의 레이아웃 · 런타임 값은 `!T`와 같다. `A || B`는 두 집합의 합이고(같은 이름은 하나, 원소가 같은 집합은 같은 타입),
  별칭(`type LoadError = FsError || ParseError`)이나 괄호(`(A || B)!T`)로 쓴다. 괄호 없는 `A || B!T`는 괄호를 쓰라는 오류다.
- 암시 변환: `E` → `error`, 부분집합 `E1` → `E2`, `E1!T` → `E2!T`, `E!T` → `!T`. 거꾸로(`error` → `E`, `!T` → `E!T`)는
  'Expected `FsError!int`, got `!int`. An open `error` can hold any name ...' 오류다.
- 검사: `E!T` 함수의 `return error.X`는 X ∈ E, `f()!`의 전파는 `f`의 집합 ⊆ E(열린 `!U`면 오류), `err == error.X`는 X가 `err`의
  집합에 있어야 한다(오타 차단: '`error.NotFoud` is not in the error set `FsError`, so the comparison is always false. Did you mean
  `error.NotFound`? ...'). 집합 타입의 `switch`는 모든 이름을 다루면 `else`가 필요 없고, 빠진 이름이 있으면 그 이름을 대는 오류다.
- `!else |err|`의 `err`는 결과의 집합 타입, `try ... else |err|`의 `err`는 본문 `!`들의 집합의 합(하나라도 열린 결과면 `error`).
- 그대로: 선언된 함수의 집합은 추론하지 않고, 식 람다는 열린 `!U`를 추론한다(본문이 `E!U`여도). 함수 타입 · trait 메서드는
  집합까지 같아야 맞는다. 제네릭 `%T`는 집합 값을 `error`로 받는다.
- 표준: `int.parse` → `ParseIntError!Self`(`InvalidCharacter`, `Overflow`), `float.parse` → `ParseFloatError!Self`,
  `str.from_utf8` → `Utf8Error!str`, `meta.enum_from_int` → `EnumValueError!T`, `cy.eval` → `cy.EvalError!Object`.
  이 함수들의 오류와 집합에 없는 이름을 비교하던 분기(원래 죽은 코드)는 이제 컴파일 오류다.
- `Result` 템플릿의 파라미터가 둘이 됐다(`Result[T, E]`, `!T`는 `Result[T, error]`). `Result[int]`로 직접 쓰던 코드는
  `Result[int, error]`나 `!int`로 고친다.
- 다른 모듈의 집합은 메시지와 `type.name`에서 모듈 이름과 함께 나온다(`json.ParseError`, `os.Error`,
  `(ConfigError || json.Error)!int`). 별칭이 이름 붙인 합은 그 별칭으로 나온다(`os.CmdError`). 고칠 수 없는 집합에 이름이 빠진 전파 오류는 합을 쓴 반환 타입이나 `!else |err|`를 권한다.
- `E!T`의 `unwrap()`이 컴파일 오류이던 것, `unwrap_error()`가 열린 `error`를 돌려주던 것, 집합 값이 `?error`로 변환되지
  않던 것을 고쳤다.
- 리뷰 반영: 값 뒤의 `!`는 언제나 언랩이다(`h()!%2`, `g()!?else 'd'`가 0.5.4처럼 다시 된다). `E![N]T`를 읽는다. 집합 ·
  enum `switch`의 case 값이 제어와 타입이 다르면(`case B.Z`, `case 1`, 다른 enum의 case) 컴파일 오류다(전에는 컴파일러
  panic). 비교와 `if` 식은 두 집합 · 결과를 넓은 타입으로 맞추고, 리터럴은 어느 쪽에 있어도 이름 검사를 한다. `?E`에
  `error.X`가 된다. 오류 값은 payload 타입이 집합이어도(`B!A`) 언제나 오류 case다. `Result[int, str]`과 `type E[T Any] error:`는 오류다.
- 결정과 구현 안내는 `docs/decisions/project_error_sets.md`.

## 표준 모듈의 error set (2026-11-30)

호환성: 깨지는 변경. 아래 함수의 오류를 그 집합에 없는 이름과 비교하면(원래 늘 거짓이던 분기) 컴파일 오류다. 닫힌 집합을 돌려주는
사용자 함수에서 이 함수들을 `!`로 넘기려면 그 집합에 해당 이름이 있어야 한다. 열린 `!T` 함수 안의 `!`는 그대로 동작한다.

- `os`: OS 호출은 고정 어휘 21개의 `os.Error`를 돌려준다. 파일 · 디렉터리 · 환경(`open_file`, `create_file`, `read_file_bytes`,
  `write_file`, `cwd`, `chdir`, `remove_file`, `open_dir`, `resolve_path`, `sleep`, `set_env` 등), `File` · `Dir`의 메서드,
  stdin 읽기(`read_line`, `input`, `read_password`, `read_stdin`, `stdin_lines`). `os.read_file`은 `(Utf8Error || os.Error)!str`.
  `os.from_errno` · `os.from_win32_error` · `os.last_error`는 `error` 대신 `os.Error` 값을 돌려준다.
- `os` 명령: `os.OutputError`(`TooBig`), `os.ExitError`(`ExitStatus`), `os.CmdError` = `os.Error || os.OutputError`,
  `os.RunError` = `os.CmdError || os.ExitError`. `Cmd.run` · `Cmd.read` · `Process.wait`는 `os.RunError`, `Cmd.run_status` ·
  `Cmd.start` · `Cmd.detach` · `Process.read_line` · `read_all` · `wait_code` · `Process.lines()`의 반복은 `os.CmdError`.
- `os`에서 열린 채로 남은 것: `File.read(buf [&]byte)` · `File.write(buf [&]byte)`는 `io.Reader` · `io.Writer` 구현이라 `!int`다
  (함수 타입 · trait 메서드는 집합까지 같아야 한다). os 함수를 `fn(...) -> !T` 타입의 값으로 넘기던 코드도 같은 이유로 맞지 않게 된다.
- 옛 이름: `os` 함수의 오류를 `error.FileNotFound` · `error.Closed`와 비교하던 코드는 컴파일 오류이고 `error.NotFound`를 제안한다.
- `json`: `json.parse` → `json.ParseError`(`Syntax`, `Unicode`), `json.to` → `json.ConvertError`(`Type`, `MissingField`,
  `Overflow`), `json.decode` → `json.Error`(다섯 이름 전부).
- `toon`: `toon.encode` → `toon.EncodeError`(`Unicode`, `Range`), `toon.decode` · `toon.from_json` · `toon.to_json` →
  `toon.Error`(`Syntax`, `Unicode`, `Range`).
- `regex`: `regex.compile` → `regex.Error`(`Syntax`, `TooBig`).
- `peg`: `peg.compile` → `peg.Error`(`Syntax`, `TooBig`), `Peg.parse` → `peg.ParseError`(`NoMatch`, `TooDeep`, `TooBig`).
  둘 다 하는 함수는 `(peg.Error || peg.ParseError)!T`로 선언한다.
- `time`: `time.RangeError`(`Range`: `date`, `datetime`, `unix`, `add` 계열, `to_offset`, `Date.at` 등), `time.FormatError`
  (`format`), `time.ParseError`(`Syntax`, `Range`: `parse`, `parse_date`, `parse_duration`, `parse_offset`), `parse_format`은
  `(time.ParseError || time.FormatError)`, `time.ZoneError`(`NotFound`, `Syntax`: `zone`, `local`, `zone_from_tzif`,
  `zone_from_posix`), `time.DisambiguationError`(`Ambiguous`, `Skipped`: `Disambiguation`을 받는 `Zone.datetime`은
  `(time.RangeError || time.DisambiguationError)`), `time.ZonedParseError`(`Syntax`, `Range`, `NotFound`, `Conflict`:
  `parse_zoned`). `time.RangeError` ⊆ `time.ParseError`라 파싱 뒤 날짜 산술을 하는 함수는 `time.ParseError` 하나로 선언할 수 있다.
- `Result.unwrap_error()`는 `E!T`에서 집합 `E`의 값을 돌려준다(열린 `!T`는 그대로 `error`).
- 바뀌지 않은 모듈: `io`(`Reader` · `Writer`가 구현마다 오류가 달라 열린 결과, `Scanner`는 콜백의 오류를 넘김), `random` ·
  `math` · `test` · `path` · `cli`(결과를 돌려주는 공개 함수가 없음).
