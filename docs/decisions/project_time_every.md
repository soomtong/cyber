# `time.every` (2027-01-01)

계획 `docs/specs/2026-12-31-std-node-bun-plan.md` 3.6. 일정한 간격으로 일을 되풀이하는 스크립트(감시, 폴링, 주기
보고)용이다.

## 비교

| | 꼴 | 첫 틱 | 늦은 틱 | 값 |
| --- | --- | --- | --- | --- |
| Go `time.Ticker` | 채널 | `d` 뒤 | 버퍼 1칸: 하나는 곧바로, 나머지는 버림 | 시각 |
| tokio `interval` | `tick().await` | 곧바로 | `MissedTickBehavior`: 기본 Burst, Delay, Skip | `Instant` |
| Node `setInterval` | 콜백 | `d` 뒤 | 늦게 부르고 밀림 | 없음 |
| Python | `while` + `sleep` | 직접 | 밀림 | 없음 |
| Rust · Zig · Nim std | 없음(루프 + sleep) | | | |

## 정한 것

1. 생성기다. `for time.every(d) |n|:`로 쓰고, 멈추려면 `break`, 정해진 수는 `.take(n)`이다. 콜백을 받는 꼴
   (`retry.repeat`)은 이미 있어 같은 일을 또 두지 않았다.
2. 첫 틱은 곧바로다(tokio와 같다). 스크립트가 시작하자마자 한 번 확인하는 일이 흔하다.
3. 일정은 시작 시각에 맞춘다. 틱 k는 `start + k*d`이고, 본문이 걸린 시간만큼 밀리지 않는다.
4. 늦은 틱은 버린다(계획의 권고, Go와 같은 결과). 다음 틱 시각이 지났으면 곧바로 한 번 내고, 그 번호는 지금까지
   다다른 가장 늦은 틱이다. 밀린 틱을 몰아 내지 않는다(tokio Burst와 다르다).
5. 값은 일정 위의 틱 번호다(0, 1, 2, ...). 번호가 건너뛰면 그만큼 틱을 놓쳤다는 뜻이다. 시각이 필요하면
   `time.now()`를 부른다.
6. 기다림은 `time.sleep`이라 fiber 안에서는 그 fiber만 잔다. 생성기 안의 `await`가 소비하는 fiber를 멈추는 것을
   확인했다(`scope`의 두 ticker가 함께 돈다). 늦은 틱은 자지 않아서, 리뷰에서 늘 늦는 ticker(`time.nanos(1)`, 느린 본문)가
   양보하지 않아 같은 스레드의 fiber와 `cancel_after` · `timeout`을 막는 것이 나왔다. fiber 안에서는 늦은 틱에도
   `after(0)`을 기다려 한 번 양보한다. 결과는 tokio `MissedTickBehavior::Skip`과 같다(tokio 기본은 Burst).
7. `d`가 0 이하면 호출할 때 panic한다. 생성기는 첫 `next`에서야 본문을 돌기 때문에, 검사하는 공개 함수가 숨은
   생성기를 돌려주게 했다. 그래야 trace가 호출한 줄을 가리킨다.

## 확인

- behavior 테스트 `modules/time_every.cy`(번호가 0에서 늘어남, 일정이 밀리지 않음, 놓친 틱, `scope` 안 두 ticker, 늘 늦는
  ticker와 취소, 잠든 ticker의 `timeout`). 부하에서 틱을 놓칠 수 있어 정확한 번호 대신 증가를 본다.
  `modules/time_every_zero_panic.cy`. wasm32-wasi 빌드에서도 통과한다.
