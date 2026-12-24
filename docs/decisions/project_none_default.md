# `x !else none`과 `if (c) x else none`의 `?T` (2026-12-03)

상태: 구현됨, 사용자 결정(2026-12-03, "목표 타입으로 추론").

## 계기

매뉴얼을 보강하다 보니 `?int` 함수의 `return int.parse(t) !else none`과 `var y ?int = int.parse(x) !else none`이
'Expected `?T` to infer `none` value, found `Int`.' 오류였다. `!else`의 기본값은 payload 타입(`int`)을 목표로 검사하므로
`none`이 들어갈 수 없었다. 람다의 `|s| if (s.len() > 3) s else none`도 첫 분기의 타입(`str`)을 목표로 삼아 같은
오류였다. 예제는 `n := ... !else return none`을 쓰고 다음 줄에 `return n`을 쓰는 것으로 돌아갔다.

## 비교

- Swift: `Int(s) ?? nil`은 `Int?`, `c ? 1 : nil`은 `Int?`로 추론된다.
- Rust: `s.parse().ok()`, `if c { Some(x) } else { None }`. `None`이 한쪽이면 다른 쪽 `Some`과 맞춘다.
- Kotlin: `s.toIntOrNull()`, `if (c) x else null`은 `Int?`.
- Python: 타입이 없다(`int(s) if ok else None`).

## 결정

1. `x !else none`은 payload `T`의 `?T`다. 성공 값은 `?T`로 감싸고 기본값 `none`은 `?T`의 `none`이다. 목표 타입이 없어도
   된다(`port := int.parse('80') !else none`은 `?int`).
2. `if (c) x else none`도 목표 타입이 없을 때 `?T`다(람다, `:=`). 목표 타입이 있으면 전과 같이 그것을
   따른다(`var q int = if (c) 1 else none`은 오류).
3. 두 규칙은 기본값이 낱말 그대로의 `none`(괄호는 벗김)일 때만 적용한다. payload가 이미 `none`을 받는 타입(옵션, raw
   포인터, `@extern` 함수 포인터, 결과)이면 전처럼 그 타입의 `none`이다. `void` · `never`는 제외한다.

## 하지 않은 것

- `if (c) none else x`(첫 분기가 `none`). 첫 분기가 타입을 정하는 규칙은 그대로라 오류다.
- `a ?else b`(`b`가 `?T`)로 옵션을 잇는 것과, `x !else other_opt`처럼 `none` 아닌 옵션을 기본값으로 쓰는 것.

## 구현

`src/sema_expr.zig`의 `noneDefaultOption`, 그리고 `.unwrap_res_or`와 `.if_expr`(목표 없는 첫 분기)에 있다. 테스트는
`control_flow/none_default.cy`, `control_flow/none_default_target_error.cy`다.
