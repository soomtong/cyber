# 표준 모듈 `diff` (2027-01-01)

계획 `docs/specs/2026-12-31-std-node-bun-plan.md` 4.1의 첫 부분. 테스트 러너의 구조값 비교가 이 모듈을 쓴다.

## 비교

| | 알고리즘 | 편집 목록 | unified 만들기 | 패치 읽기 · 적용 |
| --- | --- | --- | --- | --- |
| Python `difflib` | Ratcliff-Obershelp(최소가 아님, junk 휴리스틱) | `get_opcodes` | `unified_diff` | 없음 |
| JS `diff`(jsdiff, Bun이 테스트에 씀) | Myers | `diffLines` · `diffArrays` | `createPatch` | `parsePatch` · `applyPatch`(fuzz) |
| Rust `similar` | Myers · Patience | `ops` | `unified_diff` | 없음 |
| Go | 표준에 없음(`internal/diff`, anchored) | | | |
| GNU `diff` · `patch` | Myers + 휴리스틱 | | `-u` | `patch`(오프셋 · fuzz) |
| Zig · Nim | 없음 | | | |

## 정한 것

1. 알고리즘은 Myers O(ND)의 선형 공간 판(논문 4b절)이다. 이분 탐색은 diff-match-patch의 `bisect`를 옮겼고, 앞뒤 공통
   부분을 먼저 떼며, 재귀 대신 스택을 쓴다. 결과는 최단 편집이다(시험이 무작위 300건을 LCS 동적 계획법과 맞춘다).
   핵심은 Zig(`src/std/diff.zig`)이고, Cyber는 줄이나 항목을 정수 id로 바꾸어 넘긴다. 비슷한 2만 줄이 8 ms, 완전히
   다른 5천 줄이 0.1초(ReleaseSafe)다. 휴리스틱으로 끊지 않아, 길고 거의 다른 입력은 느리다고 문서에 적었다.
2. 줄은 `\n`을 지닌 채 센다(`split_lines`). 그래서 마지막 줄의 줄바꿈 유무도 차이이고, unified 출력은 `\ No newline at
   end of file`을 적는다. `\r\n`은 `\r`을 줄에 남긴다.
3. `items(a, b)`는 `Map`의 키가 되는 어떤 `T`도 받는다. 같은 항목에 같은 id를 주려고 맵을 쓴다.
4. `unified`는 GNU `diff -u`와 같은 모양이다. hunk는 difflib의 `get_grouped_opcodes`처럼 묶는다(변경 사이의 같은 줄이
   `2 * context` 이하면 한 hunk). 빈 범위는 `-l,0`, 한 줄은 `-l`이다. 같으면 `''`다.
5. `parse`는 `--- ` · `+++ ` 머리마다 `Patch` 하나이고, 그 밖의 줄(`diff --git`, `index`)은 건너뛴다. hunk 본문은 머리의
   줄 수만큼 읽어서, `--- `로 시작하는 지운 줄을 머리로 착각하지 않는다. 빈 줄은 공백이 빠진 문맥 줄로 받는다.
6. `apply`는 fuzz 없이 정확히 맞는 줄만 받는다. hunk는 머리의 줄(앞 hunk가 옮겨진 만큼 더해)에서 찾고, 없으면 앞 hunk
   뒤에서 가장 가까운 곳을 찾는다(`patch`의 오프셋). 맞지 않으면 `error.Mismatch`와 몇 번째 hunk인지 `Diag`에 적는다.
   여러 파일 패치는 `parse` 뒤 `Patch`마다 적용한다.
7. 리뷰에서 고친 것: `\r`로 끝나는 마지막 줄이 `\ No newline` 마커에서 `\r`을 잃던 것, 헤더보다 많은 hunk 줄을
   조용히 버리던 것(이제 `error.Syntax`, 다음 파일의 `--- `와 `format-patch`의 `-- ` 서명은 제외), 찾을 줄이 없는
   삽입 hunk가 어디에나 맞던 것(이제 헤더의 자리만, 끝을 넘으면 `Mismatch`). 공통 항목이 없으면 탐색을 건너뛴다.
   탐색 시간 상한(diff-match-patch의 deadline)은 두지 않고, 외부 입력에는 크기 제한을 두라고 문서에 적었다.
8. 색, 낱말 단위 diff, Patience 알고리즘, 3-way 병합은 두지 않았다. 색은 `term`으로 입힌다.
