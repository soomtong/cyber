# `scope` 함수의 반환 요약으로 호출 쪽 표시의 빈틈을 막는다 (2027-01-01)

상태: 결정(에이전트, 2027-01-01, 사용자가 맡긴 심각도 순 버그 수정 중). 구현됨(N-325, `src/sema_alias.zig`).

## 구멍

지역 변수가 `scope` 호출의 결과를 잡으면, 호출 쪽은 `scope` 인자가 빌려주는 맨 위 리스트(`collectArgSlices`,
필드의 리스트 포함)만 표시한다. 함수가 그보다 안쪽 리스트, 곧 리스트 원소 안의 리스트로 빌리면(`&self.es[0].items[0]`,
`self.rows[0].span()`, 재귀 타입의 `a[0].kids.span()`) 그 리스트는 표시되지 않는다. 그러면 복사본으로 원소를 바꿀 때
(`t := h.es[0].items; t[0] = mk(100)`) 지역 변수가 해제된 메모리를 가리킨다. 호출 쪽은 함수 본문을 보지 않으므로 어느
리스트로 빌리는지 모른다. 원소 타입만으로 고르던 `spanElemsMarked`(N-323)는 같은 원소 타입의 형제 필드(`Bag{its []It,
rows [][]It}`)나 재귀 타입을 구별하지 못한다.

## 결정

함수 쪽에서 반환값을 요약하고, 호출 쪽 판정은 모든 본문을 검사한 뒤로 미룬다.

- `Func.scope.inner`: `scope` 함수의 `return`(`sema_borrow.checkReturnOwners`)에서 값이 맨 위가 아닌 리스트로 빌리는지
  본다(`noteScopeReturn`). 자리까지 가는 길에 원소가 메모리를 가진 리스트가 다른 리스트의 원소 안에 있으면
  참이다(`innerChain`). 원소가 메모리를 갖지 않는 리스트(`ns []int`)의 칸이면 그 주인 리스트부터 본다.
- 안쪽 리스트의 칸 자체를 돌려주는 경우(`&cs[0][0]`)도 참이다. 결과를 그대로 잡아도, 다음 문장이 그 지역 변수를 거쳐
  원소의 메모리로 빌리면(`v0 := h.fst(); v := &v0.ns[0]`, `t.span()`) 안쪽 리스트가 표시되지 않기 때문이다.
- 반환값이 다른 `scope` 호출의 결과이면(`return self.fst()`, `&self.fst().ns[0]`) 그 함수로 가는 간선을 남기고
  (`Compiler.scope_edges`), 모든 본문을 검사한 뒤 고정점으로 전한다. 빌려주는 리스트가 안쪽이면(`g(&self.es[0])`) 바로
  참이다. trait 메서드는 그 trait을 구현한 타입의 구현 함수 중 하나라도 참이면 참이다.
- 반환값이 지역 변수나 가지 값처럼 여기서 따라가지 않는 꼴이면 `scope` 매개변수의 타입으로 판정한다(`typeInner`:
  리스트 원소 안에 대상을 가질 수 있는 관리 원소의 리스트가 있으면 참). 보수적이다.
- core의 함수(`span()`, `first()`)는 인자 자체의 일부를 돌려주므로 요약하지 않는다. 인자가 그것을 보여 준다.
- 호출 쪽: 지역 변수(`holdSliceBuffers`)나 루프 · `switch`(`markLiteralBorrows`의 `noteIterKeeps`, N-332: 대상에서
  필드 · 역참조 · builtin 수신자 · `scope` 인자 · 숨은 리터럴 지역 변수를 따라 내려간다. span을 돌려주는 호출을 도는
  루프는 버퍼를 표시하므로 `exact_span`)가 `scope` 호출의 결과를 잡으면 기록한다. trait 메서드는 타입들이 `with`로
  선언한 구현(`Type.impls`)을 모두 본다(N-331, `zimpls`는 질의 캐시일 뿐이다). 타입 규칙은 `str`을 잎으로, trait
  객체를 참으로 본다(N-333, N-331)
  (`Compiler.scope_keeps`). `return`은 요약으로 전하므로 기록하지 않는다. `semaReachedFuncs` 뒤
  `checkScopeKeeps`가 고정점을 계산하고, 참인 함수의 결과를 잡은 곳을 오류로 한다: '`{}` can borrow into a list inside
  an element of a list or a vector that `{}` is lent, which the call does not mark, so the borrow cannot be checked while a local or
  a loop keeps it. Keep that inner list in a local first.'

## 검토한 다른 방안

