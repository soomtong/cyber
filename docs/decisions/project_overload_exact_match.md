# 오버로드 선택: 정확한 타입 일치 우선 (2026-11-08, F-21)

## 배경

`matchFuncSym`(`src/sema_func.zig`)은 오버로드 후보를 선언 순서대로 시도해 처음 맞는 것을 골랐다. 인자는 후보의 매개변수
타입을 목표로 `semaExpr(fit_target=true)`로 평가되므로 `int` → `float` 같은 암시적 변환도 "맞음"으로 잡힌다. 그래서
`fn show(x float)`을 `fn show(x int)`보다 먼저 선언하면 `n int`를 넘긴 `show(n)`도 `float` 쪽으로 갔다(발견 이슈 F-21,
옛 02장 §5.7 · 옛 03장 §7.1). 선언 순서가 의미를 바꾸는데도 아무 오류가 없는 조용한 오답이다.

매개변수가 같고 반환 타입만 다른 오버로드도 문제였다. `isFuncUnique`가 반환 타입까지 든 전체 시그니처로 비교해 이를
거부하지 않았고, 호출은 항상 먼저 선언된 쪽으로 갔다.

## 결정

cf4aa84a.

- 후보를 두 단계로 고른다. 1단계는 `numFuncs > 1`인 런타임 호출(`req_value=false`)에서만 돈다. 제네릭 후보와
  `const_eval_only` 후보는 2단계에서만 본다.
  - 1단계는 후보마다 `exact=true`로 시도한다. `resolveRtArg`가 `fit_target=false`로 인자를 평가하고, `matchArg`의
    `isTypeCompat`을 통과해야만 맞음이다. `isTypeCompat`은 포인터 `*void`와 C 가변 인자를 빼면 동일 타입만 통과시킨다.
    정수 리터럴(`decLit` · `binLit` · `octLit` · `hexLit`)은 매개변수가 `int` · `raw` 계열일 때만 1단계에서
    맞는다(`int_literal_fits_exact`).
  - 2단계는 1단계에서 아무도 맞지 않을 때 돈다. 이전과 같이 선언 순서대로, 암시적 변환을 허용하며 찾는다.
- 후보를 시도할 때마다 생긴 IR 문장과 지역 변수는 되돌린다. 되돌리는 기존 코드(`start_stmt.next = null`, `varStack` 길이
  복원)를 `matchRtOverload`로 묶어 두 단계가 같이 쓴다. 표현식 노드 자체는 arena에 남는다(기존 TODO 그대로).
- 선언할 때 `resolveFunc`(`src/module.zig`)가 매개변수만의 시그니처(`ensureFuncSig2(params, void)`)를
  `overloadedParamsMap`에 넣는다. 이미 있으면
  `X has already been declared with the same parameters. Overloads must differ in their parameter types, not only in the return type.`
  컴파일 오류다. 반환 타입만 다른 오버로드는 호출 지점에서 구분할 수 없기 때문이다.

## 하지 않은 것

- 2단계에서 "가장 적합한 후보"를 점수로 매겨 고르기. 1단계가 비면 2단계는 선언 순서로 처음 맞는 후보를 고른다. 다만 둘
  이상이 맞고 먼저 선언한 것이 더 구체적이지 않으면 컴파일 오류다(아래 "모호한 호출은 컴파일 오류").
- 컴파일 타임 호출(`matchOverloadedFuncCt`)의 1단계. cte는 인자를 값으로 평가하므로 별도 작업이다.
- 1단계에서 목표 타입 힌트 없애기. 리터럴이 아닌 인자에는 1단계에서도 힌트를 유지한다(`fit_target=false`이지만
  `target_t`는 넘김). 레코드 리터럴 · enum 케이스처럼 목표 타입이 필요한 인자가 1단계에서 오류가 되지 않게 하기
  위해서다.

## 검증

