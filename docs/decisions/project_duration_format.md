# `Duration.format`의 단위 선택과 `Duration.round` (2026-11-29)

상태: 구현됨, 사용자 확인(2026-11-29). 요청 밖에서 더한 `round`도 사용자가 유지로 확인했다(2026-12-03). 1.0 전이라
깨지는 변경을 받는다. `docs/decisions/project_std_time.md`의 출력 결정을 고친다.

## 계기

`format()`은 길이를 늘 시 · 분 · 초로 써서 1초 미만이 `0.000007292s` · `0.27149s`가 됐다. 벤치마크나 경과 시간을 찍는
코드에서 읽기 어려웠다. 그래서 `examples/sieve.cy`는 `took.to_float() * 1000`을 `fmt({places: 1})`로 다듬고 ` ms`를
손으로 붙였다.

## 비교

- Go `Duration.String`: 1초 미만은 `ns` · `µs` · `ms` 가운데 길이 이하인 가장 큰 단위로 쓴다(`7.292µs`, `271.49ms`,
  `15ns`). 1초부터는 `1h2m3.5s`로 쓴다(분이 0이어도 `1h0m2.5s`). 자릿수를 버리지 않고 뒤의 0만 뗀다. 0은 `0s`다.
  `ParseDuration`이 역이고 `us` · `µs`를 받는다. 표시용으로 줄이는 것은 `d.Round(time.Millisecond)` · `Truncate`다.
- Rust `Duration`의 `Debug`: 같은 규칙으로 `ns` · `µs` · `ms` · `s`를 고르되 초 위로는 올라가지 않는다(`3723.5s`).
  `{:.1?}`처럼 정밀도를 주면 그 자리에서 반올림한다. 파서는 std에 없다.
- Zig `std.fmt.fmtDuration`(0.14까지, 이후 `Io.Duration`의 형식): `1w2d3h4m5.006s`처럼 주 · 일까지 쪼갠다. 1초 미만은
  `ms` · `us` · `ns`(ASCII)로 쓴다. 소수는 세 자리로 자른다. 역은 없다.
- Python `timedelta.__str__`: `0:00:00.007292`, `1 day, 2:03:04.500000`으로 쓴다. µs 해상도이고 단위를 고르지 않는다.
  역도 std에 없다.
## 결정

1. 1초 미만은 Go · Rust대로 `ms` · `µs` · `ns` 가운데 길이 이하인 가장 큰 단위로 쓴다: `7.292µs`, `271.49ms`, `999ns`,
   `-1ms`. 마이크로초 기호는 Go · Rust와 같은 `µs`(U+00B5)다. `parse_duration`은 `us`도 `µs`도 이미 읽는다.
2. 1초부터는 지금의 시 · 분 · 초를 그대로 둔다(`1.5s`, `1h2m3.5s`, `-1h30m`, `48h`). 0인 칸은 빼서 `1h2.5s`다(Go는
   `1h0m2.5s`). Rust처럼 초에 머물면 긴 길이(`87649416h`)가 읽기 어렵다. Zig처럼 일 · 주까지 가면 `parse_duration`이
   `d`를 받지 않는 것(Go와 같다, `project_std_time.md`)과 어긋난다.
3. 자릿수를 버리지 않는다. 그래서 `parse_duration(d.format()) == d`가 모든 길이에서 성립한다(Go와 같다, Zig와 다르다).
4. 표시용으로 줄이는 것은 `d.round(m)`이다(Go `Duration.Round`). `m`의 가장 가까운 배수로 맞추고, 가운데는 0에서 먼
   쪽으로 간다. `m`이 0 이하면 그대로 두고, 범위를 넘으면 그 부호의 가장 긴 길이가 된다(Go는 int64의 끝). Rust의
   `{:.1?}` 같은 형식 정밀도는 두지 않는다. 길이 자체를 반올림하면 `format`이 하나로 남고, `secs()` · `millis()`와 섞어
   쓸 수 있다. `truncate`는 필요가 드러날 때 더한다.

## 구현

`src/std/time.cy`의 `Duration.format` · `Duration.round` · `dur_mod`에 있다. 나노초 수가 `int`를 넘을 수 있어(최대 약
3.2e20) `dur_mod`는 `m`을 `a` 이하까지 두 배로 키운 뒤 내려오며 뺀다(`Duration` 덧셈 · 비교만 쓰고 70번 안쪽). 테스트는
`src/test/modules/time.cy`의 `Durations.`와 `parse_duration` 절이다(왕복 포함). `examples/sieve.cy`는
`took.round(time.micros(100)).format()`(`in 133.7ms.`)로 바꿨다. `examples/alarm.cy`는 초 단위로 올림한 길이만 찍어
바뀌지 않는다.
