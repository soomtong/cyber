# 마지막 사용: 암시적 이동 · 갈래 안 이동 · 버퍼 재사용

`docs/study/11-design-principles-review.md` 2.4의 A ~ E를 어떻게 넣을지 정한 문서다. C(borrow의 비어휘적 lifetime)는
`project_borrow_model.md` "비어휘적 수명"에 있다.

## 결정 (2026-11-21, 사용자)

- A(IR 위 역방향 활성 분석): 따로 만들지 않는다. D와 E는 sema가 앞에서부터 move 상태를 따라가는 것으로 된다(Rust의 move
  검사와 같은 꼴). 뒤에서 다시 쓰면 오류이므로 "마지막 사용인지"를 미리 알 필요가 없다. 쓸 곳이 생기면 다시 본다.
- B(`Slice` 값 의미): 2.4 B가 말한 틀린 결과(`b := a.size_down(0)` 뒤 `a[0]`)는 이미 없어졌다(지금 CLI로 확인).
  `project_slice_append_aliasing.md` 결정 3(2026-11-17)이 API를 제자리 `&&` 메서드와 항상 복사하는 `-ed` 메서드로
  나누었기 때문이다. 대신 "받는 쪽이 마지막 사용이면 버퍼를 재사용한다"를 한다. 결과는 같고 복사만 줄어든다. 결정 3은 이
  안을 "성능만 바꾸는 최적화"로 버렸는데, 이번에 사용자가 넣기로 했다.
- D(암시적 move): 마지막 사용은 `move`를 적지 않아도 옮긴다. `NoCopy` 값을 값으로 넘기는 자리(인자, 초기값, 대입, 필드 ·
  원소)가 대상이다. 뒤에서 다시 쓰면 지금처럼 오류이고, 오류 문구가 옮긴 자리를 함께 짚는다. 복사 가능한 타입은 그대로
  복사한다.
- E(분기 안의 move): 제안대로 한다. 바깥 블록의 변수를 `if` 분기 안에서 옮길 수 있고, 옮기지 않은 분기의 끝에 소멸을
  넣는다. 합류 뒤에는 변수가 죽어 있다(쓰면 오류). 반복문 밖의 변수는 반복 본문에서 옮기지 못한다(다음 반복이 읽는다).

## 순서

1. D: 같은 블록에서 선언한 지역 변수의 암시적 move. 명시적 `move`와 같은 경로를 탄다(`semaOwn`이 `move x`와 같은 결과를
   만든다).
2. E: 분기 블록을 거친 move. 분기마다 move 상태를 되돌리고 합류에서 합친다.
3. B: 마지막 사용의 버퍼 재사용.

## D 구현 (2026-11-21)

- `sema_move.semaOwn`(값을 새 주인에게 넘기는 자리가 모두 거친다)이 복사하기 전에 `canMoveImplicitly`를 본다. `NoCopy`
  값이고 IR이 지역 변수 읽기이거나 지역 변수에서 시작하는 필드 사슬이면, `move_expr`의 본문을 뽑은 `semaMove`를 부른다.
  다음은 뺀다.
  - `@deinit`이 있는 구조체의 필드.
  - 부분 move된 지역 변수 전체.
  - 참조 매개변수와 borrow 타입.
- 명시적 `move`와 같은 `semaMove`를 거치므로 결과가 사용자가 `move x`를 적은 것과 같고, 그 뒤의 처리(IR `local.moved`,
  지역 변수 `.dead`, 블록 끝 소멸 생략)도 같다.
- 옮긴 자리는 `Chunk.moved_sites`(지역 변수 id → 노드)에 둔다. id가 새 지역 변수에 주어질 때(`pushLocalVar`) 지운다.
  죽은 지역 변수를 읽으면 'was moved at L:C. Borrow it with `&x` or clone it to use it here.'를 낸다(`semaLocal`).
- 전에 복사 오류였던 코드만 바뀐다. 테스트 둘을 고쳤다(`array_nocopy_literal_var_error.cy`는 move 뒤 사용으로,
  `move_use_after_error.cy`는 새 문구).

## E 구현 (2026-11-21)

- 블록에 `move_branch` 표지를 둔다. `semaIfBlock2`의 분기 본문은 `branch`이고, `semaIfStmt`의 바깥 블록은
  `if_outer`다(`else` 문장을 검사하는 동안만 `branch`). 조건식은 바깥 블록에서 평가된다. 첫 조건식의 move는 코드 리뷰
  수정(아래)에서 허용했다.
- `canMoveAcross`: 지금 블록이 `branch`이고, 지역 변수의 블록까지 사이의 블록이 모두 `branch` · `if_outer`면 옮길 수
  있다. 반복 본문, `begin:` 블록, `if` 언랩, `switch`는 표지가 없어 막힌다. 분기 안에서는 지역 변수 전체만 옮긴다(멤버
  move의 상태표는 같은 블록을 전제로 한다).
