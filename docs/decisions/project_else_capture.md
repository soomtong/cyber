# `else opt |x|:` (2026-12-03)

상태: 구현됨, 사용자 결정(2026-12-03, "추가").

## 계기

역색인 예제의 질의 파싱은 정규식의 갈래마다 다른 캡처 그룹이 참여한다. 첫 갈래는 `if c.get(1) |quoted|:`로 풀었지만 둘째는
`else c.get(2) |word|:`가 'Expected colon after else if condition.'이라 `else c.get(2) != none:` 뒤 `c[2]`로 다시 읽었다.

## 비교

- Rust: `if let Some(x) = a { } else if let Some(y) = b { }`.
- Swift: `if let x = a { } else if let y = b { }`.
- Zig: `if (a) |x| { } else if (b) |y| { }`. Cyber의 `if opt |x|:`가 이 꼴이다.
- Python: `if (x := a()) is not None: ... elif (y := b()) is not None:`.

모두 else-if 갈래가 첫 갈래와 같은 풀기를 받는다.

## 결정

1. `else cond |x|:`는 `cond`(옵션)를 풀어 `x`로 받는다. 첫 `if`에 캡처가 있든 없든 쓴다. 캡처는 그 갈래의 변수다.
2. 이동은 `if opt |x|:`와 같다: `NoCopy` 페이로드는 캡처로 옮겨 가고, 그 갈래를 타지 않으면 옵션이 그대로 남는다.
3. `#else opt |x|:`도 컴파일 타임 `#if opt |x|:`처럼 된다. 컴파일 타임 함수 본문(`cte.evalStmts`)의 `if`는 지원하지 않아 오류.

## 구현

`src/ast.zig`(`ElseIfBlock.unwrap`), `src/parser.zig`(`parseElseStmt`), `src/sema_stmt.zig`(`semaElseIfBlock`이
`semaIfUnwrapBlock`을 부름), `src/ct_inline.zig`(`elseBlocks`), `src/cte.zig`(오류), tree-sitter `else_if_clause`의 `capture`와
코퍼스 "Else with a capture". 테스트 `control_flow/if_unwrap.cy`.