- behavior 테스트 `functions/call_overload_exact.cy`: `float` 먼저와 `int` 먼저의 두 순서, 지역 변수와 리터럴, 두 인자
  혼합, 메서드, 단일 `float` 오버로드에 `int`를 넘기는 2단계 경로를 확인한다.
- `functions/call_overload_ret_only_error.cy`: 반환만 다른 오버로드가 컴파일 오류인지 확인한다.
- core.cy · std의 기존 오버로드는 전부 테스트를 통과해야 한다. 1단계가 잡는 호출이 이전과 다른 후보를 고르면 여기서
  드러난다.

## 모호한 호출은 컴파일 오류 (2026-11-25, Julia 검토 3.4 C)

결정(사용자, 2026-11-25): 오류로 올리기 전에 LSP Warning으로 넣고 걸리는 곳을 센다. 센 뒤(아래) 같은 날 사용자가 컴파일
오류로 올리기로 했다("이거는 컴파일 에러로 내는 게 좋겠는데?"). 경고 단계에서 넣었던 힌트 `CL_HINT_AMBIGUOUS_CALL`과 LSP
진단은 릴리스 전에 지웠다. 컴파일 오류가 그대로 진단이 되기 때문이다.

오류는 'The call is ambiguous: both `fn tag(?str) -> str` and `fn tag(?int) -> str` match, and neither is more specific.
Write `tag(?str(none))` or `tag(?int(none))`.'이다. 끝의 제안은 처음으로 다른 매개변수 자리의 인자를 두 타입으로 변환한
꼴이고, 호출이 한 줄 80자 이하일 때 붙는다.

- `sema_func.checkAmbiguousCall`이 런타임 호출(`req_value` 아님)마다 `matchFuncSym`의 1단계 앞에서 돈다. 런타임
  후보(제네릭 · `const_eval_only` 제외)를 하나씩 맞춰 보고 매번 되돌린다. 오류가 나도 리포트까지
  되돌린다(`tryRtOverload`의 `probe`). 정확 일치가 하나라도 있으면 그것들만 모으고, 없으면 변환 일치를 모은다. 모은 것이
  둘 이상이고 먼저 선언한 것이 다른 것보다 더 구체적이지 않으면 오류다.
- 컴파일 시간은 판정을 켜고 끈 차이가 ±1% 안이었다. Debug 빌드로 json · time · ints 테스트를 컴파일해 쟀다.
- "더 구체적"은 매개변수마다 같거나 `T`가 `?T` · `!T`보다 좁다는 뜻이다. 처음 안의 "`int`가 `float`보다"는 넣지 않았다.
- 설계상 모호하지 않은 쌍은 뺀다(`interchangeableSigs`). 하나는 수 타입끼리만 다른 것이다. `float(x i32)`가 `float`
  쪽으로 가도 값이 같다. 다른 하나는 문자열 리터럴 인자 자리에서 `str`과 정수만 다른 것이다(`?T` 안도 같다). 한 글자
  리터럴은 문자열이 먼저이고, rune은 문자열이 맞지 않을 때다(`s.index('\n')`의 `byte`, json `v['n']`의 `int` 인덱스).
- 인자가 이름 · 리터럴 · 멤버 접근일 때만 본다. 타입이 매개변수에 따라 달라지는 인자가 이들이다. 람다 · 블록 · 호출은
  후보마다 다시 분석되므로 건너뛴다. 그래서 타입이 정해진 식의 변환 모호성은 구멍으로 남는다. 호출 결과 `T`를 `?T` ·
  `!T` 두 오버로드에 넘기는 경우다(아래 "호출식 인자"에서 닫음).

2026-11-25에 계측 빌드로 `src/test` · `examples` · `src/tools`의 모든 `.cy`를 컴파일해 걸리는 곳을 셌다. core · std는 그
과정에서 함께 컴파일되었다. 걸린 곳은 1곳, `functions/call_overload_literal.cy`의 `first(none)`이고 의도된 테스트다.

