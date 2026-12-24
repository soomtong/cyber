# `for`: 실패할 수 있는 반복자 (2026-11-25)

## 배경

`os.Process`의 줄을 `for`로 돌려고 `next() -> !?str`인 반복자를 만들었더니 'Expected `Option` type.' 컴파일 오류가 났다.
`for`는 `next`가 `?T`를 돌려주는 반복자만 받았다. 읽기나 디렉터리 순회처럼 반복하는 장치 자체가 실패할 수 있는 반복자는
`while p.read_line()! |line|:`로 써야 했다.

`!?T`는 결과가 옵션을 감싼 것이다. 상태는 오류(장치의 실패), 성공 + `none`(끝), 성공 + 값의 셋이다. 원소 하나가 실패하는
`?!T`(Rust `Iterator<Item = Result<T, E>>`)와는 다르다. `?!T`는 원소가 `!T` 값일 뿐이라 지금 `for`로도 된다.

## 결정 (사용자, 2026-11-25)

오류가 났을 때 어떻게 할지를 물었다. 선택지는 (1) `!`처럼 둘러싼 함수로 넘김, (2) `else |err|:` 갈래 필수, (3) 둘
다였다. 답은 "`else |err|:` 갈래 필수"다. 사이버는 오류가 넘어가는 자리마다 `!`가 보이는 것이 원칙이었는데, (1)은 `!`가
보이지 않는 전파가 된다.

~~~cy
for p.lines() |line|:
    print(line)
else |err|:
    print('stopped: %{err}')
~~~

### 정한 것

1. `next`가 `!?T`이면 `else` 블록이 필수다. 오류가 나면 반복이 끝나고 블록이 돈다. `|err|` 캡처는 `try:`의 `else`처럼
   생략할 수 있다.
2. 오류 없이 끝나면 블록은 돌지 않는다. break 없이 끝나면 도는 Python의 `for ... else`와는 뜻이 다르다. 사이버의
   `else`는 `try:` · `!else`에서와 같이 오류 분기다.
3. `next`가 `?T`인 반복 뒤의 `else`는 컴파일 오류다. 오류가 없는 반복에는 오류 분기를 두지 않는다.
4. 블록 안의 `continue`는 컴파일 오류다. 실패한 반복자를 다시 부르면 같은 오류가 되풀이될 수 있기 때문이다(시간 제한이
   지난 읽기는 끝없이 `error.TimedOut`). 블록 안에 있는 다른 반복문의 `continue`는 된다. 블록은 끝에 닿아도 되고, 그러면
   반복 뒤로 간다. `break` · `return`도 된다.
5. 문법은 `else` 분기 하나뿐이다. `else cond:` 분기는 없다. `else` 뒤에는 `|err|` 또는 `:`가 와야 한다.

## 구현

- AST: `ForIterStmt.else_stmt: ?*CatchStmt`를 더했다. `try:`의 `else`와 같은 노드이고, `ast.CatchStmt`를 pub으로 바꿨다.
- 파서: `parseForElse`가 본문 뒤에서 같은 들여쓰기의 `else`를 읽는다. 전에는 그 자리의 `else`가 `if` 없는 `else`라
  오류였으므로 기존 코드의 뜻이 바뀌지 않는다.
- sema: `x !else |err|: block`의 처리를 `sema_expr.semaUnwrapResElse`로 떼었다. `for`는 `next` 호출의 결과에 이것을
  `.break_loop`로 붙인다. 이 방식에서는 블록이 끝에 닿으면 `semaBreak`를 한다. 나온 `?T`는 전과 같이
  `semaIfUnwrapBlock2`로 간다. 블록 표지 `Block.for_else`는 `semaContinue`가 본다.
- 포매터는 줄 단위라 바꾸지 않았다(`cyber fmt`가 `else` 분기를 그대로 둔다).

## 확인

- behavior 테스트 `control_flow/for_iter_else.cy`는 오류로 끝나는 경우, 오류 없이 끝나는 경우, 인덱스, 함수 안의
  `return`, 블록 안에 있는 다른 반복문의 `continue`를 본다. 오류 테스트는 셋이다(`_missing_error`, `_not_failing_error`,
  `_continue_error`).
- `os.Process.lines()`(`src/std/os.cy`의 `ProcessLines`, 테스트 `src/test/modules/os_cmd.cy`, 예제
  `examples/stream_lines.cy`).
