# `!T`의 `if` 언랩은 넣지 않는다 (2026-11-28)

상태: 하지 않기로 결정. 사용자: "!T if 언랩은 하지 않도록 하자. 더 필요해지는 케이스가 나오면 다시 검토 하기로 해."

## 계기

Alarm Clock 예제(`examples/alarm.cy`)는 `time.local()`(`!Zone`)이 되면 시각을, 안 되면 기간만 알린다. 이것을
`if time.local() |zone|:`으로 썼더니, `if` 언랩은 `?T`만 받아 'Expected type instance of `Option`, found `!Zone`. ...'로
시작하는 오류가 났다. 그래서 `try:` / `else:` 블록으로 썼고 줄 수는 같았다. Zig는 `if (res) |x| ... else |err| ...`로 이
꼴을 쓴다.

## 근거

- 저장소(`src/std`, `examples`)의 `!else` 73곳(2026-11-29, `rg -o '!else'`)은 거의 모두 실패하면 빠져나가는
  guard(`return` · `panic` · `os.exit` · `continue`)이거나 값을 대신 내는 꼴이다. 성공과 실패의 두 분기가 모두 이어지는
  문 꼴로 `try:`를 쓴 코드는 `examples/alarm.cy` 하나다. 같은 범위의 다른 `try:`는 문서 주석의 예제뿐이다.
- Zig에서 이 꼴이 흔한 것은 `!else` 블록 같은 guard가 없어서다(`catch |err|`는 식 하나). Rust도 `?` · `let-else`가
  주류이고, `if let Ok(x)`는 오류를 버린다고 lint된다.
- 넣으면 같은 일을 하는 길이 셋(`!else` 블록, `try:`, `if` 언랩)이 된다. `else |err|`를 빼면 오류가 조용히 버려지고,
  `!?T`에서는 캡처가 `?T`인지 `T`인지 모호해진다. 파서, sema, tree-sitter, LSP도 모두 고쳐야 한다.

## 걸린 사례

- `examples/alarm.cy`(2026-11-28, 위).
- `examples/ip_country.cy`(2026-12-07): 인자가 IP면 그대로 쓰고, 아니면 이름으로 푼다. `if net.parse_ip(query) |ip|:`
  대신 `ip := net.parse_ip(query) !else:` 블록 안에서 이름 분기를 끝까지 처리하고 `return`했다. 읽기에 어색하지 않았다.

## 다시 볼 때

예제나 std에서 두 분기가 모두 이어지는 꼴이 두세 번 더 나오면 다시 검토한다. 그때 후보는 둘이다. 하나는
`if res |x|: ... else |err|:`(`else |err|` 필수)이고, 다른 하나는 더 작은 Rust 꼴 `res.ok() -> ?T`다. 뒤의 것은 오류를
버린다는 것이 이름에 드러난다.