수 타입 쌍과 `str`/`byte` 쌍을 빼기 전에는 12곳이었다(`float(x)` · `f32(x)`에 `i32` · `r64` 등 10곳, `s.index("\n")`
1곳). 작은따옴표 리터럴을 인자로 볼 때는 json `v['n']` 9곳이 더 걸렸다(`str` 키와 `int` 인덱스). 남은 `first(none)`
테스트는 변환한 꼴로 고치고 오류 테스트 `functions/call_overload_ambiguous_error.cy`를 더했다.

리뷰 수정(2026-11-25, `/code-review high` 0.4.20..HEAD):
- 오버로드가 하나인 호출은 검사하지 않는다(`func_sym.numFuncs > 1`). 전에는 인자를 한 번 더 분석했다.
- 런타임 템플릿 후보(`fn f(x %T)`)가 있는 함수는 검사하지 않는다. `matchFuncSym`은 템플릿도 선언 순서대로 고르는데
  검사는 템플릿을 빼고 맞춰 보았다. 그래서 템플릿이 정확히 맞는 `f(n)`을 `?int` · `!int` 두 후보 사이의 모호함으로 잘못
  보고했다. 템플릿을 맞춰 보면 인스턴스가 생기므로, 그런 함수는 검사에서 뺀다. 테스트는 `call_overload_literal.cy`의
  `pick(n)`이다.
- 제안 문구를 전역 버퍼가 아니라 `c.alloc`에 만든다. 전역 버퍼에서는 여러 VM이 동시에 컴파일하면 문구가 섞일 수 있었다.

## 호출식 인자 (2026-12-11, findings O-23)

`h(get())`처럼 인자가 호출식이면 검사를 건너뛰었다. 그래서 `?int` · `!int` 두 오버로드 가운데 먼저 선언한 쪽이 골라졌다.

- 호출식 인자는 대상 타입 없이 한 번 `semaExpr`로 분석하고(`checkAmbiguousCallArgs`), 후보마다 그 결과를
  `Argument.probe_resolved`로 넘긴다. `resolveRtArg`는 그 결과를 정확 단계에서는 그대로 쓰고, 변환 단계에서는
  `semaFitTarget` · `spanArg`만 적용한다. 분석이 만든 문장과 지역 변수는 검사 뒤 `undoProbe`로 되돌린다. 후보 시도를
  되돌리는 것과 같은 함수다. 실제 매칭은 전처럼 후보마다 인자를 다시 분석한다.
- 호출식 가운데 대상 타입을 쓰는 것은 `.dot` · `.dot_lit` 호출(`.circle(2.0)`)뿐이다. 이들은 대상 없이 분석하면
  오류이므로, 오류가 나면 리포트를 되돌리고 검사를 건너뛴다.
- 람다 · 블록과 그 밖의 식(`a + b`, `x!`)은 전처럼 건너뛴다. 리터럴이 섞인 식은 대상에 따라 타입이 달라질 수 있어서다.
- 비용: 부모 호출은 후보마다 인자를 다시 분석한다. 그때마다 안쪽 호출의 검사가 다시 돌면 깊이 d에서 2^d가 된다(Debug,
  `s(...)` 16겹 1.1초 → 20초). 그래서 검사를 통과한 호출은 `(호출 노드, 본문 함수, ct 블록 세대)`로
  `Chunk.ambiguity_checked`에 적고 다시 검사하지 않는다. 리터럴 인자만의 호출에도 같이 적용된다.
- 이 메모는 가장 바깥 오버로드 매칭이 끝나면(`overload_match_depth` 0) 비운다. 키와 비우는 시점은 같은 노드가 다른
  타입으로 분석되는 곳을 피하려는 것이다.
  - 템플릿 인스턴스와 람다는 함수가 다르다.
  - `#for` 반복과 `#if` 블록은 세대(`ct_inline.pushCtBlock`)가 다르다.
  - 템플릿 타입의 필드 기본값은 같은 함수 안에서도 인스턴스마다 다르다(매칭 밖이면 메모가 비어 있음).
