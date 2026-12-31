# 수 피연산자의 대칭 변환 (2026-11-24)

## 배경

이항 산술과 비교에서는 왼쪽 피연산자의 타입이 오른쪽의 목표 타입이었다. 오른쪽이 왼쪽 타입으로 암시적 변환되면 통과하고,
아니면 오류였다. 그래서 같은 두 값의 연산이 순서에 따라 갈렸다.

~~~cy
i := 7
f := 2.5
print(f * i)    -- 17.5
print(i * f)    -- CompileError: Expected `int`, found `float`.
print(f < i)    -- true
print(i < f)    -- CompileError: Expected type `int`, got `float`.
~~~

에이전트 안내(`docs/agent-guide.md`)도 이것을 규칙으로 적고 있었다("`int + float` is an error, and the right operand is
fitted to the type of the left one"). Julia 검토(`docs/study/11-design-principles-review.md` 3.3.2 · 3.4 B)에서 이
비대칭을 짚었다. Julia는 `+(x::Number, y::Number) = +(promote(x,y)...)`로 두 순서가 같은 길을 가게 한다.

## 결정 (사용자, 2026-11-24: "B의 int op float 대칭부터 넣자")

산술 연산자(`+ - * / % **`)와 비교(`< <= > >= == !=`)의 두 피연산자가 수(`Int[W]` · `Raw[W]` · `Float[W]`)이고 타입이
다르면, 암시적 변환 표(매뉴얼 Implicit casts)의 변환을 어느 쪽에나 쓴다.

1. 오른쪽이 왼쪽 타입으로 변환되면 그렇게 한다(전과 같다).
2. 안 되면 왼쪽이 오른쪽 타입으로 변환된다(새로 생긴 길).
3. 둘 다 안 되면 오른쪽 피연산자의 타입 오류다.

따라오는 결과:

- `int op float`와 `float op int`는 같은 `float` 연산이다. 결과 타입은 float 피연산자의 타입이다(`i8 * f32`는 `f32`).
- `f32 op float`와 `float op f32`는 같은 `float` 연산이다.
- 비교에서는 폭이 다른 정수도 왼쪽을 넓힌다(`i8 < int`). 산술은 전부터 큰 폭으로 맞췄다.
- 새 변환은 없다. 표에 이미 있는 `Int[X]` → `Float[W]`, `Raw[X]` → `Float[W]`, `f32` → `f64`, 정수 넓히기를 왼쪽에도 쓸
  뿐이다.
- 결과는 정수로 되돌아가지 않는다. `i += f`, `var n int = i * f`는 'Expected type `int`, found `float`.' 오류다.
- 두 정수의 나눗셈은 그대로 정수 나눗셈이다. `var h float = i / 2`는 3.0이다. 변환은 피연산자 한 쌍마다 정해지고 목표
  타입이 식 안으로 번지지 않는다. 숫자 리터럴만으로 된 식은 예외다(아래 "숫자 리터럴만의 식").
- 비트 연산자(`&& || ~ << >>`)는 바뀌지 않았다. `i && f`는 전과 같은 'Expected `int`, found `float`.' 오류다.
- 컴파일 타임 평가(`const`, `#{}`)의 산술 · 비교(`==` · `!=` 포함)도 같은 규칙이다. `const e = 1 == 1.0`은 `true`다(아래
  "컴파일 타임 수 연산").
- 수가 아닌 raw 타입은 변환하지 않는다. `symbol` · `error`는 distinct raw 타입이라 종류로는 raw지만, 값은 이름이다.
  `symbol.a * 2.5`, `symbol.a < 2.5`, `error.X == 2.5`는 타입 오류다(`sema_expr.isNumberType`).
- 비교에서 부호 있는 정수는 raw 타입으로 변환하지 않는다. `Int[X]` → `Raw[W]`는 0 확장이라 음수가 큰 수가 된다.
  `i8 < r64`는 전과 같은 타입 오류다. 반대 방향(`r64 < i8`)은 전부터 오른쪽을 0 확장해 통과했고 그대로 두었다.

지금 오류이던 코드만 새로 통과하므로 기존 스크립트의 뜻은 바뀌지 않는다. 예외는 아래 "함께 고친 결함"의 네 가지다. 그
코드들은 전에 틀린 값을 냈다.

## 함께 고친 결함

같은 코드 경로에서 조용히 틀린 값을 내던 것들이다. 이번 규칙을 넣으려면 그 자리의 타입 검사가 필요했다.

1. F-196: 왼쪽이 float인 산술이 오른쪽 타입을 검사하지 않았다. 변환되지 않은 오른쪽이 그대로 float 명령으로 넘어가
   비트가 float로 읽혔다. `f + 'abc'`가 오류 없이 `2.5`, `f * true`가 비정규 수였다. 이제 'Expected `float`, found
   `str`.' 컴파일 오류다.
2. F-196과 원인이 같은 `f32 op float`: 오른쪽 `float`가 `f32`로 변환되지 않은 채 `f32` 명령이 돌았다. `var g f32 = 1.5`,
   `f := 2.5`에서 `g * f`가 `0.0`, `g + f`가 `1.5`였고, `g += f`는 아무 일도 하지 않았다. 이제 `g * f`는 `3.75`이고
   `g += f`는 'Expected type `f32`, found `float`.' 오류다.
3. F-197: 컴파일 타임 평가에서 왼쪽이 float 리터럴이고 오른쪽이 정수 상수이면(`const r = 2.5 * k`) 정수의 비트를 float로
   읽어 비정규 수가 나왔다. 반대 순서 `k * 2.5`는 'Expected type `int`. Found `float`.' 오류였다. 이제 둘 다 `7.5`다.

4. F-201(전부터 있던 것): `symbol` · `error`가 float 자리에서 수로 변환됐다. `2.5 * symbol.a`가 `125.0`이었고
   `var f float = symbol.a`가 통과했다. `sema_lit.semaFitTarget`의 raw → float 분기가 distinct raw 타입도 받았기
   때문이다. 이제 타입 오류다.

## 구현

- `src/sema_expr.zig` `semaBinExpr`:
  - 산술, 왼쪽이 `int` · `raw`: 오른쪽이 `float`이고 산술 연산자(`isArithmeticOp`)이면 `sema_lit.semaFitTarget`으로
    왼쪽을 오른쪽 타입으로 바꾼 뒤 `sema_bin_expr2`로 간다.
  - 산술, 왼쪽이 `float`: 오른쪽 타입이 다르면 오른쪽이 float일 때만 왼쪽을 넓힌다. 아니면 `reportOperandType`('Expected
    `{}`, found `{}`.')이 오류를 낸다. 오른쪽이 `never`이면 전처럼 지나간다.
  - 비교: `semaComparedOperand`가 맡는다. 왼쪽이 수이면 오른쪽을 `reqTypeCstr = false`로 분석하고, 타입이 다르면 왼쪽을
    오른쪽 타입으로 바꾼다. 안 되면 전과 같은 `sema_lit.reportExpectedType`('Expected type `int`, found `str`.') 오류다.
    왼쪽이 수가 아니면 전과 같다.
- 평가 순서는 그대로다. 왼쪽은 오른쪽보다 먼저 분석 · 실행되고(`semaRightOperand`의 `seqPushRes`), 변환은 이미 계산된
  왼쪽 값을 감쌀 뿐이다. 테스트가 호출 순서 `LRLR`을 확인한다.
- `src/cte.zig` `eval_bin_expr`: `evalFitNumbers`가 같은 순서(오른쪽 → 왼쪽 타입, 안 되면 왼쪽 → 오른쪽 타입)로 값을
  바꾼다. 변환은 `evalNumberCast` · `evalIntToFloat`가 한다. 부호 있는 정수는 값으로, raw는 부호 없는 값으로 바꾼다.
  왼쪽이 float 리터럴인 분기도 같은 함수를 거친다. 시프트(`<<`)는 전처럼 오른쪽을 왼쪽 타입으로 검사한다.

## 하지 않은 것

- 사용자 타입의 양쪽 연산자 조회(검토 3.4 B의 2). 뒤에 모듈 수준 연산자 함수로 넣었다(`project_operator_lookup.md`).
- 사용자 확장 승격 규칙(Julia `promote_rule`). 내장 수 타입은 닫혀 있다.
- 컴파일 타임 평가기의 float 연산 확장과 정수 폭 넓히기. 뒤 절 "컴파일 타임 수 연산"(2026-11-24)에서 했다.
- 오버로드 선택. `fn show(x float)` 하나에 `int`를 넘기는 2단계 변환은 그대로다(`project_overload_exact_match.md`).

## 검증

- behavior 테스트 일곱(`src/test/core`)을 더했다. `number_mixed_ops.cy`는 산술, 비교, 폭, 평가 순서, 복합 대입, 필드와
  원소, 컴파일 타임을 확인한다. 나머지는 오류 케이스 `number_mixed_bitwise_error.cy` · `number_mixed_op_assign_error.cy`
  · `number_mixed_compare_str_error.cy` · `float_op_str_error.cy` · `float_op_bool_error.cy` ·
  `float_op_assign_wider_error.cy`다.
- 실행 결과는 `docs/releases/0.4.20.md`의 같은 이름의 절에 있다.

## PR 리뷰에서 고친 것 (2026-11-24, soomtong/cyber#12)

처음 넣은 꼴은 왼쪽 변환을 `int` · `raw` · `float` 종류 전부에 열어 두었다. 리뷰가 문제 둘을 찾았다.

- `var s i8 = -1`, `var r r64 = 5`에서 `s < r`가 `false`였다. 왼쪽의 `i8`이 `r64`로 0 확장됐기 때문이다. master에서는
  타입 오류다.
- `symbol.a * 2.5`가 `125.0`, `symbol.a < 2.5` · `error.X == 2.5`가 `false`로 컴파일됐다. master에서는 타입 오류다.

위 "결정"의 마지막 두 항목이 그 수정이다. 테스트는 `core/number_signed_raw_compare_error.cy` ·
`symbol_op_float_error.cy` · `float_op_symbol_error.cy` · `error_eq_float_error.cy`다.

## 컴파일 타임 수 연산 (2026-11-24)

HANDOFF의 알려진 한계("컴파일 타임 평가기는 float 연산이 `*`뿐이고 정수 폭을 넓히지 않는다")를 좇다 호스트 panic 넷을
찾았다(F-206 · F-207). 런타임과 다른 값을 내던 것을 같게 하는 수정이라 사용자 결정 없이 고쳤다.

컴파일 타임 연산은 런타임과 같은 값을 내고, 런타임이 panic하는 자리는 같은 문구의 컴파일 오류를 낸다는 것이
규칙이다(`vm.c`의 정수 · 시프트 명령, `Int.**`, `float_pow`).

- 부호 있는 정수(`int`, `i32`, `i16`, `i8`)의 `+ - * **`가 타입에 들어가지 않으면 'Integer overflow.' 컴파일 오류다.
  `i8` 100 + 100, `2 ** 70`이 그렇다. raw 정수는 자기 폭에서 감긴다. 넘침 규칙은 `project_int_overflow.md`에 있다.
- `/`는 0 쪽으로 자르고 `%`는 나눠지는 수의 부호를 따른다(C). 가장 작은 값 / -1은 'Integer overflow.' 오류이고, `% -1`은
  0이다.
- 정수의 `/` · `%` 0은 컴파일 오류 'Division by zero.'다. 런타임은 같은 문구의 panic이다. 컴파일 타임에는 값을 낼 수
  없으므로 오류가 맞다(Zig · Rust의 상수 평가도 오류). float의 0 나눗셈은 런타임처럼 `inf` · `nan`이다.
- 시프트는 값을 0 확장한 64비트 레지스터를 시프트하고 폭으로 자른다. 시프트하는 양은 아래 6비트만 쓴다(`1 << 70`은 64).
  런타임은 C의 `<<`라 64 이상은 정의되지 않았지만, arm64 · x86-64 · wasm 모두 아래 6비트를 쓴다.
- `>>`는 부호 있는 정수에도 논리 시프트다(매뉴얼의 규칙, 런타임 `LSR`, `i8` -8 >> 1은 124). 산술 시프트는 `.asr()`이다.
- `Int.**`의 음수 지수는 밑이 1이거나 -1 ** -1이면 1 · -1이고, 그 밖은 0이다(core의 정의 그대로). `Raw`에는 `**`가 없다.
- 피연산자 맞추기(`evalFitNumbers`)는 `semaBinExpr`와 같다. 오른쪽을 왼쪽 타입으로 바꿔 보고, 안 되면 왼쪽을 오른쪽
  타입으로 바꾼다. 비트 연산자는 float로 바꾸지 않고, 비교는 부호 있는 정수를 raw로 바꾸지 않는다. `==` · `!=`도 같은
  길이다.
- 변환은 암시적 변환 표를 따른다(`evalNumberCast`).
  - 정수 → float, `f32` → `float`.
  - 좁은 정수 → 넓은 정수. 부호 있는 것은 `Int[W]`로 부호 확장하고, 모두 `Raw[W]`로 0 확장한다.
  - 같은 폭의 raw ↔ int는 비트 그대로다.
- `EvalInt`(타입 없는 컴파일 타임 정수)는 `int`와 같은 64비트 연산이고, 다른 정수 타입과 섞이지 않는다(전과 같다).

구현: `cte.zig` `evalNumberOp` · `evalIntOp` · `evalIntPow` · `evalFloatOp` · `evalNumberCast` · `evalFitNumbers`(op를
받음) · `evalNumberRight`. `eval_bin_expr`가 `%` · 비트 연산자 · `>>`도 받는다. `evalCompare`가 float과 distinct raw를
비교한다. `heap_value.copyValue3`가 distinct raw를 복사한다.

`error` 리터럴도 이어서 고쳤다(2026-11-24). `cte`의 `.error_lit`가 `symbol.name`처럼 심볼 id를 값으로 담은 `error` 값을
만든다. `ct_inline.value`가 그 값을 상수로 펼친다. `heap_value.destructValue2`는 distinct raw를 해제하지 않는다(전에는
panic).

남은 것: 사용자 타입 연산자의 컴파일 타임 호출은 전처럼 심볼 호출이다.

## 숫자 리터럴만의 식 (2026-12-23, findings N-150 ~ N-152)

기대 타입 `float`의 힌트가 리터럴 피연산자에만 닿아 `7 / 2`의 값이 자리에 따라 3이나 3.5가 됐다. 항의 순서(N-151),
overload 선언 순서(N-150), `const` 여부(N-152)가 오류 없이 값을 바꿨다.

결정(사용자, 2026-12-23: "리터럴만의 식은 목표 타입"). 비교한 안은 항상 정수 나눗셈으로 두는 것(Go · Zig · C)과
나누어떨어지지 않으면 오류로 하는 것이었다.

1. 숫자 리터럴만으로 된 식(리터럴, 괄호, 단항 `-` · `~`, 산술 · 비트 연산)은 float가 기대되거나 float 리터럴이 들어
   있으면 식 전체를 그 float 타입으로 계산한다. `var a float = 7 / 2`는 3.5, `7 / 2 + 1.0`은 4.5다.
2. 식에 리터럴이 아닌 것(변수, 상수 이름, 호출, `if` 식)이 하나라도 있으면 기대 타입 float가 그 식의 리터럴에 닿지
   않는다. `7 / 2 + i / 2`와 `i / 2 + 7 / 2`는 모두 6.0이다.
3. 리터럴만의 식이 float 피연산자와 짝이면 어느 쪽에 있든 그 타입으로 계산한다. `7 / 2 + f`는 `f + 7 / 2`다. 비교도
   같다.
4. 비트 연산자의 피연산자에는 float가 닿지 않는다. `(1 << 3) / 16`은 float 자리에서 8.0 / 16이다.
5. overload에서 정수 리터럴만의 식은 `7`처럼 정수가 먼저다. `g(7 / 2)`는 `int` overload가 있으면 3이고 `float`뿐이면
   3.5다. `?int`와 `?float` 사이도 같다. 그래서 `float(7 / 2)`는 `float(int)`를 불러 3.0이다.
6. 컴파일 타임 평가도 같은 값을 낸다. `evalFitTarget`이 암시적 변환 표를 따른다(`const H = half(7)`).

정수 기대 타입(`byte`, `i32`)은 아래 "정수 리터럴 식" 절에서 다룬다.

구현: `sema_lit.numberLit` · `operandTarget`이 식의 종류와 피연산자에 줄 기대 타입을 정한다. `semaBinExpr`는 그 결과를
피연산자 힌트로 쓴다. `semaLeftToFloat`는 왼쪽 리터럴 식을 오른쪽 float 타입으로 다시 분석한다(리터럴뿐이라 부수 효과가
없다). 왼쪽으로 겹친 체인은 `semaArithLeft`가 float 리터럴까지의 앞부분을 한 식으로 떼어 분석한다. overload는
`literal_fits_exact`와 `literalRound`가 맡는다. `literalRound`는 리터럴의 두 번째 선택을 뒤로 미루는 라운드이고, 문자열
리터럴이 수보다 먼저 정한다. `cte.eval_bin_expr`는 기대 타입을 받는다.

값이 바뀌는 기존 코드:

- 리터럴 나눗셈과 변수가 섞인 float 자리의 식
- `float(7 / 2)`(3.5 → 3.0)
- `float`가 먼저 선언된 overload의 `g(7 / 2)` · `g(-7)`
- `(if (c) 7 else 8) / 2`(3.5 → 3.0)
- 기대 타입 없는 `7 / 2 + 1.0`(4.0 → 4.5)과 `7 / 2 + f`
- `f32` 앞의 float 리터럴(`0.5 * g`가 `g * 0.5`처럼 `f32`, `0.1 == g`가 `g == 0.1`과 같음)

리뷰에서 고친 것: 상수를 런타임 코드에 펼치는 `ct_inline.value`에는 수 변환을 넣지 않는다(`cte.evalFitNumber`는 컴파일
타임 평가에만). 넣었을 때는 `const I = 7`의 `g(I)`가 먼저 선언된 `float` overload로 갔고, `var a r64 = I / 2`가 나누기
전에 `r64`가 됐다.

시험: `core/number_literal_expr.cy`.

## 정수 리터럴 식 (2026-12-23, finding N-166)

`b`가 `byte` 5일 때 `b + 100 * 3`은 49로 감기고 `100 * 3 + b`는 `int` 305였다. 런타임과 `const`를 528개 식(타입 9개,
연산자, 리터럴의 위치)으로 비교하니 34개에서 타입 · 값 · 오류가 달랐다. `2 + b`는 런타임이 `byte`, `const`가 `int`였다.

결정(사용자, 2026-12-23: 네 규칙 모두 동의):

1. 대상 타입: 정수 리터럴만의 식은 정확한 정수로 계산한 뒤 대상 타입에 맞춘다. 대상은 선언 타입, 매개변수, 연산 상대의
   타입이다. 중간 값은 좁은 타입에서 감기지 않는다. `var b byte = 100 * 3 / 2`는 150이다.
2. 좌우 대칭: 리터럴 식이 왼쪽에 있어도 오른쪽에 있을 때와 같다. `2 * 8 + b`는 `b + 2 * 8`처럼 `byte`다. 비교와 시프트도
   같다.
3. 범위 밖은 컴파일 오류 'The integer literal does not fit the target type.'이다. raw 타입의 음수도 그렇다(`b + -2`,
   `u < -1`, `r64(-1)`). 비트 연산은 대상 폭의 비트를 다룬다.
   - `~`는 그 자리에서 대상 폭의 비트를 만든다(`b && ~(1 + 2)`, `byte` 자리의 `~15 / 16`은 15).
   - 부호 있는 타입에서 비트 연산(`>>` 제외)의 결과는 맨 16진 리터럴처럼 비트 패턴으로 받는다(`i32` 자리의 `0xff << 24`,
     `1 << 31`).
4. 변수 · 상수가 섞인 식도 `const`가 런타임과 같은 타입과 값을 낸다. 런타임에 panic할 식은 `const`에서 컴파일 오류다.

대상이 없거나 `int`면 전과 같은 `int` 계산이다. 리터럴의 0 나눗셈은 전처럼 런타임 panic이고 `const`에서는 컴파일 오류다.
`b + 200 + 100`은 왼쪽부터 묶이므로 리터럴이 하나씩 `byte`로 더해져 감긴다. `200 + 100 + b`는 리터럴 식 300이 먼저라
오류다.

값이나 결과가 바뀌는 기존 코드:

- `100 * 3 + b`(`int` 305 → 오류)
- `10 * 20 + b`(`int` → `byte`)
- `b + -2`(`int` → 오류, `b - 2`로 적는다)
- `300 == b` · `256 > b`(→ 오류)
- `u || -1` · `r64(-1)`(→ 오류, `~0`으로 적는다)
- `(2 ** 31 - 1) + w`(`int` → `i32` 넘침 panic)

구현: `sema_lit.intLitText`(`LitEval`, i128)가 값을 숫자 문자열로 내고 맨 리터럴의 검사로 보낸다. `semaExprNoCheck2`와
`cte.evalExprNoCheck`가 같이 쓴다. 왼쪽은 `sema_expr.fitIntLitLeft`와 `cte.evalFitLit`이 오른쪽 타입으로 다시 분석한다.

함께 고친 것: `f32`의 `**`가 1.0이나 0.0을 냈다(0.5.14에도 있음). `float_pow32`의 선언은 `float` 인자인데 구현은 `f32`로
읽었다.

시험: `core/number_literal_narrow.cy`, `_error.cy`, `_const_error.cy`, `_left_error.cy`, `_negative_raw_error.cy`.

## 템플릿이 섞인 오버로드 (2026-12-31, findings N-312)

- 문제: 리터럴 라운드(N-32의 rune, N-150의 float)는 템플릿이나 컴파일 타임 오버로드가 하나라도 있으면 꺼졌다
  (`plainRtOverloads`). 그래서 `fn v(a %T, b int)` · `fn v(a %T, b str)`의 `v(s, 'y')`는 `'y'`를 rune으로 받아 `b int`를
  골랐다. 템플릿 없는 `vi(1, 'y')`는 `b str`이다.
- 결정: 라운드를 인자 자리마다 정한다(`sema_func.literalRoundPositions`). 템플릿 후보가 그 자리의 타입을 추론하면
  (`%T`, 추론한 `T`의 `?T` 같은 `Dependent`, 제네릭 trait, `%N int` 같은 컴파일 타임 매개변수) 그 자리는 세지 않는다. 템플릿은
  리터럴을 제 타입(`str`)으로 받으니 선언 순서가 정한다(`byte('/')`, `Raw[]::@init(x %T)`). 모든 후보가 타입을 적은 자리는
  템플릿 없는 집합과 같이 센다. 컴파일 타임 전용 후보나 아직 풀리지 않은 후보가 있으면 예전처럼 라운드를 쓰지 않는다.
- float 라운드까지 넓혔다(Plan 서브에이전트 조사 뒤 결정). `numeric`의 스칼라 왼쪽 연산자(`k float|int, a NdArray`)에서
  `(7 / 2) + a`가 `4.5`에서 `4.0`이 되어 `a + (7 / 2)`와 같아진다(`-` · `*` · `/` · `**`, `f32` 배열도 같다). 표준
  모듈에서 값이 바뀌는 곳은 이 연산자들뿐이었다. 템플릿 집합의 맨 정수 리터럴도 `int` 후보가 먼저다(`n(1, 3)`).
- 인자 수가 다른 함수 후보는 세지 않는다(`declParamCount`): `fn x(t type)`가 곁에 있어도 `x(1, 'y')`는 `b str`이다(리뷰).
  메서드는 선언의 매개변수 수를 믿지 않아 예전처럼 컴파일 타임 후보가 있으면 라운드를 끈다.
- 남김: `?str` · `!str`만 다른 템플릿 쌍은 모호성 검사가 템플릿 후보를 보지 않아 먼저 선언한 쪽을 고른다. 리터럴을 받을 수
  없는 제네릭 컨테이너 자리(`[]%T`, `NdArray[f32, N]`)도 '추론하는 자리'로 빠진다(`b(true, 3, []int{1})`이 선언 순서로
  `float` 판). `numeric.where(m, 7 / 2, f)`는 `float` 후보뿐이라 `3.5`다(N-150 성격).
- 시험 `functions/call_overload_template_literal.cy`, `modules/numeric.cy` 끝.

