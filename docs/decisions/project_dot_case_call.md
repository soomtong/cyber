# 점 줄임 꼴 호출 `.case(payload)` (2026-11-28)

상태: 구현됨. Limit Calculator 예제(`examples/limit.cy`, 사용자: "다음 예제 진행해 (Limit Calculator)")에서 드러난
빈틈이다.

## 계기

`fn estimate(...) -> Approach`에서 `return .value(y2)`가 'Can not infer symbol from `.value`.'였다. 대상 타입이 있으면
`.empty`(payload 없는 케이스)는 되었다. 그러나 `.circle(2.0)`(호출)은 피호출자를 대상 타입 없이 sema해서 안 됐다. Coin
Flip 때 `[]Shape{.circle(1.0), .empty}`에서도 같았다.

## 결정

1. 호출식의 피호출자가 점 리터럴이고 대상 타입이 있으면 그 타입의 멤버(choice 케이스, 타입 함수)에서 이름을 찾는다. `?T`
   대상은 `T`에서 찾는다(점 리터럴과 같다). 반환 · 대입 · 선언 · slice 리터럴 · 인자에서 된다.
2. 오버로드를 해석하는 중의 인자(`return_infer_error`)는 그 매개변수 타입에 이름이 없으면 추론 실패로 돌려 다음 후보를
   본다(`.case`와 같다).
3. 대상 타입에 이름이 없으면 '`Shape` has no case or function `square`.' 오류다.
4. 대상 타입이 없으면 전과 같은 'Cannot resolve `.x` here. The expected type is unknown, or it has no such member.'
   오류다.

Swift의 implicit member expression(`.circle(radius: 2)`)과 같은 규칙이다. Rust · Zig에는 payload 있는 줄임 꼴이
없다(Zig는 `.{ .circle = 2 }`).

## 구현

`src/sema_call.zig` `semaCallExpr`의 `.dot_lit` 분기와 `src/sema_expr.zig` `.callExpr`의 추론 실패를 고쳤다. 테스트는
`src/test/types/dot_lit_call.cy` · `dot_lit_call_error.cy`다. 매뉴얼은 "Initialize choice." 절이다.