- 사전 분석이 `Chunk.borrow_pending`에 남긴 owner(`if c: &z else &y`를 돌려준 borrow)는 검사 뒤 자른다. 남기면 문장
  끝까지 살아 'w can not outlive z' 같은 거짓 borrow 오류가 났다(리뷰에서 찾음).
- 제안 문구에서 결과 타입은 `as[!int] x`로 적는다(`convertedArg`). `!int(x)`는 `not int(x)`로 파싱되기 때문이다.
- 테스트: `functions/call_overload_call_arg.cy` · `_error.cy` · `_ct_error.cy`(`#for`의 필드마다 다시 검사).

## 겹친 호출의 선택 기억 (2026-12-11, findings N-31)

검사를 기억해도 실제 매칭의 비용은 겹마다 곱해졌다. 부모는 인자를 모호성 사전 분석에서 한 번 분석하고, 후보마다(정확
단계, 변환 단계) 또 분석한다. 그때마다 안쪽 호출이 자기 후보를 처음부터 다 맞춰 본다. 후보 셋 `foo`의 14겹이 Debug에서
12초였다(겹마다 약 2.4배).

- 안쪽 호출이 고른 오버로드를 `Chunk.overload_picked`에 적는다. 키는
  `(호출 노드, FuncSym, 본문 함수, ct 블록 세대, resolve 문맥)`이고, `ambiguity_checked`와 같이 가장 바깥 매칭이 끝나면
  비운다.
- 같은 매칭 안에서 다시 분석할 때는 적어 둔 하나만 같은 단계 순서(정확, 변환, span)로 맞춘다(`matchPickedOverload`). 앞
  후보들은 같은 단계에서 이미 실패했으므로 결과가 같다. 그래도 실패하면 모든 후보로 돌아간다.
- 대상은 모든 오버로드가 템플릿이 아니고 컴파일 타임 전용이 아닌 런타임 함수이며, `req_value`가 아닌
  호출이다(`plainRtOverloads`). 템플릿 후보는 좁은 꼴 우선(`tryNarrower`)이 있어 단계가 다르다.
- 키에 `FuncSym`을 넣은 까닭은 `.{...}` 호출이 대상 타입에 따라 다른 `@init`을 부르기 때문이다.
- 키에 resolve 문맥(`resolveCtxId`, 맨 위 문맥의 심볼 · 함수)을 넣은 까닭은 템플릿 타입 필드의 기본값이 인스턴스마다
  같은 노드를 다른 타입으로 분석하기 때문이다. 이것이 빠지면 `Box[float]{}` · `Box[int]{}`를 한 호출의 인자로 쓸 때
  `Box[int]`의 기본값이 `foo(float)`을 암묵 변환으로 골랐다(시험에서 찾음). `ambiguity_checked`의 키에도 같은 문맥을
  더했다. 앞 절의 "매칭 밖이면 메모가 비어 있음"은 틀렸다.
- 결과: 14겹이 12초에서 0.6초로 줄었고, 40겹도 같은 수준이다(시작 비용 빼고). ct 단계는 `ct_eval_work`가 따로
  묶는다(`project_compiler_limits.md`). 테스트는 `functions/call_overload_nested_deep.cy`와
  `call_overload_field_default_ambiguous_error.cy`다.
- 비용이 여전히 지수로 느는 경우가 둘 남았다(Fable 리뷰). 둘 다 전과 같은 시간이 걸린다.
  - 오버로드 집합에 템플릿 후보가 하나라도 있으면 기억하지 않는다(14겹 8초).
  - 오버로드 호출의 lambda 인자 안에 든 오버로드 호출은 후보마다 lambda `Func`가 새로 생겨 키가 맞지 않는다(6겹 15.7초).

## 템플릿 후보와 lambda 안의 겹친 호출 (2026-12-12, findings N-31 남은 지수)

