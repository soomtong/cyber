# 원소 읽기(`first` · `get` · `count`), enum 값의 `name()`, `parse_args`의 `--`와 모르는 옵션 (2026-12-13)

상태: 구현됨. 사용자 결정(2026-12-13, 열린 항목 논의에서 "순서 제안대로 진행")에 따른 묶음이다. 후보는
`project_enum_from_name.md` 끝(Classes 리뷰)과 `project_os_files.md` 끝(Files 예제)에서 모았다.

## 비교

- 끝 원소: Rust `first()` · `last()`는 `Option`, Swift `first` · `last`는 옵션이다. Kotlin `first()`는 예외이고
  `firstOrNull()`이 따로 있다. Python은 `xs[0]` · `xs[-1]`이 `IndexError`다. Cyber의 `last()`는 이미 panic이었다.
- 범위 밖이면 없음: Rust `get(i) -> Option`, Kotlin `getOrNull(i)`가 있다. Python · Go · Zig · Nim에는 없다(길이 검사).
- 조건 세기: Rust `iter().filter(p).count()`, Nim `sequtils.countIt`, Python `sum(1 for x in xs if p(x))`를 쓴다. Go ·
  Zig에는 없다.
- enum 이름: Rust strum `AsRefStr`, Zig `@tagName`, Nim `$e`, Python `e.name`.
- 인자 파서의 모르는 옵션: Python `argparse`는 사용법과 오류를 찍고 종료 코드 2로 끝난다. Go `flag`(`ExitOnError`)와
  Rust clap도 2다. Nim `parseopt`는 모르는 옵션을 그대로 넘긴다. 앞의 셋은 모두 `--`를 옵션의 끝으로 본다. 음수의 경우,
  `argparse`는 숫자처럼 보이는 옵션이 없으면 `-5`를 위치 인자로 본다.

## 결정

1. `first()`는 `last()`처럼 빈 목록에서 panic한다(`xs[0]`과 같은 뜻). 옵션이 필요하면 `get(0)`을 쓴다. 두 이름을 옵션과
   panic으로 갈라 두려면 `last()`를 깨야 하고, `get(i)` 하나로 옵션 읽기가 모두 된다.
2. `get(i) -> ?T`: 음수와 `len()` 이상은 `none`이다(Python식 음수 인덱스 없음). `Slice` · `Array` · `[&]T` ·
   `[&const]T`에 두었다. `last()`가 없던 span 둘에도 `first()` · `last()`를 더했다. 복사할 수 없는 원소(`Array`)는
   `#[cond]`로 빠진다.
3. `count(pred)`: 조건은 `fn(T) -> bool`로 받는다. 복사할 수 없는 원소는 `fn(&T) -> bool`로 받는다(`Span` · `Array`).
   `sort_by_key`의 두 꼴과 같다. `str.count()`(rune 수) · `count(needle)`과 이름이 겹치지만 수신자가 다르다.
4. enum 값의 `e.name()`: `EnumFns[E] :: name(e E)`로 두었고, 메서드 호출이 수신자를 첫 인자로 넘긴다. enum이 `name`을
   선언하면 그쪽이 먼저고(매뉴얼의 `Base.name()` 예), `name`이라는 case가 있으면 case가 먼저다. `str(e)`는 그대로
   `Fruit.kiwi`다.
5. `os.parse_args`:
   - `--` 뒤는 모두 `rest`로 간다(그 뒤의 `--`도 그대로). `--` 자체는 빠진다.
   - `-` 하나, 빈 인자, `float.parse`가 읽는 수(`-5` · `-.5` · `-1e3`)는 인자다. `opts`가 그 이름(`'6'`)을 가지면
     옵션이다.
   - 그 밖의 모르는 `-x`는 stderr에 'Unknown option `-x`. Options: -min, -dry. Put `--` before arguments that start with
     `-`.'를 찍고 종료 코드 2로 끝난다. 깨지는 변경이다. 전에는 조용히 `rest`로 갔다.
   - 반환형을 `!ArgsResult`로 바꾸는 안은 버렸다. 모든 호출이 `!`을 붙여야 하고, 오류 이름만으로는 어떤 옵션인지 말하지
     못한다.
   - 오류 문구의 인자는 `escape()`로 찍는다. `--min=3`처럼 GNU 꼴로 쓴 아는 옵션에는 'Write `-min` with one hyphen.'을
     준다.
   - `parse_args(opts, cmd_args)` overload는 프로그램 인자 대신 주어진 목록을 읽는다(Python `parse_args(args)`, Go
     `FlagSet.Parse`). 시험과 하위 명령에 쓴다.
   - `src/tools/cbindgen.cy`의 `-clang <arg>` 넘기기는 `-clang=<arg>`(되풀이 가능, `get_all`)로 바꿨다.

## 남은 것

- (리뷰) 내장 `name()`은 trait 요구(`fn name() -> str`)를 채우지 못하고, payload 있는 enum(choice)에는 없다. 제네릭의
  `T.name(e)`는 `T.from_name(s)`처럼 'A compile-time value of the type `type` cannot be expanded here.' 오류다(기존
  `EnumFns` 조회 한계, `e.name()`은 된다). enum이 선언한 `name`은 시그니처와 상관없이 내장 것을 가린다.
- (리뷰) 모르는 옵션에서 스크립트가 자기 Usage를 찍을 기회가 없다. 종료 코드 2 경로는 behavior 시험으로 보지
  못한다(프로세스를 끝낸다).

- `parse_args`의 `--name`(GNU 꼴 긴 옵션)은 이름이 `-name`이 되어 모르는 옵션이다. 지금 규칙은 한 개 하이픈뿐이다.
- 사용법(usage) 문구 생성, 옵션 설명, 타입 변환(`-min=3`을 `int`로)은 없다. 필요해지면 `args` 모듈의 후보다.
- `rest[0]`이 스크립트 경로라 위치 인자는 `rest[1..]`이다(그대로 둠).