- 분기를 넘는 move는 `Chunk.branch_moves`에 쌓는다. 분기가 끝나면(`endIfBranch`) 그 분기가 옮긴 바깥 지역 변수를 다시
  `.local`로 돌려, 다음 분기가 살아 있는 값으로 검사하게 한다. 그리고 끝에 닿는 분기의 move만 모아 둔다.
- 합류(`joinBranchMoves`): 모은 지역 변수마다, 끝에 닿으면서 그 지역 변수를 옮기지 않은 분기의 끝에 소멸을 넣는다.
  - `if_block` 분기는 임시 문장 블록에 `semaDestructLocal`을 만들어 본문 끝(바깥으로 가는 `break` 앞)에
    잇는다(`spliceBranchEnd`).
  - `else` 문장은 바깥 블록에서 돌므로 바로 넣는다.
  - `else`가 없으면 마지막 분기 끝에 `break`를 더해 암시적 `else` 자리로 흘러 들지 않게 하고, 그 자리에 소멸을 넣는다.
  - 그 뒤 지역 변수를 `.dead`로 둔다. 더 바깥 블록의 지역 변수면 다시 `branch_moves`에 올려 바깥 `if` 문이 합친다.
- 런타임 플래그가 없다. 어느 경로로 합류해도 지역 변수가 죽어 있으므로 블록 끝의 상태가 컴파일 때 정해진다.
- 남은 것(반복 본문에서 옮긴 뒤 `break` · `return`, `switch` · `if` 언랩 분기)은 아래 "갈래 종류와 반복 본문"에서 했다.
- 테스트: `memory/move_implicit.cy` · `move_branch.cy`(소멸 순서를 로그로 비교) · `move_branch_use_after_error.cy` ·
  `move_loop_error.cy`.
