# 0.4.23 이후 변경 (미릴리스)

0.4.23(2026-11-26) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## 정수 넘침은 panic (2026-11-26)

- 깨지는 변경: 부호 있는 정수(`int`, `i32`, `i16`, `i8`)의 `+ - * **`, 단항 `-`, `/`가 타입에 들어가지 않으면 'Integer overflow.'
  panic이다. 전에는 조용히 감겼다(`int.max + 1`이 `int.min`). 상수 식은 같은 문구의 컴파일 오류다(`const k = int.max + 1`).
  `x % -1`은 언제나 0. raw 정수(`byte`, `r16`, `r32`, `r64`)는 그대로 감긴다.
- 새 메서드: `wrapping_add` · `wrapping_sub` · `wrapping_mul`(감김을 뜻하는 자리: 해시, 난수), `checked_add` · `checked_sub` ·
  `checked_mul`(`?Self`, 넘치면 `none`). 매뉴얼 "Integer overflow.", 결정 `docs/decisions/project_int_overflow.md`.
- 결함 수정: 컴파일 타임 `-(int.min)`의 호스트 panic(F-219), 런타임 `int.min / -1` · `% -1`의 C 정의되지 않은 동작(F-220).
- 바이트코드: `s += 1`이 4칸에서 5칸이 됐다. 함수 본문 크기 한계('Function body too large.')에 조금 일찍 닿는다.

## 예제 `fibonacci_sequence.cy` (2026-11-27)

- 피보나치 수열을 N개까지(최대 93개, F(92)가 `int`에 들어가는 마지막 수). 각 수를 앞 두 수의 합으로 만들어 마지막 수 다음을 미리
  계산하다 넘치는 일이 없다. `pi_digits.cy`와 같은 꼴로 인자 · 프롬프트 · 파이프로 받는다.

## 다중 대입과 한 줄 `?else return` (2026-11-26)

- `a, b = b, a + b`와 `a, b := 0, 1`. 오른쪽 값을 왼쪽부터 모두 계산한 뒤 대입하므로 맞바꾸기(`x, y = y, x`)에 임시 변수가 필요 없다.
  자리는 변수 · 필드 · 원소, `NoCopy` 값은 옮긴다. 개수가 다르면 '2 places take 2 values, found 3. ...'.
- `?else` · `!else`(`!else |err|` 포함) 뒤에 `return` · `break` · `continue` 하나를 `:` 없이 쓴다: `n := o ?else return none`.
  전에는 'Expected default expression.'.
- 매뉴얼 "Local variables.", "Unwrap or default.", 결정 `docs/decisions/project_multi_assign.md`. tree-sitter 문법도 고쳤다.

## 예제 `prime_factors.cy`와 정수의 자릿수 구분자 (2026-11-27)

- 예제: 1부터 10^12까지의 수를 소인수분해해 거듭제곱의 곱으로 쓴다(`360 = 2^3 × 3^2 × 5`). 나눗셈으로 나누는 수를 제곱근까지 시험하고,
  조건은 `d <= rest / d`라 `d * d`가 넘치지 않는다. 인자 · 프롬프트 · 파이프로 받는 꼴은 `pi_digits.cy`와 같다.
- 예제가 드러낸 빈틈: 한도 `1000000000000`을 읽기 쉽게 쓸 방법이 없었다. `NumberFormatConfig`에 `sep ?byte`를 더하고, 정수에도
  `fmt(format, config)`를 열었다(전에는 `Raw`만, `int`의 꼴은 테스트에 주석으로만 있었다). `1234567.fmt(.dec, {sep=','})`는
  `1,234,567`. 10진수는 3자리, 다른 진법은 4자리로 묶는다(Python의 `,` · `_`). width는 구분자와 부호를 센다. 128 이상의 구분자는
  'Invalid sep: 200, expected an ASCII rune' panic.
- `int`의 `0` 채움은 부호 뒤에 온다: `(-42).fmt(.dec, {pad='0', width=6})`는 `-00042`(Python과 같음). 다른 채움 문자는 부호 앞.
- 매뉴얼 "String formatting."의 `fmt` 문단.

## 예제 `next_prime.cy` (2026-11-27)

