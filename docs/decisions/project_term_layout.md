# `term`: 줄바꿈 · 자르기 · 표 · 커서 · 진행 표시줄 (2027-01-01)

계획 `docs/specs/2026-12-31-std-node-bun-plan.md` 3.5.

## 비교

| | 줄바꿈 | 자르기 | 표 | 커서 · 지우기 | 진행 표시줄 |
| --- | --- | --- | --- | --- | --- |
| Node | 없음 | 없음 | `console.table`(상자, 바로 출력) | `readline.cursorTo` · `clearLine`(스트림에 씀) | 없음 |
| Bun | `Bun.wrapAnsi`(ANSI 유지) | `Bun.sliceAnsi` | `console.table` | 없음 | 없음 |
| Python | `textwrap.wrap`(ANSI 모름) | 없음 | 없음(`rich`) | 없음(`curses`) | 없음(`tqdm` · `rich`) |
| Rust | `textwrap` 크레이트 | `unicode-truncate` | `comfy-table` | `crossterm` | `indicatif` |
| Nim `terminal` | 없음 | 없음 | 없음 | `cursorUp` · `eraseLine`(바로 씀) | 없음 |
| Zig std | 없음 | 없음 | 없음 | 없음 | `std.Progress`(stderr, 터미널일 때만) |

## 정한 것

1. 모두 문자열을 돌려준다(진행 표시줄 빼고). 시험에서 비교할 수 있게 하려는 것이다. 커서 함수도 Nim처럼 바로 쓰지 않고
   escape 문자열을 돌려준다.
2. 너비는 `display_width`와 같은 규칙이다. 새 Zig 헬퍼 `cell_`이 글자 단위(결합 문자, 넓은 문자 뒤의 피부색 하나, VS16을
   붙인 한 덩어리)와 너비를 돌려주고, 나머지는 Cyber로 썼다. 리뷰에서 둘이 어긋나는 입력(`☝` + VS16 + 피부색, escape
   건너의 피부색)이 나와 `display_width`를 `cell_` 단위 너비의 합으로 다시 썼다. 그래서 `☝️🏻`가 4에서 2가 됐다.
3. 스타일 유지: `ESC [ ... m`을 읽어 지금 켜진 스타일을 정규화해 둔다(굵기 · 기울임 · 밑줄 · 전경 · 배경 · 밑줄 색 58,
   콜론 꼴 `38:2::r:g:b` · `4:3` 포함). 나머지 코드(7 · 9 · 5 · 8 · 53)는 한 번만 두고 제 끄는 코드(27 · 29 · 25 · 28 ·
   55)로 뺀다. 리뷰에서 `ESC[7m`이 reset 없이 반복되면 출력이 제곱으로 자라는 문제가 나와 이렇게 했다. `wrap`은 줄 끝에서 `ESC[0m`으로 끄고 다음 줄에서 다시 켠다(Bun `wrapAnsi`와 같은 결과). `slice`는
   앞에서 켜진 스타일을 열고 끝에서 닫는다.
4. `wrap`: 공백에서 끊고, 너비보다 긴 낱말은 필요한 곳에서 끊는다. 끊는 자리의 공백은 버리고, 줄 끝 공백도 버린다. 원래
   `\n`과 들여쓰기는 남기되, 첫 낱말과 함께 들어가지 않는 들여쓰기는 버린다(Python `textwrap`처럼 낱말을 쪼개지 않게).
   escape만 있는 낱말은 줄을 끊지 않고 앞 공백도 쓰지 않는다. 너비 1에서는 넓은 문자가 한 줄을 혼자 넘친다. 탭은
   0칸(`display_width`와 같다)이라 먼저 바꾸라고 문서에 적었다. OSC 8 링크는 줄마다 다시 열지 않는다.
   Bun `wrapAnsi`와 달리 긴 낱말은 늘 끊는다(`hard: true`와 같다).
5. 중간에 끊긴 escape(짝 없는 `ESC`, 마지막 바이트 없는 CSI, 끝나지 않은 OSC)는 `wrap` · `slice` · `truncate`가 버린다.
   뒤의 글자나 붙인 `…`를 escape가 삼키지 않게 하려는 것이다. 버리면 앞뒤 글자가 한 덩어리가 되어(피부색이 앞 이모지에
   붙는 등) 너비가 달라질 수 있다. 깨진 입력의 경우라 받아들였다.
6. `slice`는 가장자리가 자른 넓은 문자를 공백으로 채워 너비를 지킨다. 빈 범위는 `''`이다. `truncate`는 채우지 않는다(`…` 앞에 공백이 생기지
   않게). 그래서 한 칸 좁을 수 있다.
7. `table`: 기본은 두 칸 간격과 머리글 밑줄(`-`), `border: true`는 `console.table`식 상자. 정렬은 열마다 `Align`.
   테두리가 없으면 마지막 열은 오른쪽을 채우지 않는다(줄 끝 공백 없음).
8. 커서 escape를 쓸지는 `term.interactive(stream)`로 정한다. `color_enabled`와 달리 `NO_COLOR` · `FORCE_COLOR`를 보지
   않는다. `NO_COLOR`는 색에 대한 약속이고, 커서를 옮기는 일과는 다르다. `TERM=dumb`은 본다.
9. `Progress`: stderr에 그리고, 터미널이 아니면 아무것도 쓰지 않는다(Zig `std.Progress`와 같다). 줄이 바뀔 때만 다시
   그린다. 그릴 때마다 `width()`를 다시 읽고 한 칸 좁게 그린다(크기가 바뀌거나 마지막 칸에서 자동 줄바꿈되지 않게). 시간 기반 제한은 두지 않았다(`time`에 기대지 않고, 결과가 시각에 따라 달라지지 않게). `line(width)`로 그릴
   줄을 얻을 수 있어 시험과 다른 출력에 쓴다. 바는 `█`와 `░`이다.

## 확인

- behavior 테스트 `modules/term_layout.cy`: 줄바꿈 · 스타일 다시 열기 · 정규화 · 제곱 증가 없음 · 폭 0 낱말 · 들여쓰기,
  `slice` · `truncate`의 넓은 문자와 빈 범위, 끊긴 escape, 표(정렬 · 테두리 · 스타일 칸), 커서 코드, `Progress.line`.
- 리뷰어 퍼저(공개 API로 2만 회)에서 `slice` 너비와 `wrap` 줄 너비의 남은 실패는 너비 1의 넓은 문자와 끊긴 escape를
  버린 경우뿐이다.
