# `x !else none`과 `if (c) x else none`의 `?T` (2026-12-03)

상태: 구현됨, 사용자 결정(2026-12-03, "목표 타입으로 추론").

## 계기

매뉴얼 보강에서 `?int` 함수의 `return int.parse(t) !else none`과 `var y ?int = int.parse(x) !else none`이
'Expected `?T` to infer `none` value, found `Int`.'였다. `!else`의 기본값은 payload 타입(`int`)을 목표로 검사해서 `none`이
들어갈 수 없었다. 람다의 `|s| if (s.len() > 3) s else none`도 첫 갈래 타입(`str`)을 목표로 삼아 같은 오류였다. 예제는
`n := ... !else return none` 다음 줄 `return n`으로 돌아갔다.

## 비교

- Swift: `Int(s) ?? nil`은 `Int?`, `c ? 1 : nil`은 `Int?`로 추론된다.
- Rust: `s.parse().ok()`, `if c { Some(x) } else { None }`. `None`이 한쪽이면 다른 쪽 `Some`과 맞춘다.
- Kotlin: `s.toIntOrNull()`, `if (c) x else null`은 `Int?`.
- Python: 타입 없음(`int(s) if ok else None`).

## 결정

1. `x !else none`은 payload `T`의 `?T`다. 성공 값은 `?T`로 감싸고 기본값 `none`은 `?T`의 `none`이다. 목표 타입이 없어도
   된다(`port := int.parse('80') !else none`은 `?int`).
2. `if (c) x else none`도 목표 타입이 없을 때 `?T`다(람다, `:=`). 목표 타입이 있으면 전과 같이 그것을 따른다
   (`var q int = if (c) 1 else none`은 오류).
3. 기본값이 낱말 그대로의 `none`(괄호는 벗김)일 때만이다. payload가 이미 `none`을 받는 타입(옵션, raw 포인터,
   `@extern` 함수 포인터, 결과)이면 전처럼 그 타입의 `none`이다. `void` · `never`는 제외.

## 하지 않은 것

- `if (c) none else x`(첫 갈래가 `none`): 첫 갈래가 타입을 정하는 규칙은 그대로라 오류.
- `a ?else b`(`b`가 `?T`)로 옵션을 잇기, `x !else other_opt`처럼 `none` 아닌 옵션 기본값.

## 구현

`src/sema_expr.zig` `noneDefaultOption`, `.unwrap_res_or`와 `.if_expr`(목표 없는 첫 갈래). 테스트
`control_flow/none_default.cy`, `control_flow/none_default_target_error.cy`.