- 호출 쪽에서 타입만으로 막기: 인자가 안쪽 리스트를 가질 수 있으면 오류. 흔한 메서드(`self.xs.span()`인데 다른 필드
  `es []E`의 `E`가 `[]str`을 가질 때)까지 막아 기존 시험(`alias_scope_*`)이 깨진다.
- 실행 시간에 결과가 가리키는 버퍼를 표시: 원소를 가리키는 포인터에서 버퍼 머리를 찾을 수 없다.
- 함수 쪽에서 금지: 잡지 않고 쓰는 호출(`print(h.fst().ns[0])`)까지 막는다.

## 벡터 (N-326, 2027-01-01)

호출 쪽 `collectHeldSlices`는 벡터 필드(`vs [2][]It`) 안의 리스트를 모으지 않는다. 그래서 벡터 원소 안의 리스트도
안쪽 리스트와 같이 센다(`inVector`, `typeInner`에서 벡터 원소는 리스트 원소처럼 본다).

## span을 그대로 잡기 (N-329, 2027-01-01)

span 값을 그대로 잡은 지역 변수는, 뒤 문장에서 그것을 거쳐 빌릴 때 span이 가리키는 버퍼를 실행 시간에 표시한다. 그래서
그 리스트 자체는 표시되지 않아도 되고, 그 버퍼의 주인(리스트를 원소에 가진 리스트)만 표시되면 된다. 요약을 두 단계로
나눈다.

- `Func.scope.inner`: 표시가 필요한 리스트가 안쪽이다(앞 절).
- `Func.scope.inner_deep`: 그 리스트의 주인까지 안쪽이다(`h.aa[0].bs[0].items.span()`, 원소 안의 벡터).
- span을 그대로 잡는 곳(`ScopeKeep.exact_span`)은 `scope_inner_deep`만 본다. 결과 안으로 빌리는 곳은 `scope_inner`를
  본다. 간선은 결과 안으로 빌리면(`through`) 부른 함수의 `scope_inner`를 `scope_inner_deep`으로 전한다.
- 가지가 주는 span을 그대로 잡는 것도 같다. 모든 가지 값이 span이고 그 리스트를 가진 리스트가 다시 읽을 수 있는
  경로여야 한다(`BranchLocal.span_ok`, `spanOwnersMarked`). 아니면 가지 오류다(`cube[k + 1][0].span()`).
- core 모듈이 Cyber로 선언한 함수(`Slice.span`)는 프로그램의 함수로 세지 않는다(`scopeCalleeOf`).

## 리스트 원소를 돌려주는 호출의 합성 (N-330, 2027-01-01)

`e0()`가 `&self.es[0]`를, `it0(e)`가 `&e.items[0]`을 돌려주면 둘 다 `scope_inner`가 거짓이지만, 합치면 `es[0].items`(안쪽
리스트)에 닿는다. 요약에 단계를 하나 더한다.

- `Func.scope.elem`: 빌려준 리스트의 원소 자리나 그 안을 돌려줄 수 있다(`&self.es[0]`, `self.es.span()`, 따라가지 못한
  부분, 매개변수 재대입).
- 간선과 keep은 호출 하나가 아니라 호출 사슬을 기록한다(`Compiler.scope_chain`, `appendChain`): 바깥 호출과, 그
  인자가 결과이거나 그 안의 자리인 호출들(`it0(id(self.e0()))`, `self.e0().sub()`). 사이의 builtin(`[0]`)은 결과 안의
  자리로 센다(`direct` 거짓).
- `chainState`가 안쪽 호출부터 접는다. 앞의 결과가 `scope_elem`이면 바깥 호출이 빌리는 리스트는 원소 안에 있으므로,
  바깥 호출이 `scope_elem`이거나 결과 안의 자리를 넘기면 `inner`, `scope_inner`이거나 결과 안의 자리를 넘기면 `deep`.
  앞의 결과가 `inner`면 바깥 결과는 그 메모리 안이라 `deep`으로 본다(보수적).
- 간선 `ScopeEdge.elem_level`: `from`이 사슬의 결과 안으로 빌릴 때, 사슬이 `scope_elem`이면 결과 안의 리스트가 모두
  표시되지 않는다고 보고 잰 단계(`innerChain`의 `root_elem`)를 `from`에 더한다.
- 그대로 잡는 span(`spanit(h.e0())`)은 `deep`일 때만 오류다.
- 벡터의 원소(`&self.vs[0]`)를 돌려주는 것도 `scope_elem`이다.

## 옵션 · case 안의 빌림 (N-365, 2027-01-02)

