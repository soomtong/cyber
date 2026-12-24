# `!else`는 붙여 쓴다 (2026-11-28)

상태: 구현됨. Unit Converter 예제(`examples/units.cy`)가 계기다(사용자: "다음 예제 진행해 (Unit Converter)").

`x := (if (asked) ask('Value: ', parse_value)! else parse_value(args[0])) ?else os.exit(1)`이 'Expected `else`.'였다.
파서는 후위 `!` 바로 다음 토큰이 `else`면 띄어 썼어도 `!else` 연산자로 읽었다. 그래서 `if` 식의 then 분기가 `f()!`로
끝날 수 없었다. `mortgage.cy`는 분기 순서를 뒤집어(`if (n) parse(x) else ask(...)!`) 이 문제를 피했었다.

## 결정

1. `!else`는 `!`와 `else` 사이에 공백이 없을 때만 연산자다. 띄어 쓴 `f()! else`는 `f()!` 언랩 뒤의 `else`라 `if` 식에
   속한다. tree-sitter 문법은 이미 `'!else'`를 한 토큰으로 두었고, 매뉴얼 · 저장소의 모든 `.cy`가 붙여 썼다(띄어 쓴 곳
   0).
2. 깨지는 변경: 문장 끝에서 띄어 쓴 `x ! else 0`은 '`!else` is written without a space: `res !else 0`. `f()! else`
   unwraps, and its `else` belongs to an `if` expression.' 파싱 오류다. 전에는 `x !else 0`과 같았다.
3. `?else`는 그대로다. `?`는 후위 연산자가 아니어서(`.?`가 언랩) 띄어 써도 뜻이 갈리지 않는다.

## 하지 않은 것

- 토크나이저에 `!else` 토큰을 따로 두지 않았다. 파서의 다른 자리(`!else |err|:` 블록, 점프 키워드)가 `bang` · `else_k`
  두 토큰을 본다. 인접 검사 한 줄이 같은 일을 한다.
