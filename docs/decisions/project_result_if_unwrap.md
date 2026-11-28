# `!T`의 `if` 언랩은 넣지 않는다 (2026-11-28)

상태: 하지 않기로 결정. 사용자: "!T if 언랩은 하지 않도록 하자. 더 필요해지는 케이스가 나오면 다시 검토 하기로 해."

## 계기

Alarm Clock 예제(`examples/alarm.cy`)에서 `time.local()`(`!Zone`)이 되면 시각을, 안 되면 기간만 알리려고 `if time.local() |zone|:`을
썼다. `if` 언랩은 `?T`만 받아 'Expected type instance of `Option`, found `!Zone`.'였고, `try:` / `else:` 블록으로 같은 줄 수에 썼다.
Zig는 `if (res) |x| ... else |err| ...`로 이 꼴을 쓴다.

## 근거

- 저장소(`src/std`, `examples`)의 `!else` 블록 91개는 거의 모두 실패하면 빠져나가는 guard다(`return` 48, `panic` 4, `os.exit` 2,
  `continue` 2, 나머지는 알린 뒤 빠져나감). 성공 · 실패 두 갈래가 모두 이어지는 꼴은 `alarm.cy`의 `try:` 하나다.
- Zig에서 이 꼴이 흔한 것은 `!else` 블록 같은 guard가 없어서다(`catch |err|`는 식 하나). Rust도 `?` · `let-else`가 주류이고
  `if let Ok(x)`는 오류를 버린다고 lint된다.
- 넣으면 같은 일을 하는 길이 셋(`!else` 블록, `try:`, `if` 언랩)이 되고, `else |err|`를 빼면 오류가 조용히 버려지며, `!?T`에서
  캡처가 `?T`인지 `T`인지 모호해진다. 파서 · sema · tree-sitter · LSP를 모두 고쳐야 한다.

## 다시 볼 때

예제나 std에서 두 갈래가 모두 이어지는 꼴이 두세 번 더 나오면 다시 검토한다. 그때 후보는 둘: `if res |x|: ... else |err|:`
(`else |err|` 필수), 또는 더 작은 Rust 꼴 `res.ok() -> ?T`(오류를 버린다는 것이 이름에 드러난다).
