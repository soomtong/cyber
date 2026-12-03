# `m[k]`는 자리, `Map.get_or_put` (2026-12-03)

상태: 구현됨, 사용자 결정(2026-12-03, "제자리에서 바뀜", "get_or_put(k, v)"). 1.0 전이라 깨지는 변경을 받는다.

## 계기

역색인 예제(`examples/inverted_index.cy`)는 낱말마다 posting 목록을 쌓는다. `m[k].append(x)`가 컴파일되고 실행되는데 맵의 값은
그대로였다. `m[k]`가 `@index`로 값을 복사해 돌려주고, 메서드는 그 임시를 바꾼 뒤 버렸다(F-259). `&&` 메서드(`m[k].inc()`)도
같았다. 필드 대입 `m[k].n = 5`는 'CompileError: TODO', `&m[k]`는 'Cannot borrow. Missing `@index_addr`.'였다. 쓰는 쪽은 `v := m[k]; v.append(x); m[k] = v`로 값을 통째로 빼고 넣어야 했다. 없는 키에 기본값을 넣고 바꾸는 꼴
(`counts[w] = (counts.get(w) ?else 0) + 1`)도 키를 두 번 찾는다.

## 비교

- Python: `d[k]`는 객체 참조라 `d[k].append(x)`가 제자리에서 바뀐다. 없는 키는 `d.setdefault(k, [])`(값을 돌려줌)나
  `collections.defaultdict`.
- Rust: `m[&k]`는 읽기만(`Index`, `IndexMut`이 없다). 바꾸기는 `m.get_mut(&k)`, 없으면 넣기는
  `*m.entry(k).or_insert(0) += 1`. 돌려준 `&mut V`가 살아 있는 동안 맵을 빌린 것으로 본다.
- Swift: `d[k, default: []].append(x)`가 제자리에서 바뀐다(값 타입이지만 accessor가 자리를 준다).
- Zig: `getPtr(k)`, `getOrPut(k)`(`found_existing`과 `value_ptr`), `getOrPutValue(k, v)`. 포인터는 다음 삽입까지 유효(검사 없음).
- Go: `m[k]`는 값이라 `m[k].f = 1`은 컴파일 오류, 슬라이스 값의 `append`는 다시 넣어야 한다.

## 결정

1. `m[k]`가 바꾸는 자리에 오면(메서드 호출의 수신자, 필드 대입, `+=` 같은 복합 대입) 맵 안의 값을 바꾼다. Map · HashMap에
   `@index_addr(key) -> scope &V`를 두어 `sema_access.semaIndexExpr`가 이미 쓰던 `@index_addr` 우선 경로를 탄다. 읽기
   (`v := m[k]`, 인자)는 전처럼 복사다. 없는 키는 전처럼 `panic: MissingKey`.
2. `m[k] += x`도 맵 안의 값에 바로 더한다(키를 한 번 찾는다). `@set_index`로 다시 넣지 않는다.
3. `get_or_put(key, val) -> scope &&V`: 키가 없으면 `val`을 넣고, 맵 안의 값을 빌려 준다. Python `setdefault`, Rust
   `entry().or_insert()`, Zig `getOrPutValue`와 같다. 이름은 Zig를 따랐다. `counts.get_or_put(w, 0).* += 1`,
   `index.get_or_put(word, {}).append(p)`.
4. 맵을 바꾸는 메서드(`@set_index` · `set` · `remove` · `try_remove` · `clear`와 내부 `grow` · `resize`)는 수신자를 `&&`로 받는다.
   전에는 `&`라 `r := &m['a']` 뒤 `m.remove('a')`가 컴파일되어 `r`이 해제된 값을 가리킬 수 있었다. 이제 빌림 검사가
   'Expected exclusive access. There is another active borrow to `m`.'으로 막는다(`get_or_put`의 결과도 같다).
5. 따라서 `^Map`을 바꿀 때는 `^Array`처럼 `.*`를 쓴다(`m.*[k] = v`). `&Map` 매개변수로 받은 맵은 바꿀 수 없고 `&&Map`으로 받는다.
   `@set`처럼 객체 안의 맵에 쓰는 메서드는 `&&T` 수신자.
6. 전역 맵의 `&&` 메서드 호출과 `G[k] = v`도 된다: 전역을 잠시 꺼내 빈 값(`@init_record`)을 두고 끝나면 되돌린다
   (`sema_move.takeGlobal`). `G[k] += v`는 1번의 자리 경로라 꺼내지 않는다.
7. `for maps |m|:`처럼 `NoCopy` 원소를 복사하는 순회의 오류를 빌려 쓰라는 안내로 바꿨다:
   '`Map[int, int]` can not be copied into `m` (`NoCopy`). Borrow each element instead: write `&m` in the capture.'

## 구현

`src/builtins/core.cy`(`@index_addr` · `get_or_put`, 수신자 `&&`), `src/builtins/core.zig`(`@scope_ptr_to_ex_borrow`:
`@scope_ptr_to_borrow`의 `&&T`판), `src/sema_assign.zig`(`semaAssignToIndexStmt`의 `op_assign`과 전역 꺼내기),
`src/sema_move.zig` · `src/sema_init.zig`(빈 레코드 값), `src/sema_stmt.zig`(순회 오류 문구). 테스트 `core/map_place.cy`,
`core/map_place_borrow_error.cy`, `core/map_get_or_put_borrow_error.cy`.

## 한계

- `m[k]` 자리는 키가 있어야 한다. 없으면 panic이고 Swift `default:` 같은 꼴은 없다(`get_or_put`을 쓴다).
- Rust `Entry`처럼 "있었는지"를 알려 주지 않는다. 필요하면 `contains` 뒤 `get_or_put`.