- 코드 리뷰 수정(2026-11-21):
  - 분기 끝의 소멸은 모든 분기가 끝난 뒤에 만들어진다. 그래서 그 호출의 cancel pad가 뒤 분기의 지역 변수, 그 분기가 이미
    옮긴 지역 변수, 같은 분기에서 방금 소멸시킨 지역 변수를 살아 있다고 봤다(`else`에 관리형 지역 변수가 있으면
    'expected mapping to IR local' panic). 이제 `IfBranch.var_end`(분기가 끝나는 시점의 지역 변수 끝)를 둔다.
    `destructBranchEnd`가 `cancel_pad_var_end`와 지역 변수 상태를 그 분기 기준으로 맞춘 뒤 소멸을 만들고, 하나를
    소멸시킬 때마다 `.dead`로 둔다.
  - `else`가 없을 때 마지막 분기에 붙이는 `break` 앞에 바깥 블록 지역 변수의 소멸(`semaDestructBlock2`)을 넣는다. 다른
    분기의 `semaBreakTo`와 같은 모양이다.
  - `if` 문의 첫 조건식은 늘 평가되므로, 그 안의 move(지역 변수 전체)는 `if` 문이 있는 블록의 move로
    친다(`MoveBranch.if_cond`, `moveBlock`). 조건부로 평가되는 식(`and` · `or` · `if` 식 · `?else` · `!else`)과
    `else cond:`의 조건식은 계속 막고, `reportMoveAcross`가 원인에 맞는 문구를 낸다. `and` · `or`의 왼쪽과 `if` 식의
    조건은 늘 평가되지만 같은 내부 블록이라 막힌다. `while` 조건식과 `if` 언랩의 조건식은 옛 문구('declared in an outer
    block') 그대로다. (2026-11-22 코드 리뷰 수정에서 `while` 조건식은 새 문구로 막는다. 맨 아래 절.)
  - REPL(`persist_main`)의 최상위 지역 변수는 암시적으로 옮기지 않는다(`isPersistedMainLocal`, 지역 변수 id로 판정).
    move 상태가 다음 입력으로 넘어가지 않기 때문이다. 명시적 `move`는 받고, main 끝에서 죽은 최상위 지역 변수를
    `@untrackMainLocal`로 저장 목록에서 뺀다(`semaUntrackMovedMainLocals`). 최상위 지역 변수의 멤버 move는 오류다.
  - 테스트: `memory/move_branch_locals.cy` · `move_if_cond.cy` · `move_and_error.cy` · `move_if_expr_error.cy`(뒤에
    지움) · `move_else_default_error.cy` · `move_else_cond_error.cy`, lib 테스트 `session.zig`의 persist_main move.

## B 구현 (2026-11-21)

- `sema_call.reuseSliceBuffer`(`sema_call.semaCallFuncSymRec` 첫머리)는 `Slice`의 `appended` · `inserted` · `removed` ·
  `+`를 다룬다. 아래 조건이 모두 맞으면 `_reuse := move xs`, `_reuse.append(v)`, 결과 `move _reuse`로 바꾼다.
  - 수신자가 이 블록에서 선언한 지역 변수 이름 하나다. `Slice` 값 자체여야 하고, 참조나 borrow가 아니며, 빌려진 상태도
    아니다.
  - 지금 문장의 텍스트에 그 이름이 한 번만 나온다.
  - 블록의 뒤 문장이 그 이름을 말하지 않는다.
- 제자리 메서드는 버퍼가 유일하지 않으면 먼저 복사하므로(결정 3) 다른 값과 나눈 버퍼는 그대로다.
- "마지막 사용"은 C와 같은 텍스트 조사(`stmtText` · `countNames` · `lastNamingStmt`)로 판정한다. 지금 문장과 그 블록은
  `Chunk.stmt_ctx`(`semaStmts`가 문장마다 둔다)로 안다. 지역 변수가 이 블록 것이어야 하므로 반복문이 사이에 끼지 않는다.
- 빼는 것: `xs = xs.appended(v)`(이름이 두 번 나온다. 뒤에 넣었다, 아래 "이동한 지역에 다시 대입"), REPL 최상위, 멤버
  수신자(`s.xs.appended(v)`).
- 확인: `xs.removed(0)` 결과의 `ptr`이 `xs`의 것과 같다(`memory/slice_reuse_last_use.cy`). 성능 수치는 재지 않았다(복사
  하나가 빠진다).
- 코드 리뷰 수정(2026-11-21):
  - 제자리 메서드가 복사하지 않는 경우에 결과가 버퍼를 공유했다. 마지막 원소의 `remove`는 `size_down`만 하고, 빈 span의
    `append`는 바로 반환한다. 이제 제자리 호출 뒤에 `_reuse.own_buffer()`(`reserve_own(len)`)를 부른다. "결과는 같다"는
    전제는 이 호출이 지킨다.
  - overload 후보를 매칭하는 중의 move는 `Chunk.move_undo`에 적고, 후보가 맞지 않으면 `sema_move.undoMoves`가
    되돌린다(`sema_func.matchRtOverload`). `sema_move.semaMove`의 통째 · 멤버 move와 sink
    매개변수(`sema_move.noteMove`)를 적는다.
  - `#for` 본문은 같은 블록에 반복해 펼쳐지므로 `ct_inline.forRangeInner`가 `stmt_ctx`를 비워 재사용을 끈다.
  - 불일치 오류는 `Chunk.reuse_call`로 적은 메서드의 같은 순번 overload를 보인다(`reportCallFuncMismatch2`). 그래서 새
    목록 메서드와 제자리 메서드의 overload 선언 순서가 같아야 한다. 런타임 stack trace의 `Slice.remove`는 그대로 둔다.

## 이동한 지역에 다시 대입 (2026-11-21)

E · B 절의 "남은 것" 가운데 "이동한 지역에 다시 대입"과 `xs = xs.appended(v)`의 재사용을 했다(사용자: "continue").

- 대입문(`semaAssignStmt`의 지역 변수 분기)이 오른쪽을 검사한 뒤 지역 변수가 죽어 있으면, 옛 값의 소멸을 건너뛰고 지역
  변수를 되살린다(`reviveLocal`: `.local`로, `moved_sites`에서 뺌). 문장 전에 옮긴 경우와 오른쪽이 옮긴 경우가 모두
  해당한다. 런타임 플래그는 없다.
- 왼쪽 이름이 죽은 지역 변수면 `semaLocal`이 `assign_left`일 때만 읽기를 허용한다(`moved_sites`에 있는, 옮겨서 죽은 지역
  변수만).
- 오른쪽을 검사하는 동안 `Chunk.assign_revive`(`AssignRevive{id, block, prev}`, 안쪽 대입문은 사슬)를 둔다.
  `movesIntoAssign`이 참이면(같은 지역 변수, 지금 블록이 문장의 블록) `semaMove` · `canMoveImplicitly`가 바깥 블록 지역
  변수의 move를 받고 `branch_moves`에 올리지 않는다. 문장이 끝나면 살아 있으므로 반복문 · 분기의 합류가 볼 것이 없다.
  블록이 같아야 하므로 조건부로 평가되는 식과 람다 안은 그대로 막힌다.
- 선형이 아닌 흐름 셋을 막는다(`checkAssignMoveJump`, `semaBreak` · `semaContinue` · `semaBreakTo` · `semaContinueTo`).
  오른쪽이 지역 변수를 옮긴 뒤 그 지역 변수가 선언된 블록 안쪽 어딘가를 `break` · `continue` · `try` 본문의 실패한 `!`로
  떠나는 것이다. 이때 도착한 자리의 sema 상태는 지역 변수가 살아 있다고 본다.
  - 문장의 블록보다 안쪽 블록으로 가는 내부 `break`(`?else` 낮추기 등)와, 떠나는 블록 안에서 선언한 지역 변수는 괜찮다.
  - `return`과 함수 밖으로 나가는 `!`는 그 시점 상태로 소멸을 만들므로 괜찮다.
- 문장 전에 죽은 지역 변수는 선언한 블록에서만 되살린다. 반복 본문이면 첫 바퀴와 다음 바퀴의 상태가 다르고, 분기면
  분기마다 상태가 다르다. 같은 분기에서 옮기고 대입하는 꼴(`if c: take(x); x = R{}`)도 지금은 이
  오류다(`branch_moves`에서 빼면 되지만 하지 않았다).
- overload 후보를 매칭하는 중의 되살리기는 `MoveUndo.revive`로 적어, 후보가 맞지 않으면 다시 죽인다.
- REPL 최상위 지역 변수는 되살리지 않는다. 오른쪽이 런타임에 실패하면 옮겨진 지역 변수가 저장 목록에 남는다.
- B: `movesIntoAssign`이 참이고 문장이 `name = ...`이면(`assignsToName`) `reuseSliceBuffer`는 이름이 문장에 두 번일 때
  재사용한다. 뒤 문장 검사와 "이 블록의 지역" 조건은 이 꼴에서는 보지 않는다.
- 그 길에 고친 것: `?else`(`unwrap_or` · `unwrap_or_block`)가 새 값인 옵션을 `_temp`에 담지 않고 `_opt`로 바로 넘긴다.
  그래서 `NoCopy` payload가 풀린다.
- 테스트: `memory/move_assign.cy`(소멸 순서 로그) · `move_assign_outer_error.cy` · `move_assign_break_error.cy` ·
  `move_assign_try_error.cy` · `slice_reuse_assign.cy` · `unwrap_else_nocopy.cy`, lib 테스트 `session.zig`의
  persist_main move.
- 남은 것은 아래 "갈래 종류와 반복 본문"에서 대부분 했다. 그 절의 끝에 남은 것이 있다.

## 갈래 종류와 반복 본문 (2026-11-21)

위 절의 "남은 것" 가운데 셋을 했다(사용자: "continue"). 같은 분기에서 옮긴 뒤 대입, `if` 언랩 · `switch` 분기의 move,
반복 본문에서 옮긴 뒤 `break` · `return`이다. 모두 런타임 플래그 없이 sema의 앞방향 상태로 한다.

- 블록 종류: `MoveBranch.plain`을 더했다. 문장이 순서대로 도는 블록(`begin:`, 반복문의 블록들)이고, 그 안에서 바깥 지역
  변수를 옮기면 둘러싼 블록의 move로 친다. `canMoveAcross`는 지역 변수의 블록까지 `.none`이 아닌 블록만 있으면 받는다.
  `.none`으로 남은 것은 `try` 블록과 `else` 블록, `switch` 식의 case, `?else` · `!else` 블록, `and` · `or` · `if` 식의
  내부 블록이다.
- `Block.moves_start`는 블록이 시작할 때의 `branch_moves` 길이다. 그 뒤의 항목은 이 블록에서 한 move이거나 이 블록의
  문장이 분기를 합친 결과다. 즉 여기까지 오는 모든 경로에서 죽어 있다.
- 같은 블록에서 옮긴 뒤 대입(`movedInBlock`): 죽은 바깥 지역 변수가 지금 블록의 `moves_start` 뒤에 있으면, 대입이
  되살리고(`reviveLocal`) 그 항목을 `branch_moves`에서 뺀다. 블록은 그 지역 변수를 옮기지 않은 것으로 끝난다. overload
  후보를 되돌릴 때는 `branch_moves`를 후보 시작 때의 복사본으로 되돌린다(`sema_move.beginUndo` · `undoMoves`).
  2026-11-22까지는 `MoveUndo.branch` · `branch_taken`으로 항목 하나씩 되돌렸고, 이것은 틀렸다(맨 아래 절).
- `if` 언랩 문: `semaIfStmt`와 같은 틀(`IfBranch` · `endIfBranch` · `joinBranchMoves`)을 쓴다. 옵션 식은 첫 조건식처럼
  `.if_cond`에서 평가된다. `IfBranch`는 `if_block` 문장 대신 본문 머리의 포인터(`body`)를 갖는다.
- `switch` 문: case 본문 블록이 `.branch`다(`pushCaseBlock` · `popCaseBlock`, `SwitchInfo.moves`). `switch`는 빠짐없이
  다루므로 암시적 `else`가 없다. fallthrough case는 본문이 없어 분기로 세지 않는다. case 조건은 컴파일 타임 값이라
  move가 없다. `switch` 식은 식 안에서 평가되므로 하지 않았다.
- 반복문: 반복문마다 감싸는 블록 W를 둔다(`pushLoopWrap` · `popLoopWrap`, IR은 `block { loop }`). 반복 블록 L은
  `Block.loop_wrap`으로 W를 안다.
  - 반복 본문의 move는 `branch_moves`에서 L의 `moves_start` 뒤에 쌓인다. 지금 경로에서 죽어 있는 것만 남는다(끝에 닿지
    않는 `if` 분기는 `endIfBranch`가 되돌리고 뺀다).
  - `continue`(본문 끝의 암시적인 것 포함, `checkLoopMoves`): W 밖 지역 변수의 항목이 남아 있으면 옮긴 자리의 오류다.
  - `break`(`semaMovedBreak`): 남은 항목이 없으면 전처럼 L로 간다. 있으면 그 집합을 W에 적고(`Chunk.moved_breaks` ·
    `Chunk.break_moves`, W의 `Block.moved_breaks_start` · `break_moves_start`부터) W의 끝으로 뛴다. `break`마다 집합이
    달라도 된다(아래 "남은 다섯"의 "옮긴 집합이 다른 `break`들").
  - `return`은 그 시점 상태로 소멸을 만들므로 손대지 않는다.
  - L이 끝나면 남은 항목을 모두 되살린다(`restoreMoves`). 다음 반복에 닿지 않는 경로의 것뿐이다.
  - `popLoopWrap`: L 뒤, W 안에 `break`가 옮긴 지역 변수들의 소멸을 넣는다. 반복이 끝나서 나오는 길과 옮기지 않은
    `break`가 여기를 지나고, 옮긴 `break`는 건너뛴다. 그 뒤 지역 변수는 죽어 있고, 더 바깥 블록의 지역 변수면 둘러싼
    분기 · 반복의 move로 올린다.
  - `while:`(무한 반복)에 옮긴 `break`만 있으면 L 뒤가 닿지 않으므로 소멸을 넣지 않고, 반복문 뒤는 닿는다고 본다.
- `if` · `while` 언랩의 캡처가 `NoCopy` payload를 꺼낸다(`semaCaptureUnwrap`). 숨은 `_opt`를 분기 안에서 죽은 것으로
  두고, payload는 캡처 지역 변수가 갖는다. 뒤 분기에서는 `_opt`가 `none`이라 다시 살려 둔다. 변수에서 읽은 옵션은
  `.if_cond`의 암시적 move로 `_opt`에 들어온다. "변수에 담긴 `NoCopy` 옵션"을 `if` 언랩 쪽에서 푼 셈이다.
  - `for a |r|`는 캡처 전에 원소 타입을 보고 전의 복사 오류를 낸다(`reportNoCopy`). 캡처가 payload를 가져가면 오류가
    core의 `Array.next` 본문에서 나기 때문이다.
- 테스트: `memory/move_branch_kinds.cy` · `move_loop.cy`(소멸 순서 로그) · `move_loop_error.cy` ·
  `move_loop_continue_error.cy` · `move_loop_break_error.cy`(뒤에 지움) · `move_loop_after_error.cy` ·
  `move_try_error.cy`(뒤에 지움) · `unwrap_nocopy_capture.cy` · `move_unwrap_after_error.cy`.
- 남은 것은 다섯이다. 아래 "남은 다섯"에서 모두 했다.
  - `if` 식 · `switch` 식 분기의 move.
  - `try` 블록의 move.
  - 옮긴 집합이 다른 `break`들.
  - 멤버 수신자 재사용(`s.xs = s.xs.appended(v)`).
  - 변수에 담긴 `NoCopy` 옵션의 `?else`(`o ?else ...`).

## 남은 다섯 (2026-11-22)

위 절 끝의 다섯을 했다(사용자: "continue"). 새 런타임 플래그는 없다. 공통 수단은 "나중에 채우는 자리"다. 떠나는
문장(`break`, 실패한 `!`) 앞에 빈 IR `block` 문장을 두고, 문장 전체를 본 뒤에 그 자리에 소멸을
채운다(`MovedBreak.slot`). 떠나는 시점에는 다른 길이 무엇을 옮길지 모르기 때문이다. 채울 때의 지역 변수 상태는
`destructBranchEnd`가 그 자리 기준으로 맞춘다.

- 변수에 담긴 `NoCopy` 옵션의 `?else`: `?else`의 블록을 열기 전에 옵션을 소유한다(`semaElseOptionOwner`). 전에는 블록
  안의 `semaOwn`이 바깥 지역 변수를 옮기는 것이라 막혔다. 옵션 식은 늘 평가되므로 문장의 블록에서 옮기는 것이 맞다.
- 멤버 수신자 재사용(`reuseMemberSliceBuffer`, `semaAssignStmt`의 `accessExpr` 분기 첫머리): `s.xs = s.xs.appended(v)`를
  제자리 호출 `s.xs.append(v)`와 `s.xs.own_buffer()`로 바꾼다. 지역 변수 꼴과 달리 move가 없다(멤버가 받는 쪽이자 대상).
  - 조건은 다음이 모두 맞는 것이다.
    - 왼쪽과 수신자의 소스 텍스트가 같다.
    - 경로의 뿌리 이름이 오른쪽에 한 번만 나온다.
    - IR이 구조체 값의 `field` 사슬로 지역 변수(값 구조체 또는 `&&T` 지역 변수)에 닿는다.
    - 그 지역 변수가 빌려져 있지 않고 부분 move 상태가 아니다.
  - 참조(`^T`)를 거친 멤버는 뺀다. 인자가 다른 참조로 같은 객체를 고칠 수 있어 평가 순서가 보인다. `&T`는 쓰기가
    막히므로, 원래 오류를 그대로 내도록 뺀다.
  - 불일치 오류는 지역 변수 꼴처럼 `Chunk.reuse_call`로 적은 메서드 이름을 보인다.
- 옮긴 집합이 다른 `break`들: `semaMovedBreak`가 `break` 앞에 자리를 두고 그 `break`의 집합을
  적는다(`Chunk.moved_breaks`, `Chunk.break_moves`의 구간). `popLoopWrap`이 합집합 U를 구해, 각 자리에 U에서 그
  `break`의 집합을 뺀 것의 소멸을 채운다. 반복이 끝나서 나오는 길과 옮기지 않은 `break`는 전처럼 L 뒤에서 U를
  소멸시킨다. 집합이 다를 때의 오류는 없앴다.
- `try` 문(`sema_try_stmt`, `semaTryExit`): 본문 B, handler H, 감싸는 O가 모두 `.plain`이다. `TryCtx.track_moves`는
  `try` 문만 켠다(`scope` 문은 같은 `try_ctx`를 쓰지만 `.none`으로 남겼다).
  - 실패한 `!`마다, 그 시점에 B가 옮긴 바깥 지역 변수 집합 M_i를 적고 자리를 둔다(`Chunk.try_exits` · `try_moves`). B가
    끝나면 U_fail(M_i의 합집합)을 구한다. H에서는 U_fail이 죽어 있고, 각 자리에는 U_fail에서 M_i를 뺀 것의 소멸을
    채운다.
  - 문장 뒤에 죽는 집합 D는 B의 끝과 H의 끝이 둘 다 닿으면 M_end ∪ U_fail ∪ M_H이고, 한쪽만 닿으면 그쪽 것이다. B 끝의
    `break` 앞 자리에는 D에서 M_end를 뺀 것의 소멸을 넣는다. H의 끝에는 M_end 가운데 H에서 살아 있는 것의 소멸을 넣는다.
  - H를 검사하는 동안 U_fail을 `branch_moves`에 넣어 둔다. H 안의 `break` · `continue` · 바깥 `try`의 실패한 `!`가 그
    지역 변수를 옮긴 것으로 봐야 하기 때문이다. 이것을 빠뜨렸을 때는 안쪽 `try`의 H에서 실패한 `!`가 바깥 H의 끝에서
    이중 소멸을 냈다(`move_try.cy`의 `run4`).
  - `try_exits`는 `moved_breaks`와 따로 둔다. `try` 본문 안에서 바깥 반복문의 `break`가 나올 수 있어, 한 목록이면 구간이
    섞인다. 안쪽 `try`의 기록은 B가 끝날 때 복사해 두고 바로 줄인다(H의 `!`는 바깥 `try`의 기록이다).
- `if` 식 · `switch` 식: 문장과 같은 틀(`IfBranch` · `endIfBranch` · `joinBranchMoves`, `CaseMoves`)을 쓴다. 낮춘 꼴이
  문장과 같아서(결과 지역 변수에 쓰고 바깥 블록으로 `break`) 분기 끝의 소멸이 값 대입 뒤, `break` 앞에 들어간다. `if`
  식의 조건은 `.if_cond`다.
- `reportMoveAcross`는 지금 블록이 아니라 move를 막는 블록(지역 변수의 블록까지 가는 길의 첫 `.none`)을 보고 문구를
  고른다. `if` 식 분기 안에서 바깥의 `and`가 막는 경우 때문이다.
- `.none`으로 남은 것: `and` · `or`의 내부 블록, `?else` · `!else`의 블록, `scope` 블록.
- 테스트: `memory/unwrap_else_nocopy_var.cy` · `slice_reuse_member.cy` · `move_loop_breaks.cy` · `move_try.cy` ·
  `move_try_after_error.cy` · `move_try_loop_error.cy` · `move_expr_branch.cy` · `move_if_expr_after_error.cy`. 지운 것:
  `move_if_expr_error.cy` · `move_loop_break_error.cy` · `move_try_error.cy`.
- 남은 것: `and` · `or`의 왼쪽(늘 평가됨)의 move, `scope` 블록의 move. 아래 절에서 했다. 성능 수치는 재지 않았다.

## `and` · `or`의 왼쪽과 `scope` 블록 (2026-11-22)

위 절 끝의 둘을 했다(사용자: "continue"). 새 런타임 플래그도 새 IR도 없다.

- `and` · `or`의 왼쪽: 왼쪽 피연산자를 검사하는 동안만 식의 내부 블록을 `.if_cond`로 둔다(`semaLogicAnd` ·
  `semaLogicOr`). 그 뒤는 `.none`이라 오른쪽은 전처럼 막힌다. `moveBlock`은 `.if_cond`가 이어지는 동안 바깥으로 간다.
  `a and b and c`의 `a`는 두 겹이고, `if` 조건 안의 `and`도 두 겹이다. 사이에 `.none`(`?else`의 블록, 바깥 `and`의
  오른쪽)이 있으면 거기서 멈춰 막힌다.
  - 평가 순서: 왼쪽의 move는 오른쪽보다 먼저라, 오른쪽에서 그 변수를 읽으면 move 뒤 사용 오류다.
  - 왼쪽을 블록 밖에서 먼저 검사하는 방법은 왼쪽의 임시 지역 변수가 소멸하는 시점을 바꾸므로 쓰지 않았다.
- `scope` 블록: 바깥 S(`s`를 선언) · 가운데 mid(`_try_err`) · 본문 B가 모두 `.plain`이고 `TryCtx.track_moves`를 켠다.
  `try` 문의 본문과 같은 수단(`semaTryExit`의 자리, `Chunk.try_exits` · `try_moves`)을 쓴다. `try` 문과 다른 점은 실패한
  길이 끝에 닿지 않는다는 것이다(abort 뒤 오류가 나간다).
  - B가 끝나면 U_fail(실패한 `!`마다의 집합 M_i의 합집합)을 구하고, 각 자리에 U_fail에서 M_i를 뺀 것의 소멸을 채운다.
  - 실패한 길(`s.abort()` 뒤 `semaPropagateError`)은 U_fail을 죽은 상태로, `branch_moves`에 넣은 채 검사한다. 함수의
    `return`은 그 상태로 소멸을 만들고, 감싸는 `try` 문은 U_fail을 그 `!`가 옮긴 것으로 적는다.
  - 문장 뒤에는 B의 끝에서 죽어 있던 M_end만 죽어 있다. 끝의 `s.join()!`가 실패하면 M_end가 옮긴 집합이다.
  - `s` 자체는 옮기지 못한다(`canMoveAcross`가 `Local.scope_block`을 거절, 문구는 `reportMoveAcross`). 블록 끝의 join과
    실패한 길의 abort가 `s`를 읽는다.
  - fiber가 빌린 지역 변수는 `scope_borrows`로 블록 끝까지 빌려져 있어, 관리형 값의 move는 `semaMove`의 borrow 검사가
    막는다. 관리형이 아닌 값은 빌린 채 옮겨도 칸이 남아 있다(전부터 그렇다).
- `.none`으로 남은 것: `and` · `or`의 오른쪽, `?else` · `!else`의 기본값과 블록. 모두 조건부로 평가되고 식의 일부라,
  열려면 식마다 분기 합류가 필요하다. 하지 않기로 했다(오류 문구가 문장으로 옮기라고 안내한다).
- 테스트: `memory/move_logic.cy` · `move_logic_after_error.cy` · `move_scope.cy` · `move_scope_after_error.cy` ·
  `move_scope_self_error.cy`. `move_and_error.cy`(오른쪽)는 그대로다.

## 0.4.16..0.4.17 코드 리뷰에서 나온 수정 (2026-11-22)

`/code-review high from 0.4.16`의 6건이다(사용자: "let's fix them step by step. use sub agent as you can."). 모두
0.4.17에 들어간 결함이다. 릴리스 기록은 `docs/releases/unreleased.md`에 있다.

- `while` 조건식과 `while opt |v|:`의 옵션 식: 반복마다 평가되므로 반복문 밖 지역 변수의 move는
  오류다(`sema_stmt.checkLoopCondMoves`, 조건식을 검사한 뒤 `branch_moves`의 늘어난 부분을 본다). 전에는 본문의 move처럼
  기록됐다. 그래서 본문이 늘 `break` · `return`으로 떠나면 조건이 거짓인 길에서 이중 소멸이 났다. 반복문 밖의 `NoCopy`
  옵션 변수를 `while o |v|:`로 푸는 것도 같은 오류다. `for 0..take(x)`와 `for mk(y) |v|`는 한 번만 평가되므로 그대로
  된다.
- 조건식 안의 `if` 식: 합류 기준이 `.if_cond` 블록의 `varStart`여서 문장 블록의 지역 변수가 `branch_moves`에 남았다.
  이것을 반복 블록의 `restoreMoves`가 되살려 이중 소멸(또는 컴파일러 panic)이 났다. 이제 기준은 `.if_cond`를 건너뛴
  블록이다(`sema_move.moveBlockFrom`, `if` 식과 `switch` 식).
- `else` 조건식 안에 있는 `if` 식 분기의 move가 `.if_outer`를 지나 올라가 이중 소멸이 났다. 그래서
  `MoveBranch.else_cond`를 더했다. 이것은 `else` 조건식을 검사하는 동안 바깥 블록에 붙는 종류이고, `canMoveAcross` ·
  `reportMoveAcross`가 `.none`처럼 막는다.
- `for xs |i, x|:`의 캡처와 인덱스는 본문에서 옮길 수 있다. 캡처는 본문과 함께 끝난다. 본문 끝과 `continue`가 본문
  블록을 떠나기 전에 살아 있는 캡처를 소멸시킨다. `endPlainBlockMoves`만으로는 `continue`의 길에서 이중 소멸이나 누수가
  났다. 전에는 `restoreMoves`가 이미 빠진 지역 변수 id로 `varStack`을 읽어 컴파일러가 죽었다.
- overload 후보 되돌리기: 인자 안의 `if` 식이 합류하며 자기 항목을 이미 뺀 뒤에 `undoMoves`가 `branch_moves`의 꼬리를
  뺐다. 그래서 바깥 블록이 옮긴 다른 지역 변수의 기록이 사라졌다. 이제 후보를 시작할 때 `branch_moves`를 복사해 두고,
  실패하면 복사본으로 되돌린다. `break_moves` · `moved_breaks` · `try_exits` · `try_moves`도 시작 때 길이로
  줄인다(방어적, 오동작은 만들지 못했다).
- `xs = xs.appended(v)`의 버퍼 재사용: 인자가 문장을 떠날 수 있으면 건너뛰고 복사한다(`sema_call.canLeaveAssign`). 문장
  텍스트에 `break` · `continue`가 있거나, `try` 본문 밖에서 선언한 지역 변수이고 `!`가 있을 때다. 대입 꼴은 인자보다
  먼저 `xs`를 옮기므로 `checkAssignMoveJump`가 0.4.16에서 되던 코드를 거절했다. 멤버 꼴과 선언 꼴은 문제가 없다.
- 재사용 경로의 호출 기록(`sema_call.recordCallRef`): 제자리 메서드는 사용자가 적은 메서드로 한 번만 기록하고
  `own_buffer`는 기록하지 않는다. 전에는 한 호출 노드에 선언 둘이 기록돼 LSP의 매개변수 이름 inlay가 빠졌다.
- 확인하지 못한 것: 조건식 안의 `switch` 식(그 자리에 넣는 문법이 없다), 문장 텍스트에 보이지 않는 점프가 있는 대입 꼴.

## 다중 대입 (2026-12-01)

- `xs, n = xs.appended(v), n + 1`은 버퍼를 재사용하지 않고 매번 복사했다(Release 3만 번에 2.0 ms 대 340.7 ms).
  `assignsToName`이 `assign_stmt`만 보았고, `semaMultiStmt`가 오른쪽을 먼저 계산하는 동안 `assign_revive`가 없었다.
- 이제 `semaMultiStmt`가 쌍마다 왼쪽 지역 변수(`placeLocal`, 숨은 지역 변수 · 세션 최상위 제외)의 `assign_revive`를 두고
  오른쪽을 계산한다. 그 오른쪽이 지역 변수를 옮겼으면 저장 단계의 바깥 지역 변수 검사(`reportAssignMovedOuter`)를
  건너뛴다(`AssignOptions.moved_by_right`). 재사용 조건은 단일 대입과 같다. 문장 전체에서 이름이 두 번 나와야 하고,
  `canLeaveAssign`이면 복사한다.
- 같은 문맥이라 `r, n = eat(move r), n + 1`도 반복 본문에서 된다(단일 대입 `r = eat(move r)`와 같다). 다른 오른쪽이
  `r`을 읽으면 'was moved' 오류다.

