# `sort` · `sort_by_key`를 안정 병합 정렬로 (2026-11-29)

상태: 구현됨, 사용자 확인(2026-11-29, "agree that"). Closest pair 예제(`examples/closest_pair.cy`)에서 드러났다.

## 계기

O(n log n) 분할 정복의 첫 단계인 `points.sort_by_key(|p| p.x)`가 점 100,000개에서 몇 분이 걸렸다. `Span.sort` ·
`sort_by_key`가 삽입 정렬이었기 때문이다. 거기에는 "will be upgraded to pdqsort later on"이라는 주석이 달려 있었다.
ReleaseSafe에서 거꾸로 된 `int`를 정렬하는 데 20,000개가 5.6초, 40,000개가 22초 걸렸다(O(n^2)).

## 비교

- Rust: `sort` · `sort_by_key`는 안정 정렬(병합 계열, driftsort)이고 `sort_unstable`이 pdqsort다.
- Python: `list.sort`는 안정 정렬(Timsort)이다.
- Zig: `std.sort.block`(안정)과 `std.sort.pdq`(불안정) 가운데 고른다.
- Go: `slices.Sort`는 pdqsort(불안정)이고 `slices.SortStableFunc`가 따로 있다.

## 결정

1. `sort()` · `sort(less)` · `sort_by_key(key)`는 모두 안정 병합 정렬이다. `sort_by_key`는 이미 안정을 약속했고,
   `sort(less)`도 같이 약속한다(Rust · Python). 불안정 정렬(`sort_unstable`)은 필요가 드러날 때 따로 더한다.
2. 구현은 두 단계다. `sort_order`가 인덱스 `0..n`을 16개씩 삽입 정렬한 뒤 짝지어 병합한다. 이때 비교는 원소나 키를 보는
   클로저가 한다. 그다음 `sort_apply`가 원소를 그 순서로 바이트째 한 번 옮긴다. 원소를 복사하지 않으므로 복사할 수 없는
   원소의 `Array`도 같은 길을 쓴다. 키는 원소마다 한 번만 구한다. 추가 메모리는 인덱스 두 벌과 원소 한 벌이다.
3. 결과: 거꾸로 된 `int` 20,000개가 0.05초, 1,000,000개가 2.1초다(ReleaseSafe).

## 구현

`src/builtins/core.cy` `Span.sort` · `Span.sort_by_key` · `sort_order` · `sort_apply`. 테스트
`src/test/core/sort_merge.cy`.