- 소수를 하나씩 보여 주고 다음 것을 물어본다. 터미널에서는 Enter로 다음, `q`나 입력 끝으로 멈춘다. 파이프에서는 줄마다 하나씩 더
  보여 준다. 인자로 개수를 주면 묻지 않고 그만큼(최대 100,000개) 찍는다. 소수는 끝없이 도는 `generator fn primes()`가 만들고, 찾은
  홀수 소수 가운데 제곱근 아래의 것으로만 나눠 본다. 언어 변경은 없다.

## 제너레이터의 `take` (2026-11-27)

- `gen.take(n)`은 제너레이터의 다음 `n`개 값(먼저 끝나면 그보다 적게)을 지연 평가로 준다: `for primes().take(10) |p|`. 결과는
  제너레이터를 공유해 변수에 담긴 제너레이터는 꺼낸 값 뒤에서 이어 간다. 마지막 값 뒤의 `next`는 계속 `none`, 음수는 'Expected a
  count of 0 or more, found -1.' panic. `examples/next_prime.cy`의 개수 인자가 이것을 쓴다.
- 슬라이스의 `take` · `map` · `filter` · `reduce`는 넣지 않았다(`for` · `xs[0..n]`). 매뉴얼 Generators "Taking the first values.",
  결정 `docs/decisions/project_generator_take.md`.

## span `[&]T`를 거친 쓰기의 구멍 (2026-11-27)

- 깨지는 변경(결함 수정, F-221): span `[&]T`를 거쳐 관리형 원소를 바꾸는 코드가 컴파일 오류다. `xs [&][]int`의 `xs[0] = {7}`,
  `xs[0].append(1)`, `&&xs[0]`은 'Cannot replace a managed value through a span `[&]T`, which is a shared borrow of its elements.
  Take the slice as `&&[]T`.'(또는 'Cannot borrow exclusively ...'). 전에는 통과했고, 같은 버퍼를 빌린 다른 span이 놓인 메모리를
  읽을 수 있었다. `&[]T`는 이미 막혀 있었다(R6). 관리형이 아닌 원소(`int`, 그런 필드만 가진 구조체)는 그대로 제자리에 쓴다.
  고치는 법: 매개변수를 `&&[]T`로 받고 `f(&&xs)`로 부른다.
- 매뉴얼 Slices에 "Passing a slice to a function." 절: `[&]T` · `&[]T` · `&&[]T` · `[]T` 네 꼴이 하는 일의 표와 예, `[]T` 매개변수는
  복사이지만 크기가 바뀌기 전까지 원소를 공유해 제자리 쓰기(`xs[0] = 9`, `sort`)가 호출한 쪽에 보인다는 것.

## 예제 `tile_cost.cy`와 float의 소수 자릿수 (2026-11-27)

- 예제: 바닥의 너비 · 길이(m)와 m²당 타일 값으로 넓이와 비용을 찍는다(`4.5 3.2 12.99`는 `Area: 14.40 m²`, `Cost: 187.06`). 인자
  셋, 터미널의 프롬프트 셋, 파이프의 세 줄로 받는다. 0 이하 · 한도 초과 · NaN은 거절한다.
- 예제가 드러낸 빈틈: 돈을 소수 둘째 자리로 찍을 방법이 없었다(`float.fmt()`는 가장 짧은 자릿수만). `FloatFormatConfig`
  (`pad` · `width` · `sep` · `places`)와 `x.fmt(config)`를 넣었다. `1234.5.fmt({places=2, sep=','})`는 `1,234.50`. `places`는
  `print`가 보이는 자릿수를 반올림(0.5는 0에서 먼 쪽)해 `2.675`는 `2.68`이다(Python · C는 이진 값을 반올림해 `2.67`). `sep`은
  소수점 앞만 묶는다. `places`는 0 ~ 100, 벗어나면 'Invalid places: -1, expected 0 to 100' panic. `f32`는 자기 자릿수를 쓴다.
- 매뉴얼 "String formatting."의 float 문단, 결정 `docs/decisions/project_float_places.md`.

## 문자열을 가진 const 구조체 · 고정 배열, 슬라이스 const 오류 (2026-11-27)