호출은 인자가 옵션 · case에 든 빌림을 따라가 표시하지 않는다(`collectHeldSlices`, 다른 갈래면 포인터가 쓰레기). 그래서
함수가 그런 빌림을 돌려주면 그 너머 리스트는 어느 호출도 표시하지 않는다. 요약에 세 표지를 더한다(`Func.scope`는
`ScopeSummary` packed struct가 됐다).

- `case_ref`: 인자의 옵션 · case payload에서 읽은 빌림, 또는 그런 옵션 자체를 돌려줄 수 있다(`return h.od.?`,
  `return h.od`). 매개변수 자신의 payload(`p.?`)는 호출자가 넘긴 것이라 세지 않는다.
- `case_inner`: 그 빌림 너머의 리스트 안으로 빌려 돌려줄 수 있다(`&self.q.?.rows[0][1]`).
- `case_param`: 옵션 매개변수 자신의 payload 너머 리스트로 빌린다(`&p.?.b.its[0]`). 호출자는 그 자리에서 만든
  리터럴만 따라가므로, 사슬의 호출이 필드 · 지역의 옵션을 받으면(`ChainItem.case_place_arg`) 그 단계가
  `case_inner`다.
- 사슬은 안쪽 결과가 `case_ref`이고 바깥이 그 안을 빌리면(`elem`, `inner`, 결과 안의 자리) `case_inner`다
  (`dd(hodd(&h))`). keep은 `case_inner`면 오류다.
- 간선은 돌려주는 호출에 옵션에서 꺼낸 빌림이나 그런 옵션을 넘기면(`return dd(h.od.?)`, `return d3(h.op)`,
  `ScopeEdge.arg_case`) 부른 함수를 `case_ref`로, 그 안으로 빌리면 `case_inner`로 한다. 자기 옵션 매개변수를 그대로
  넘기면(`return d3(p)`, `ScopeEdge.arg_param`) `case_param`을 전한다.
- 가지 안 `scope` 호출(`hod(&h) ?else &e`)은 `ScopeKeep.branch_call`로 기록해 `case_ref`면 오류다. 전에는 인자 타입에
  옵션 빌림이 있으면 막았는데(af28345a), 함수가 그것을 돌려주지 않는 꼴(`getd(&h)`)까지 막아 요약으로 바꿨다.
- `case_param_ref`(리뷰 반영): 자기 옵션 매개변수의 payload에서 읽은 빌림이나 그 옵션 자체를 돌려준다
  (`return o.?`, `return o`). 사슬의 호출이 필드 · 지역의 옵션을 받으면 그 단계가 `case_ref`다. 간선은 자기
  payload에서 꺼내 넘기면(`return d2(p.?)`, `ScopeEdge.arg_param_payload`) `case_param_ref`, 그 안으로 빌리면
  `case_param`을 전한다. 인자가 그 자리 리터럴이면(`d3(?P2(p))`) 따라가므로 세지 않는다.
- 관리 payload도 빌림을 담으면(`?HB`, `HB{d &D, xs []int}`) 그 빌림은 따라가지 않는 것으로 본다
  (`unfollowedPayload`).
- 지역의 옵션은 선언 뒤 필드의 사본을 담을 수 있어 리터럴로 초기화했어도 자리로 본다(`unw3(oc)`는 오류, 닫힌 쪽
  과잉 거부). trait 메서드는 모든 구현의 표지를 합친다.
- 남은 것: 맵 값 안 리스트(N-240). 가지 없이 지역에 잡는 것은 요약으로 막지만, 갈래를 확인하며 따라가는 표시(옵션이
  some일 때만 payload 너머를 표시)가 있으면 오류 대신 표시할 수 있다.

## 남은 것

- trait 메서드의 결과는 지역 변수가 잡을 수 없고('A method of the trait object returns a borrow. ...' 오류), 루프는
  호출 결과를 keep으로 기록하지 않는다. 그래서 세션의 나중 입력이 trait에 안쪽 리스트로 빌리는 구현을 더해도 앞 입력의
  keep은 없다. trait 호출을 도는 루프는 루프 쪽 표시(N-324, 남은 구멍은 등록부)가 지킨다.
- 반환 요약의 `scope` 매개변수 읽기는, 본문 어디서든 그 매개변수에 대입하면(`t = &t.kids[0]`) 매개변수 타입으로
  판정한다(`noteScopeParamWrite`).

- 요약은 컴파일 단위(한 `compile`) 안의 간선으로만 전한다. REPL 세션에서 앞 입력의 함수는 그때 정한 표지를 그대로 쓴다.
- 반환값이 지역 변수를 거치면 타입으로 판정하므로, 안쪽 리스트를 가진 매개변수 타입의 함수는 얕게 빌려도 결과를 잡을 수
  없다. 안전 쪽 오탐이다.