앞 절이 남긴 두 꼴을 다룬다. Debug에서 `?int` · `?float` · `[]%T` 후보 셋의 `foo(...)` 14겹이 11.4초였다. 후보 셋
`app`의 typed lambda 인자 안에 `foo`를 6겹으로 넣은 것(`app(fn(x int) -> int => foo(...))`)은 9.7초였다.

- 템플릿 후보가 섞인 집합도 기억한다(`rtOverloads`, 컴파일 타임 전용만 뺀다). 고른 것은 인스턴스이므로 다시 맞출 때는
  보통 함수로 맞춘다. 좁은 템플릿 우선(`tryNarrower`)과 그 앞의 후보 · 단계는 처음 맞출 때 이미 그 결과를 냈으므로,
  인자가 같으면 결과도 같다.
- 키의 함수 자리를 본문 식별자(`bodyId`)로 바꿨다. 안쪽부터 lambda마다 (lambda 노드, interned 서명)을 해시하고, lambda가
  아닌 첫 함수에서는 그 포인터를 해시한다. `ambiguity_checked`의 키도 같다.
  - lambda는 부모 후보마다 새 `Func`가 생기지만 노드와 서명은 같다.
  - 추론 lambda가 후보마다 다른 매개변수 타입을 받으면 서명이 달라 다른 본문이 된다.
  - 바깥 lambda의 서명도 사슬에 들어가므로 캡처한 변수의 타입 차이도 가른다.
- 맞은 단계(`PickPass`: 정확 · 변환 · span)도 기억한다. 변환이 필요한 선택은 다시 맞출 때 정확 단계에서 인자를 한 번
  분석하고 실패한 뒤 변환 단계에서 또 분석했다. 그래서 여전히 겹마다 두 배였다(16겹 2.0초, 20겹 8.6초). 이제 처음 다시
  맞출 때 맞은 단계를 적고 그 뒤로는 그 단계만 맞춘다. 실패하면 전처럼 모든 후보로 돌아간다.
- Fable 리뷰에서 고친 것: 결과 타입을 추론하는 lambda는 첫 검사 동안 `func.sig`가 아직 없다(`undefined`). 그래서
  후보마다 매개변수 타입이 다른 `|a| pk(a)`가 같은 본문으로 보였다. `m(|a| pk(a), 1)`이 `pk(?int)`를 골랐고 모호성
  검사도 건너뛰었다. 이제 서명은 `setLambdaCtx`가 받은 것(`Proc.lambda_sig`, 추론이면 매개변수와 `void`)과 form으로
  해시한다.
- 두 번째 리뷰가 찾은 기존 결함: `switch` 안의 `#for ... case` 전개(`sema_switch`, `cte`)는 ct 블록을 push하지 않아
  반복마다 `ct_block_gen`이 그대로였다. 같은 case 노드가 다른 capture 타입으로 분석되는데도 첫 반복의 선택이 변환으로
  다시 맞춰졌다. 그래서 `pk(meta.access_choice_case(v, Tag))`가 `?int` · `int` 두 case 모두 `pk(?int)`였다(11, 기대 12).
  이제 반복마다 세대를 올린다.
- 결과: 템플릿 꼴은 30겹 1.4초, lambda 꼴은 12겹 1.9초 · 24겹 3.4초다(시작 비용 약 1.3초 포함). 테스트
  `functions/call_overload_nested_deep.cy`에 두 꼴을 넣었다.
- 남김: 부모 후보마다 다른 매개변수 타입을 받는 추론 lambda가 겹치면 본문이 정말로 후보마다 달라 기억이 맞지 않는다.
  `m`이 `fn(str) -> %U` · `fn(int) -> %U` · `fn(float) -> %U`일 때의 `m(|a| pk(m(|a| ..., 1)), 1)`이 그렇다(7겹 8.6초,
  9겹 65초). 앞 판도 lambda를 기억하지 않았으므로 회귀는 아니다. 값싼 인자(`x str`에 `1`)를 lambda보다 먼저 맞춰 후보를
  거르면 줄일 수 있다.
