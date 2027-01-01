# 가지 식이 준 빌림의 표시를 갈래 안에서 정한다 (2027-01-01)

상태: 결정(에이전트, 2027-01-01, 사용자가 맡긴 심각도 순 버그 수정 중). 안 B를 지역 변수 소비처(N-220)에 구현했다.
호출 인자(N-234)와 `scope` 인자(N-336)도 같은 조건으로 구현했다(`markBranchArg`, `collectBranchPlaces`). 루프 ·
`switch` 캡처 소비처(N-338 · N-340)는 남았다.

## 구현 (N-220)

- `_branch` 지역은 문장 앞에 둔다(`prepareBranchTag`, 문장 글에 `else`나 `switch`가 있을 때). 지역 변수의 표시는 문장의
  숨은 지역이 사라진 뒤에 만들어지므로(`holdSliceBuffers`), 가지 식 안에서 선언하면 읽을 수 없다. 같은 함수에서 살아
  있는 `_branch`에 빈 필드(4비트 16개)가 있으면 다시 쓴다.
- 필드는 갈래 값의 `set_local` 뒤에 쓴다(`endBranchTag`). 그 갈래에서 만든 `alias_created` 항목과 갈래 값(`BranchVal`)에
  조건(`BranchCond`: 필드 마스크와 값)을 더하고, 안쪽 가지 식의 조건 위에 바깥 갈래의 필드를 더한다. 루프에서 다시 돌 때
  남은 옛 필드는 바깥 필드가 걸러낸다.
- `?else` · `!else`는 값을 먼저 계산하므로 필드를 1로 두고 기본값 갈래가 끝날 때 2로 쓴다. 값 쪽 경로는 조건 없이 둔다
  (계산될 때 이미 읽혔다).
- `#for`로 만든 `switch` case는 필드 값(15)보다 많을 수 있다. 16번째부터는 필드를 0으로 지우고 조건을 붙이지 않는다
  (경로를 예전처럼 다시 읽는다). 빈 필드가 없는 가지 식도 조건 없이 둔다(`repro/n220_switch_ct_cases.cy`).
- 리뷰 반영: 값이 빌림이 아닌 가지 식(`v := if (a) 1 else 0`)은 첫 갈래 끝에서 필드를 돌려준다(뒤 필드를 아무도 안 가졌을
  때만). 문장의 `else` · `switch` 수보다 빈 필드가 적으면 새 `_branch`를 둔다. 필드가 없는 빌림 가지 식의 항목은
  `BranchCond.untagged`로 표시해 안쪽 조건만으로 가리지 않는다(예전처럼 다시 읽고, 맵 항목은 N-320 오류). 주소 · 크기
  지역(`_baddr` · `_bsize`)은 함수에 한 쌍을 두고 다시 쓴다. `_hold` 그룹처럼 범위를 나중에 읽는 표시만 새 쌍을 얻는다.
- 표시는 `if (_branch & mask) == value`에서만 주소 · 크기를 숨은 지역에 읽고, 아니면 크기 0으로 둔다(`guardRange`). 같은
  경로라도 조건이 다르면 중복으로 보지 않는다.

## 구멍

`if` · `switch` 식, `?else` · `!else`가 리스트 원소 안으로 빌리는 값을 주면(`if (b) &xs[i][0] else &d`) 런타임 표시는
경로 위 리스트의 버퍼를 표시해야 한다. 그래야 사본으로 원소를 바꿀 때 panic한다.

- 지역 변수가 잡으면 `holdSliceBuffers`가 문장 뒤에 모든 갈래의 경로를 다시 읽는다. 고르지 않은 갈래의 인덱스도 읽어서
  `i == 9`일 때 `if (i < 1) &xs[i][0] else &d`가 범위 밖 panic한다(N-220).
- 바로 인자로 넘기면 아무것도 표시하지 않는다. callee가 사본으로 쓰면 해제된 메모리를 읽는다(N-234). `scope` 호출의
  인자(N-336), 가지 span 루프(N-338), 가지 `switch`(N-340)도 같다.
- 배타 인자가 있는 호출은 `checkArgBorrows`가 실제 포인터로 겹침을 본다(`memory/slice_share_arg*.cy`, N-218). 이것은
  그대로 둔다.

## 기각한 안

가지 인자를 컴파일 오류로 하는 안(참조 가지의 `checkBranchArg`처럼)은 N-218 시험이 확인하는 맞는 프로그램을 막아서
되돌렸다.

## 안 B: 갈래 태그 (먼저 한다, 약 300 ~ 400줄)

- 가지 식 앞(`pushBlock(outer)` 전, `_temp` 옆)에 정수 `_branch` 지역을 0으로 둔다. 각 갈래는 `set_local` 뒤에 잎
  번호를 쓴다. 안쪽 가지 식은 바깥 번호에 기준값을 더해 같은 지역을 쓴다.
- 소비처는 지금처럼 경로를 다시 읽되, `if _branch == leaf:` 안에서 주소 · 크기를 구하고 밖에서는 크기 0으로 둔 뒤
  `markRange`를 부른다. 크기 0 표시는 기록만 되고 아무것과도 겹치지 않는다(`core.zig` `borrowMark`).
- 소비처: 지역 변수(`holdSliceBuffers`, N-220), 호출 인자(`markCallArgs`의 `slice_args` 뒤, `checkArgBorrows` 뒤,
  `.initTemp()`와 `call_marks`, N-234), `scope` 인자(`collectSlicePlaces`의 가지 지역, N-336), 루프(`markLoopBranches`,
  `markOuterSlices`의 숨은 지역 추적, N-338), `switch`(`CaptureMark`, N-340).
- N-319의 계산 인덱스 오류와 맵 키 건너뜀(N-226 · N-242)은 남는다.

## 안 A: 갈래가 범위를 쓴다 (나중)

- 가지 식 앞에 `BorrowRanges_` 지역(주소 · 크기 · 원소 주소 K벌, 0)을 둔다. 각 갈래가 `set_local` 뒤에 자기 경로의
  범위를 쓴다(`sliceBufferArgs`). 소비처는 그 필드를 `@borrow_mark`에 넘긴다. 계산 인덱스도 갈래 안에서는 살아 있어
  N-319 오류까지 풀 수 있다. 약 600 ~ 800줄.

## 주의

- 범위 · 태그는 `joinBranchOwner`(`noteBranchValue`) 때가 아니라 갈래 값의 `set_local` 뒤에 쓴다. 그 전에는 값이 아직
  계산되지 않았다.
- `stmtMark` · `resetStmt`에 새 목록을 넣는다(오버로드 후보를 다시 분석한다).
- 표시는 소비처에서 만든다. 갈래 안에서 만들면 `checkArgBorrows`보다 먼저 걸려 N-218의 panic 문구가 바뀐다.
- 함수의 지역은 256개가 한도다(`checkLocalLimit`). 지역은 빌림 타입의 가지 식에만 둔다.
