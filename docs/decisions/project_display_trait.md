# `Display` trait: 사용자 타입의 글꼴 (2026-11-28)

상태: 구현됨. 사용자 결정(2026-11-28): "권고대로 진행해, 이름은 text()로".

## 계기

사용자 타입이 `str(x)` · `print` · `%{}` · `join`에서 자기 글꼴을 정할 수 없어 예제가 두 번 따로 함수를 썼다. Prime
Factorization(`examples/prime_factors.cy`)의 `product_text`(`Factor`를 `2^3`으로)와 Complex Number Algebra(`examples/complex.cy`)의
`text()` 메서드를 매번 부른 것. 이 경로는 모두 core.cy의 `to_print_string`(보간 · `print`)과 `str :: @init`(`str(x)`, `Slice.join`)을
거치고, struct는 `Point{x=1, y=2}` 꼴로만 찍혔다(`project_print_string.md`).

## 비교

- Rust: `std::fmt::Display` trait을 `impl`로 명시한다. `fmt(&self, f: &mut Formatter) -> fmt::Result`로 writer에 쓰고, `to_string()`은
  blanket impl. 필드를 보이는 `Debug`(`{:?}`, `#[derive]`)와 나뉜다. `Box<T>` · `&T`는 안쪽에 위임한다.
- Go: `fmt.Stringer`(`String() string`) interface. 구조적이라 메서드만 있으면 `%v` · `Println`이 부른다. 필드는 `%+v`.
- Python: `__str__`(`print`, `str()`)과 `__repr__`(REPL, 컨테이너 안). 컨테이너 안 원소는 `repr`이다.
- Zig 0.17: `pub fn format(self, w: *std.Io.Writer) !void` 메서드를 `{f}` 지정자로 명시해 부른다(구조적). `{any}`는 필드.
- Nim: `$` proc 오버로드(구조적). `echo`가 `$`를 부르고, 정의가 없으면 객체는 필드를 찍는다.

## 결정

1. core.cy에 `type Display trait: fn text() -> str`. 이름은 `text()`(사용자 결정). `fmt`는 숫자의 `fmt(format)`과 겹치고,
   `str()`은 타입 이름과 겹친다.
2. 명목적이다: `with Display`를 적은 타입만 바뀐다(Rust 쪽). `text()` 메서드만 있는 타입은 전처럼 레코드 꼴이라, 우연히 같은 이름의
   메서드가 출력을 바꾸지 않는다. 메서드가 없거나 시그니처가 다르면 기존 trait 규칙의 컴파일 오류다.
3. `str` 값을 돌려준다(Go · Nim 쪽). writer를 받는 꼴(Rust · Zig)은 할당을 줄이지만 지금 core의 출력 경로가 모두 `str`을 이어 붙이는
   구조라 이득이 없다. 필요해지면 default method로 writer 꼴을 더할 수 있다.
4. `to_print_string`과 `str :: @init`에서 기본 타입 다음, 슬라이스 · struct · choice 앞에 `type.implements(T, Display)` 갈래를 둔다.
   그래서 레코드 필드 · 옵션 · 슬라이스 원소(`to_elem_string`) · `join`도 따른다. 컨테이너 안에서도 `text()`다(Python의 `repr`
   구분은 두지 않는다).
5. `^T` · `&T` · `^Dyn[Display]` · `&Dyn[Display]`도 안쪽의 `text()`를 쓴다(Rust의 위임). `^T`는 순환할 수 있어 타입 이름만 찍던
   규칙(`project_print_string.md`)은 `Display`가 아닌 타입에 그대로 남는다. `str(x)` 쪽은 비공개 `str_through_display(T)`로 판정한다.
6. REPL 결과 표시(`debug.zig`의 `write_value_desc`)는 바꾸지 않는다. 필드를 보이는 것이 REPL의 몫이라 Python의 `repr`, Rust의
   `Debug`처럼 둔다. `dump` · `dump_str`도 그대로다.

## 구현

- `src/builtins/core.cy`: `Display`(NoCopy 뒤), `to_print_string`의 `Display` 갈래와 `.ref` · `.ref_trait` · `.borrow_trait` 갈래,
  `str :: @init`의 `Display` 갈래와 `str_through_display`.
- 테스트 `src/test/modules/core.cy`의 `Display` 절(레코드 · 옵션 · 슬라이스 · `join` · 참조 · 빌림 · `Dyn`, `with` 없는 `text()`).
  core.cy 앞부분이 밀려 panic trace 줄 일곱 개를 고쳤다.
- 예제: `prime_factors.cy`는 `Factor`가 `Display`라 `factors.join(' × ')`, `complex.cy`는 `'a = %{a}'`.
- 매뉴얼 "String interpolation." 절.