- `const`가 `str` 필드를 가진 구조체와 그 고정 배열을 받는다: `const Fields = [3]Field{{name='Width', max=10.0}, ...}`. 전에는
  'Expected eval eligible type, found `Field`.'였다. 상수는 쓰는 자리마다 펼쳐져 복사본은 따로 바뀐다. 타입을 적은 꼴(`const S str
  = 'abc'`, `const W [2]str = {...}`)도 된다. 사용자가 정의한 `@copy`나 `NoCopy`를 가진 타입은 여전히 안 된다.
- 깨지는 변경(결함 수정): 상수의 원소 · 필드에 대입하면 컴파일 오류다('Cannot assign to a part of the constant `nums`. It is
  copied at each use; declare it with `global` to change it.'). 전에는 `const nums = [2]int{1, 2}`의 `nums[0] = 5`가 통과했고 펼친
  임시 값만 바꿔 아무 일도 하지 않았다.
- 슬라이스 `const`는 전용 오류다: 'A slice cannot be a constant: its copies share one buffer. Use a fixed array `[2]str`, or
  `global` for a value that changes.' 오류에 fix가 실려 LSP가 `[]` → `[2]` quick fix를 보인다(원소 개수는 리터럴에서 센다).
- 매뉴얼 Constants, 결정 `docs/decisions/project_const_aggregates.md`. 예제 `tile_cost.cy`가 `const Fields = [3]Field{...}`를 쓴다.

## 예제 `mortgage.cy`, const의 수 변환, float → int 범위 panic, 옵션 목표의 `.case` (2026-11-27)

- 예제: 고정 금리 대출의 월 상환액(`payment 300000 6.5 30` → `1,896.21`, 마지막 회차 · 총이자 · 총액)과, 월 상환액으로 갚는 데 걸리는
  기간(`payoff 300000 6.5 2500` → 16년 3개월, 195회)을 낸다. 돈은 센트 정수로 다루고 매달 이자를 센트로 반올림해 상환 일정을 따라간다.
  첫 달 이자도 못 갚는 상환액, 50년을 넘는 상환은 이유를 말하고 끝난다.
- 예제가 드러낸 빈틈 셋:
  - `const Years = Field{..., max=float(MaxYears)}`가 'Unsupported const eval of `@intToFloat`.'였다. 컴파일 타임 `@intToFloat` ·
    `@floatToInt`과 `int(x)`의 float · `f32` · `bool` 갈래(전에는 'TODO')를 넣었다.
  - 깨지는 변경(결함 수정): `int(x)`가 NaN이나 `int` 밖의 float를 C 캐스트로 바꿔 미정의 동작이었다(arm64는 포화, x86은 다른 값).
    이제 'The float is NaN or out of the range of `int`.' panic, 상수에서는 같은 문구의 컴파일 오류다(정수 넘침 panic과 같은 원칙).
  - `?Mode`를 돌려주는 함수의 `return .payment`가 'Can not infer symbol from `.payment`.'였다. 옵션 목표는 안쪽 타입에서 추론한다.
- 남은 마찰: 람다가 바깥 지역(`field`)을 캡처하지 못해 묻는 함수를 둘로 썼다. 아래 "람다의 값 캡처"에서 풀었다.
- 매뉴얼 "Integer overflow."의 변환 문단, Enums의 옵션 목표 문장.

## 람다의 값 캡처 (2026-11-27)

- `^T` · `&T`가 아닌 지역을 쓰는 람다는 그 값의 복사를 갖는다. 복사는 람다를 만들 때 한 번 하므로 뒤에 바깥 지역을 바꿔도 람다는
  옛 값을 보고, 반복 안에서 만든 람다는 저마다 그 반복의 값을 갖는다. 복사만 캡처한 클로저는 `Func[F]`라 함수 밖으로 돌려줄 수
  있고(`fn adder(n int) -> Func[fn(int) -> int]: return |x| x + n`), `sort` 같은 `&OpaqueFunc` 자리에도 넘어간다.
  전에는 'Can only capture variables declared with the reference types `^T` or `&T`. ...' 오류였다.
- 람다 안에서 복사한 지역이나 그 일부에 대입하면 'Cannot assign to `count` in the lambda. The lambda keeps a copy of it from
  when it was created; declare it with `^T` to share it with the lambda.' 바꾼 값을 바깥과 나누려면 지금처럼 `^T`로 선언한다.
- `NoCopy` 값(`Map` 등)과 빌림을 담은 값은 복사할 수 없어 'A lambda captures a copy of a local, but `m` of the type
  `Map[str, int]` can not be copied (`NoCopy`). Declare it with `^T`, or borrow it before the lambda (`b := &m`) and use
  `b` in the lambda.'
- `fiber:` 본문도 같은 규칙으로 복사를 캡처한다. `spawn`에 클로저를 넘기면 'Expected template `funcptr_t`. Found `Func`.' 대신
  'A closure can not be the entry of `spawn`: what it captures stays with this thread. Pass the values as arguments of a function
  instead.'
- 런타임: 클로저 객체의 `numCaptured: u64`를 `numCaptured: u32` · `owned: u32`로 나눴다(`vm.h`도). 빌림과 복사를 함께 캡처한
  pinned closure가 복사를 소유하고 해제한다. 그런 람다가 넘겨받는 복사는 앞 32개 캡처까지다.
- 예제 `mortgage.cy`의 `ask_field` · `ask_mode`를 `fn ask(prompt str, parse Func[fn(str) -> ?%T]) -> !?T` 하나로 합쳤다.
- 매뉴얼 Closures 절을 새로 썼고 Function union types의 `sort` 예, `spawn` · `fiber:` 문단을 고쳤다. 결정
  `docs/decisions/project_closure_copy_capture.md`.

## 예제 `change.cy` (2026-11-27)

- 예제: 값과 낸 돈으로 거스름돈과 그것을 이루는 지폐 · 동전(100달러 ~ 1센트)을 큰 것부터 찍는다(`12.34 20` → `Change: 7.66`,
  5달러 1장, 1달러 2장, 쿼터 2개, 다임 1개, 니켈 1개, 페니 1개). 인자 둘, 터미널의 프롬프트 둘, 파이프의 두 줄로 받는다. 값은 0도 되고,
  낸 돈이 모자라거나 소수 셋째 자리가 있으면 이유를 말하고 끝난다. 지폐 · 동전 표는 `const Pieces = [10]Piece{...}`. 언어 변경 없음.
- 남은 마찰: 소수 자릿수를 문자열 그대로 셀 방법이 없어 `float.parse` 뒤 `x * 100`과 그 반올림의 차이로 셋째 자리를 가려낸다
  (한도 100만에서 오차는 1e-5 아래라 충분하다). 십진 고정소수 파싱(`decimal` 류)을 넣을지는 사용자 결정으로 남긴다.

## 예제 `binary.cy`, 진법 파싱, 음수의 진법 `fmt` (2026-11-28)

- 예제: 정수를 2진수에서 10진수로, 또 거꾸로 바꾼다. 첫 인자가 주는 수의 진법(`bin` · `dec`)이고 뒤의 수들이 다른 진법으로 나온다
  (`bin 1011 -110` → `1011 = 11`, `-110 = -6`). 인자가 없으면 터미널에서 묻고(빈 줄에서 멈춘다), 파이프는 줄마다 하나. 진법에 맞지
  않는 자릿수와 64비트 밖의 수는 이유를 말하고 나머지를 이어 간 뒤 종료 코드 1로 끝난다.
- 예제가 드러낸 빈틈 둘:
  - `int.parse(s, format)`: `NumberFormat`의 진법(`.bin` · `.oct` · `.dec` · `.hex`)으로 읽는다. 부호 허용, 16진수는 대 · 소문자,
    접두사(`0b`)와 `_`는 받지 않는다. `.ch`는 '`.ch` is not a base to parse digits in.' panic. 모든 `Int[N]`(`i8.parse('-10000000', .bin)`).
  - 깨지는 변경: 정수의 `fmt(.bin/.oct/.hex)`가 음수를 64비트 2의 보수(`(-5).fmt(.bin)`은 `111...1011`)로 찍던 것을 `-`와 크기의
    자릿수(`-101`)로 찍는다. `parse`로 왕복하고 `i8(-5)`도 같은 `-101`이다(전에는 64자리). 비트 모양은 `ufmt`로 찍는다.
- 매뉴얼 Integers의 `int.parse` 문단과 "String formatting."의 음수 문장, 결정 `docs/decisions/project_int_parse_base.md`.

## 예제 `units.cy`, float의 유효 숫자, 띄어 쓴 `! else` (2026-11-28)

- 예제: 값을 길이 · 질량 · 부피 · 온도 · 시간의 한 단위에서 다른 단위로 바꾼다(`5 km mi` → `5.0 km = 3.10686 mi`,
  `98.6 F C` → `98.6 F = 37.0 C`). 단위 표는 `const Units = [33]Unit{...}`, 기준 단위로 `(x + offset) * factor`(온도만 offset).
  단위는 대 · 소문자를 가리지 않고, 모르는 단위는 종류별 목록을, 종류가 다르면 이유를, 절대영도 아래 온도는 거절한다. 인자 셋,
  터미널의 프롬프트 셋, 파이프의 세 줄로 받는다.
- 예제가 드러낸 빈틈 둘:
  - `FloatFormatConfig.digits`: 유효 숫자의 최대 개수(1 ~ 17). `3.1068559611866697.fmt({digits=6})`은 `3.10686`, `0.000000621371192`는
    `0.000000621371`. `places`처럼 보이는 자릿수를 0에서 먼 쪽으로 반올림하고, 지수 꼴은 쓰지 않으며, 소수부 끝 0은 `.0`까지 지운다.
    범위 밖은 'Invalid digits: 0, expected 1 to 17', `places`와 함께 주면 'Give `places` or `digits`, not both.' panic.
  - 깨지는 변경: `!else`는 붙여 쓸 때만 연산자다. 전에는 후위 `!` 다음에 `else`가 오면 띄어 써도 `!else`로 읽어
    `if (c) f()! else 0`이 'Expected `else`.'였다. 이제 띄어 쓴 `f()! else`는 언랩 뒤 `if` 식의 `else`이고, 문장 끝의 `x ! else 0`은
    '`!else` is written without a space: `res !else 0`. ...' 파싱 오류다. `?else`는 그대로.
- 매뉴얼 "String formatting."의 `digits` 문단, 연산자 표의 `!else` 줄. 결정 `docs/decisions/project_float_places.md` 끝 절,
  `docs/decisions/project_bang_else_spacing.md`.

## 예제 `alarm.cy`, `time.parse_duration`, `time.sleep` (2026-11-28)

- 예제: 알람 시계. 기간(`10s`, `1h30m`)이 지나거나 지역 시각(`7:30`, `07:30:15`, 지났으면 내일)이 되면 울린다. 터미널에서는 한 줄을
  다시 쓰며 남은 시간을 세고 벨(`\a`)을 울린다. 시간 뒤의 낱말이 울릴 때의 말이다(`25m Tea is ready.`). 지역 시간대를 모르면 시각은
  거절하고 기간은 받는다. 기간은 0초부터 일주일까지.
- 예제가 드러낸 빈틈 둘:
  - `time.parse_duration(s)`와 `(s, &&diag)`: `Duration.format()`의 역. Go처럼 단위 `h` · `m` · `s` · `ms` · `us`(`µs`) · `ns`,
    수마다 소수, 앞에 부호, `0`은 단위 없이. `error.Syntax`(`'Expected a unit (`h`, `m`, `s`, `ms`, `us` or `ns`), found `d`.'`) ·
    `error.Range`.
  - `time.sleep(d Duration)`: 단조 시계로 잠든다. 음수 · 0은 바로 돌아오고, 100 ms씩 잠들어 호스트의 `cl_vm_interrupt`에 멈춘다.
    전에는 `os.sleep(d.secs() * 1_000_000_000 + d.subsec_nanos())`처럼 나노초로 바꿔야 했고 중단도 받지 않았다.
- 남은 마찰: `if f() |x|:`는 `?T`만 받아 `!T`를 다룰 때 `try:` 블록을 썼다(`time.local()`이 실패하면 시각 없이 알린다).
- 매뉴얼 time 절의 Duration 문단, 결정 `docs/decisions/project_std_time.md` 끝 절.

## 예제 `distance.cy`, `math.deg_to_rad`의 `float`, `math.rad_to_deg` (2026-11-28)

- 예제: 두 도시(표의 32곳, 대 · 소문자 무시) 또는 위도 · 경도(`37.57,126.98`) 사이의 대권 거리를 haversine 식으로 km · mi · nmi로
  찍고, 출발할 방위각과 8방위를 덧붙인다(`Seoul Tokyo` → `1,149 km`, `97° (E)`; `'New York' London mi` → `3,461 mi`).
  모르는 도시는 아는 도시 목록을, 범위 밖 좌표와 모르는 단위는 이유를 말한다.
- 예제가 드러낸 빈틈: `math.deg_to_rad`가 `f32`만 받아 `float` 좌표가 7자리로 깎였고, 방위각을 도로 바꿀 `rad_to_deg`가 없었다.
  둘 다 `fn (x %T) -> T`로 `float` · `f32`를 받는다(`deg_to_rad(180.0) == math.pi`). 결정 `docs/decisions/project_math_angles.md`.

## 예제 `card_check.cy` (2026-11-28)

- 예제: 신용카드 번호를 Luhn 체크섬으로 검사하고 앞자리와 길이로 네트워크(Visa, Mastercard, American Express, Discover, JCB,
  Diners Club, UnionPay)를 찾는다. 틀린 번호에는 맞는 마지막 자리를 알려 준다(`4111 1111 1111 1112  not valid: the last digit would
  be 1 (Visa)`). 공백 · 대시는 받고, 다른 글자와 12 ~ 19자리 밖은 이유를 말한다. 인자 여럿, 또는 터미널 · 파이프의 줄마다 하나(빈 줄에서
  멈춘다). 틀린 번호가 있으면 종료 코드 1. 언어 변경 없음.
- 본 것: 문자열을 돌며 얻는 `byte`를 `str(c)`로 바꾸면 16진수(`0x78`)였다. 아래 "`str(byte)`는 글자" 절에서 고쳤다.

## 예제 `tax.cy` (2026-11-28)

- 예제: 값에 나라의 VAT · GST(ISO 3166 코드, 20곳), 미국 주의 판매세(`US-CA` 꼴, 14곳) 또는 준 세율(`8.875%`)을 더해 값 · 세금 ·
  합계를 자리 맞춰 찍는다(`19.99 US-CA` → 세금 `1.45`, 합계 `21.44`). 돈은 센트, 세율은 1000분의 1 퍼센트 정수라 합은 정확하고
  세금만 센트로 반올림한다(반 센트는 올림). 코드는 대 · 소문자를 가리지 않고, 모르는 코드는 목록을 보인다. 언어 변경 없음.
- 남은 마찰(두 번째): 소수를 정확히 정수 단위로 읽는 표준 함수가 없어 `parse_fixed(text, places)`를 예제에 썼다(`change.cy`는 float
  오차로 셋째 자리를 가렸다). Go · Rust · Zig · Nim 표준에도 없고 Python만 `decimal`이 있다. 넣지 않기로 했다(사용자 결정,
  세 번째 사례에서 다시 본다, `docs/decisions/project_parse_fixed.md`).

## 예제 `factorial.cy` (2026-11-28)

- 예제: n!을 찍는다. `int`에 드는 20!까지는 반복과 재귀 두 함수로 구해 같은지 보이고, 21!부터는 10^9 진법 자리(limb)의 긴 곱셈으로
  모든 자릿수를 구한다(10000!의 35,660자리가 Python `math.factorial`과 같다). n은 0 ~ 10,000. 언어 변경 없음.

## 예제 `complex.cy` (2026-11-28)

- 예제: 복소수의 덧셈 · 곱셈 · 부정 · 역수를 따로 된 함수로 두고, 뺄셈은 `a + -b`, 나눗셈은 `a * 1/b`로 만든다. 연산자 메서드
  (`+` · `-` · `*` · 단항 `-`)가 함수와 같은 값을 주는지 보이고, 크기 · 편각(도) · 켤레를 덧붙인다. 두 수는 `3+4i` · `-i` · `2.5` ·
  `1e-3+2E+2i` 꼴로 받고(`3+4i 1-2i` → `a * b = 11.0-2.0i`, `a / b = -1.0+2.0i`), 0의 역수는 `none`이다. 인자가 없으면 예 셋.
  언어 변경 없음.
- 남은 마찰(두 번째): 사용자 타입이 `str(x)` · `print` · `%{}`에서 자기 글꼴을 정할 수 없어 `text()` 메서드를 불렀다(소인수분해의
  `Factor`와 같다). 아래 "`Display` trait" 절에서 풀었다. 옵션을 식 안에서 풀 길(계획된 `?.`, `if` 식의 캡처)이 없어 `?Complex`를 글로 바꾸는 함수를 따로 두었다.

## 예제 `happy.cy` (2026-11-28)

- 예제: 자릿수 제곱의 합으로 바꾸기를 되풀이해 1에 닿는 행복한 수를 찾는다. 인자가 없으면 제너레이터로 처음 8개(`1, 7, 10, 13, 19,
  23, 28, 31`)를, 수를 주면 각 수의 길(`19 is happy: 19 → 82 → 68 → 100 → 1`, `4 is not happy: 4 → 16 → ... → 20 → 4, round
  again`)을 찍는다. n은 1 ~ 10^12. 언어 변경 없음.
- 본 것: 제너레이터의 값을 슬라이스로 모으는 함수(Rust `collect`, Python `list(...)`)가 없어 `for`로 모았다. 처음 걸린 것이라
  두고 본다.

## 예제 `number_names.cy` (2026-11-28)

- 예제: 수를 영어로 읽는다(`1234567` → `one million two hundred thirty-four thousand five hundred sixty-seven`). `int.min` ~ `int.max`
  전부(`str(n)`의 숫자를 세 자리씩 읽어 `int.min`도 따로 다루지 않는다), 음수(`minus forty`), 점 뒤 자리(`3.14` → `three point one
  four`). 인자 여럿, 또는 터미널 · 파이프의 줄마다 하나. Python 참조 구현과 2000개가 같다. 언어 변경 없음.
- 본 것(두 번째): 문자열을 바이트로 돌면 `é`가 `Ã`로 보였다(`card_check.cy`와 같다). 아래 "`str.runes()`" 절에서 풀었다.

## `str(byte)`는 글자 (2026-11-28, 깨지는 변경)

- `str(b)` · `print(b)` · `'%{b}'`가 `byte`를 16진수(`0x62`) 대신 같은 값의 rune으로 바꾼다(`b`). ASCII는 한 바이트, `0x80` ~
  `0xff`는 U+0080 ~ U+00FF(Go의 `string(rune(b))`, Rust의 `char::from(u8)`). 바이트 슬라이스는 `{H, i}`로 찍힌다.
- 옮기기: 16진수가 필요하면 `b.fmt()`, 숫자는 `b.fmt(.dec)`. `r16` · `r32` · `r64`는 그대로 16진수다.
- 매뉴얼 "String indexing." 절, 결정 `docs/decisions/project_str_byte.md`.

## `Display` trait (2026-11-28)

- 사용자 타입이 `with Display`와 `fn (&T) text() -> str`로 자기 글꼴을 정한다. `str(x)` · `print` · `%{}` · `join`이 `text()`를
  부르고, 레코드 필드 · 옵션 · 슬라이스 원소 · `^T` · `&T` · `Dyn[Display]` 안에서도 따른다(`print(Frac{num=1, den=2})` → `1/2`).
  `with` 없이 `text()`만 있는 타입은 전처럼 `Frac{num=1, den=2}`이고, REPL 결과와 `dump`는 필드를 보인다.
- 예제 `prime_factors.cy`(`factors.join(' × ')`)와 `complex.cy`(`'a = %{a}'`)가 따로 둔 글꼴 함수를 덜었다.
- 매뉴얼 "String interpolation." 절, 결정 `docs/decisions/project_display_trait.md`.

## `str.runes()`, `byte(r32)` (2026-11-28)

- `for s.runes() |r|`가 문자열의 rune(`r32`)을 UTF-8에서 풀어 준다(`'añ🐶'` → `0x61`, `0xf1`, `0x1f436`). 올바른 시퀀스를 시작하지
  않는 바이트마다 `0xfffd`를 내고 다음 바이트에서 이어 간다(Go의 `range`). `str.init_rune(r)`이 `r32`도 받아 글자로 돌린다.
- 다른 폭의 raw 정수로 바꾼다: `byte(r)`, `r64(byte(200))`. 좁히면 맞을 때만, 아니면 'Lossy conversion to `byte`.' panic.
- 고친 것: core.cy의 `utf8_decode`가 3 · 4바이트 rune을 틀리게 풀었다(VM에서는 네이티브 `rune_at`이 돌아 드러나지 않았다).
- 예제 `card_check.cy` · `number_names.cy`가 `rune_str_at(i)` 대신 `runes()`로 돈다. 매뉴얼 "String indexing." 절, 결정
  `docs/decisions/project_str_runes.md`.

## enum · choice의 `with Trait`, 예제 `coin_flip.cy` (2026-11-28)

- enum과 choice도 케이스 앞의 `with Trait` 줄로 trait을 구현한다(`type Side enum: with Display`). 구현 검사 · default method ·
  `type.implements` · 템플릿 제약 · `^Dyn[T]` · `&Dyn[T]`가 struct와 같다. 케이스 뒤의 `with`는 'A `with` line comes before the cases
  of an enum.', payload 없는 enum의 `with NoCopy`는 오류다. choice의 `Tag`는 trait을 가지지 않는다.
- 예제 `coin_flip.cy`: 동전을 준 횟수(1 ~ 1,000,000)만큼 던져 결과를 `[]Side`에 담고 앞면 · 뒷면 수와 비율, 가장 긴 연속을 찍는다
  (`Heads: 11 (55.0%)`, `Longest run: 5 tails`). 60번 넘게 던지면 앞 60개만 보인다. 난수는 `math.random()`이다. 시드를 줄 수 없어
  결과를 되풀이할 수 없다(`rand` 모듈은 시드가 필요한 예제가 나올 때 설계한다, 사용자 결정).
- 매뉴얼 "Traits." 절, 결정 `docs/decisions/project_enum_traits.md`.

## 예제 `limit.cy`, `.case(payload)` 추론, `const` 문자열, span `join` (2026-11-28)

- 예제: f(x)를 `peg` 문법으로 읽어(`+ - * / ^`, 괄호, `x` · `pi` · `e`, `sin` · `sqrt` 등 14개 함수) x가 수 또는 `inf` · `-inf`로 갈
  때의 극한을 구한다. 양쪽에서 10^-k(무한대는 10^k)씩 다가간 값 세 개의 차이 비율로 꼬리를 외삽한다(`sin(x)/x` → `1.0`,
  `(1 + 1/x)^x` → `2.7183`, `1/x` at 0 → `none: -inf from the left, inf from the right`, `sin(1/x)` → `not settling`).
- 고친 것(언어): 대상 타입이 있으면 `.circle(2.0)`처럼 payload 있는 케이스 · 타입 함수도 줄여 쓴다(`return .value(x)`,
  `[]Shape{.circle(1.0), .empty}`, 오버로드 인자). 없는 이름은 '`Shape` has no case or function `square`.'. 결정
  `docs/decisions/project_dot_case_call.md`.
- 고친 것: `const`에 여러 줄 문자열(`"""..."""`, `'''...'''`)을 쓰면 'Unsupported compile-time expression'이었고, `const`
  문자열은 이스케이프를 풀지 않았다(`const Tab = 'a\tb'`의 길이가 4). 이제 런타임 문자열과 같다. 잘못된 이스케이프는 같은 오류다.
- 더한 것: span `[&]T`의 `join`(고정 배열은 `Words[..].join(', ')`). 슬라이스의 `join`은 이를 부른다.
- 매뉴얼 "Initialize choice." · "String literal." 절.

## 예제 `fast_pow.cy`, `math.abs`의 정수 (2026-11-29)

- 예제: a^b를 제곱으로 O(log b)번 곱해 구한다. b의 비트를 위에서부터 읽어 제곱하고 1인 비트에서 a를 곱하는 함수 하나
  (`power[T](base, exp, mul Func[fn(T, T) -> T])`)가 `int`, 자릿수 제한 없는 수(10^9 limb, b ≤ 10,000), 법 m(≤ 3,037,000,499)을 다룬다.
  `3 13` → `3^13 = 1594323`, `13 = 0b1101: 3 squarings and 2 multiplications, where multiplying 12 times would do.`. Python `pow`와
  54개가 같다.
- 깨지는 변경: `math.abs`가 인자의 타입을 돌려준다(`math.abs(-3)`은 `3.0`이 아니라 `3`, `f32`는 `f32`). 정수도 받고(`int.min`은
  'Integer overflow.' panic), 함수 템플릿이라 `f := math.abs`처럼 값으로 쓸 수 없다(`|x| math.abs(x)`). 결정
  `docs/decisions/project_math_abs.md`.
