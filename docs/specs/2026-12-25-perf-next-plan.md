# 다음 성능 작업 계획: std 기본 연산, ownership을 쓰는 MIR 최적화, 컴파일 비용

작성일 2026-12-25. 상태: 끝남(2026-12-28). 0 ~ 3단계를 마쳤고, 사용자가 할 일은 끝났다고 보아 지연 코드 생성과 관문
다시 재기는 하지 않았다. 처음 작성 때는 구현하지 않은 계획이었다. 사용자(2026-12-25)가 MIR 뒤의 성능 최적화를 어떤 방식으로 이어 갈지
검토하고, 결과로 작업 계획 문서만 남기라고 했다. 구현은 다른 세션이 이 문서를 보고 한다.

앞선 계획은 `docs/specs/2026-12-24-jit-plan.md`다. 그 계획의 0 ~ 3단계(측정, 바이트코드 개선, MIR 최적화, 호출의 빠른
길)는 끝났고 JIT 관문의 판정이 남아 있다. 이 문서는 그 관문 앞에 둘 일을 정한다.

## 1. 요약

- 계산만 하는 코드는 이미 Python의 0.27배, Lua의 0.63배 시간이다(`docs/performance.md`). 이 값은 옵션의 함수 값을
  캡처로 옮긴 뒤에 잰 것이다. `HANDOFF.md`의 0.32배와 0.70배는 그 전의 값이다.
- 반대로 텍스트, 맵, 정렬, JSON, 정규식은 Python보다 2.2 ~ 11배 느리다. Python · Perl · Shell을 대신한다는 목표에서 아픈
  자리는 뒤쪽이다.
- 뒤쪽 벤치의 시간은 84 ~ 98%가 바이트코드다. 네이티브 엔진이 느린 것이 아니라 Cyber로 쓴 core와 std의 기본 연산이
  바이트코드로 돈다. 문자열 대소 비교, 맵 조회, JSON 바이트 스캔이 그렇다(3절, 4.1절).
- 참조 계수가 읽기만 하는 값에도 붙는다. 값으로 받는 `str` 매개변수와 인라인된 본문이 `copy_str` · `dtor_str` 쌍을
  남기는데, 이것을 지우는 패스가 없다(4.2절). MIR은 ownership을 아는 IR이므로 이것이 MIR이 할 다음 일이다.
- 작은 스크립트의 시간은 대부분 컴파일이다. 76줄 스크립트가 함수 416개를 컴파일하고 그 약 70%가 템플릿 인스턴스다.
  컴파일 시간의 40 ~ 57%가 MIR 뒷단이다(4.3절).
- 순서: 0단계 도구 → 1단계 std 기본 연산 → 2단계 문자열 intrinsic과 참조 계수 쌍 지우기 → 3단계 컴파일 비용 → JIT
  관문을 다시 잰다. 1단계와 3단계는 고치는 파일이 겹치지 않아 다른 세션에서 함께 할 수 있다(7절).
- JIT는 이 단계들 뒤로 미루기를 권한다. JIT가 빠르게 하는 계산 코드는 이미 경쟁력이 있고, 격차가 큰 자리는 위의 셋이다.
  관문을 셈하는 법은 사용자가 정한다(9절 1번).

## 2. 지금 위치

- MIR 최적화 패스: `docs/decisions/project_mir_opt.md`. 구조체 나누기, 복사와 상수 전달, 경계 검사 제거, 분기 잇기,
  다시 읽기 제거, 쓰이지 않는 대입 지우기를 모든 함수에 한 번씩 돌린다.
- VM의 빠른 길: `docs/decisions/project_vm_fast_calls.md`. trait · 함수 값 호출, 풀 할당, 옵션 캡처의 move.
- 시작 비용: `docs/decisions/project_startup_compile_cost.md`. core와 std의 함수 본문은 닿을 때만 검사하고 생성한다.
- 기준선 표: `docs/performance.md`(0.5.16 뒤 master, Apple M4).

## 3. 측정 (2026-12-25)

HEAD `88f5b3d9`를 분리한 워크트리에서 ReleaseSafe로 빌드해 쟀다. 다른 세션이 함께 돌아 기계가 바빴다. `print(1)`이
`docs/performance.md`의 5.6 ms가 아니라 9.8 ms로 나왔으므로 절대값이 아니라 비율만 읽는다. 구현 세션은
`task bench:compare -- -runs=5`로 조용한 기계에서 기준선을 다시 잰다.

### 느린 벤치의 시간 분해

`src/tools/time_split/time_split.py -v`(심볼 있는 ReleaseSafe 빌드)로 쟀다. 스크립트가 도는 시간에 대한 몫(%)이다.

| 벤치 | 바이트코드 | 네이티브 | 할당 + 채우기 | 바이트코드 안에서 큰 것 |
| --- | --- | --- | --- | --- |
| `map/count` | 89 | 9 | 2 | 참조 계수 17%, `CMP_STR` 13%, `COPY_STR_L` 7%, `CALL_HOST` 5% |
| `text/lines` | 89 | 9 | 3 | 이동 27%, `CALL_HOST` 7%, 네이티브 쪽 `str_byteAt` 2.3% |
| `sort/records` | 98 | 2 | 1 | 분기 29%, 이동 27%, `CALL_UNION` 4%, 참조 계수 9% |
| `json/roundtrip` | 84 | 14 | 2 | `CALL_HOST` 10%, 네이티브 쪽 `str_byteAt` 2.7% · `memmove` 3.2% |

### 미세 측정

한 번에 드는 시간이다(ns). 루프와 인덱스 계산의 비용이 들어 있으므로 같은 줄의 "루프만"과 견준다.

| 측정 | 시간 | 루프만 | 읽을 것 |
| --- | --- | --- | --- |
| `xs[i] == xs[j]`(`str`, 2만 개 가운데 무작위) | 26 | 6 | `CMP_STR` 명령. 왼쪽 값의 `copy_str` · `dtor_str_l`가 붙는다 |
| `xs[i] < xs[j]`(같은 조건) | 81 | 6 | Cyber로 쓴 `str.compare`의 바이트 루프 |
| 레코드 비교 함수 `less`(점수가 같을 때만 이름 비교) | 23 | 21 | 이름 비교가 드물어 작다 |
| `s.len()` | 3.1 | 2.3 | 호스트 호출 |
| `s[i]` | 4.6 | 2.3 | 호스트 호출 `str_byteAt` |
| `s.ptr[i]` | 3.4 | 2.3 | `LOAD_8X` 명령 |

호스트 호출 하나는 인라인된 명령보다 약 1 ns 더 든다. 그래서 `len()`과 `s[i]`를 명령으로 바꾸는 일은 작은 이득이다.
큰 이득은 바이트를 하나씩 도는 루프 전체를 네이티브로 옮기는 데서 나온다.

정렬에서 비교마다 생기는 간접 호출 둘(`sort_order`의 클로저가 사용자 람다를 부른다)을 없애고 원소를 빌려서 넘기는
정렬을 사용자 코드로 써 보았다. 2만 개 레코드의 정렬이 약 37 ms에서 28 ms가 됐다(0.75배). 간접 호출보다 비교 자체가
비싸다.

### 컴파일 시간의 분해

`cyber compile`을 5번 돌려 컴파일 표본을 단계로 나눴다(%). `compile`은 덤프를 찍으므로 `Io.Writer`가 2% 안팎 섞여 있다.

| 단계 | `examples/fmt.cy`(777줄) | `examples/table_convert.cy`(212줄) |
| --- | --- | --- |
| MIR 뒷단 합(lower, 최적화, coalesce, 레지스터 배정과 방출) | 41.6 | 57.5 |
| 그 가운데 `mir_bc`와 `bc_emit` | 21.5 | 33.3 |
| sema | 19.7 | 16.5 |
| 토큰과 파싱 | 11.5 | 8.3 |
| cte, `ct_inline` | 8.1 | 1.7 |
| 심볼, 타입, 모듈 | 6.6 | 5.2 |

가장 무거운 함수는 `mir_bc.Gen.assignRegs`(4.5 ~ 8.3%)와 `mir_bc.optimize` 안에 인라인된 패스(4.6 ~ 7.0%)다.
`_platform_memset`이 3.3 ~ 3.9%다.

컴파일하는 함수의 수는 이렇다. `cyber compile`의 덤프에서 `--N \`fn ...\`` 머리를 셌다.

| 예제 | 줄 | 함수 |
| --- | --- | --- |
| `word_count.cy` | 76 | 416 |
| `table_convert.cy` | 212 | 789 |
| `fmt.cy` | 777 | 742 |

`word_count`의 416개 가운데 이름에 `[`가 있는 템플릿 인스턴스가 242개, 만들어진 `@destruct[T]` · `@copy[T]`가 46개다.
`int`(`Int[64]`)처럼 템플릿 별칭 타입의 메서드까지 넣으면 약 73%가 인스턴스다.

## 4. 원인

### 4.1 std 기본 연산

`#[bind]` 함수는 Cyber 본문을 돌리지 않고 호스트 함수를 부른다(`sema_resolve.zig` 805 ~ 821행). 호스트 함수는 인라인되지
않는다(`inline_policy.zig` 79행).

문자열

- `str.compare`(`core.cy` 5530행)는 Cyber로 쓴 바이트 루프다. `str`을 값으로 받고 `len()`(호스트 호출)을 여러 번
  부른다. `<` · `<=` · `>` · `>=`(5736 ~ 5746행)가 모두 이것을 쓴다. 네이티브 `str.less`(5732행, `string.less`)가 있지만
  연산자가 쓰지 않는다. 문자열 리스트의 `sort()`도 `<`를 거친다.
- `CMP_STR` 명령(`vm.c` 1474행)은 길이를 비교한 뒤 바이트를 하나씩 비교한다. `memcmp`가 아니다.
- `trim()`(6111행)은 부를 때마다 구분자 넷의 리스트를 만들고, 바뀌지 않을 때까지 `len()` · 슬라이스 · `CMP_STR`를
  되풀이한다.
- `int.parse`(826 · 833행, `int(str)`가 부른다)는 숫자를 두 번 돌고 바이트마다 `s[i]` 호스트 호출을 한다.
  `float(str)`는 네이티브다.
- `last_index`(5716행), `split()`(공백, 5971행), `escape`(5872행), `lines()`(5919행)는 Cyber 루프다.
- `split(sep)`(5997행)은 조각마다 호스트 호출 둘(`@slice2`, `index`)과 리스트의 `append`를 한다. 조각은 부모 버퍼를
  공유하는 부분 문자열이다.
- `join`(2021 · 2280 · 2381행)은 원소마다 `str(...)`을 부르고 다 모은 바이트를 한 번 더 복사한다.

맵(`Map[K, V]`는 `HashMap[K, V, AutoHash[K], AutoEq[K]]`, 3566행)

- `get_or_put`(3817행)은 새 키를 넣을 때 `find_slot` → `set`(안에서 `findSetSlot`) → `find_slot`으로 해시와 탐색을 세
  번 한다.
- 표는 `meta` · `_keys` · `vals` 세 배열이다. 해시를 저장하지 않으므로 차 있는 칸을 지날 때마다 키 전체를 비교한다.
  `resize`(4002행)는 모든 키의 해시를 다시 계산한다.
- `str` 키의 해시는 네이티브 Wyhash다(호스트 호출 하나). `AutoEq`(4834행)는 키를 값으로 받는다.

JSON(`src/std/json.cy`, 네이티브 바인딩 없음)

- `skip_ws`(1041행), `peek`(1031행), `digits`(1238행)는 바이트마다 `self.src[self.pos]`(호스트 호출)와 루프 조건의
  `self.src.len()`(호스트 호출)을 부른다. `s.ptr[i]`는 쓰지 않는다.
- `string()`(1175행)은 길이를 루프 밖에서 한 번 읽는다. 바이트마다 남는 호스트 호출은 `src[self.pos]` 하나다.
- 인코딩의 `quote`(921행)는 이스케이프가 없는 구간을 이미 한 번에 복사한다. 남은 비용은 바이트마다 부르는 `s[i]`와,
  이스케이프마다 `'\\u00' + hex2(c)` 문자열을 만드는 일이다.
- 파싱한 객체의 `get` · `contains`는 키가 몇 개든 `index_of`(93행)로 `==` 선형 탐색을 한다. 키가 16개를 넘을 때 쓰는
  맵(1128행)은 파싱 중에 겹친 키를 거르는 지역 변수일 뿐이다.

리스트

- `+=` · `<<`는 Cyber로 쓴 `append`(1829행)로 간다. 부를 때마다 `reserve_own`, `owns_room`, `owns_buffer`,
  `@isUniqueRef`(호스트 호출)를 거친다.

정렬

- `sort`(2479행)는 사용자 비교 함수를 클로저로 한 번 더 감싸 `sort_order`(2597행)에 넘긴다. 비교마다 간접 호출이 둘이고,
  원소를 값으로 넘기면 `str` 필드마다 참조 계수가 오간다.

### 4.2 참조 계수

- 관리 값의 복사는 MIR이 아니라 sema가 만든다. `sema_move.semaOwn`(1193행)이 `sema_expr.sema_copy`(678행)를 부르고,
  `str`의 `@copy`와 `@destruct`는 `copy_str` · `dtor_str` intrinsic이 된다(`bc_emit.zig` 73 ~ 77행).
- 호출 규약은 타입에 따라 다르다.
  - `^T`와 함수 값은 +0이다. 호출한 쪽이 갖고, 받은 함수는 놓지 않는다(`sema_local.zig` 836 ~ 842행). 이미 타입으로 정한
    borrow 규약이다.
  - `str`과 관리 필드가 있는 구조체는 +1이다. 호출하는 쪽이 복사하고(`sema_func.ownOrManageArg`, 1949행) 받은 함수가 끝에서
    소멸시킨다.
- 인라인(`mir_lower.lowerInline`, 1606행)은 인자를 새 지역 변수에 계산한 뒤 본문을 끼운다. 그래서 받은 함수의 매개변수
  소멸이 호출한 쪽에 남고, 새 지역 변수에 `copy_str` → 읽기만 하는 본문 → `dtor_str` 쌍이 생긴다.
- `xs[i] == xs[j]`의 왼쪽 값은 평가 순서를 지키려고 숨은 지역 변수에 복사되는 것으로 보인다. 오른쪽 값이 `@index`를
  부르고 `xs`를 가리키기 때문이다. 판정하는 곳은 `sema_move.seqHoldNow`(695행)와 `laterMayChange`(285행)로 추정한다.
- 이 쌍을 지우는 일반 패스는 없다. JIT 계획 3단계 4번은 옵션과 루프 캡처의 move로만 했다(`sema_stmt.movesToCapture`).
  `mir_prop.removeDead`는 intrinsic을 효과로 보므로 쌍이 남는다.
- MIR의 피연산자는 `copy` · `move` · `constant`이고(`mir.zig` 117행), 둘 다 비트를 읽을 뿐 참조 계수를 뜻하지 않는다.
  borrow는 주소를 얻는 `Rvalue.borrow`로만 나타난다.

### 4.3 컴파일

- 코드를 만드는 함수의 약 70%가 템플릿 인스턴스이고, 인스턴스는 그것을 펼친 청크(대개 사용자 청크)에서 생성된다
  (`mir_bc.zig` 92 ~ 93행). 그래서 core와 std의 결과를 그대로 다시 쓰기 어렵다.
- MIR 패스는 모든 함수에 같은 순서로 돈다(`mir_bc.optimize`, 69 ~ 87행). 일찍 끝나는 것은 주소를 얻은 지역 변수가 없을 때의
  `forwardAddrs`와 블록이 하나인 `simplify`뿐이다. `scalarize` · `propagate` · `reuseLoads`는 지역 변수와 블록마다 배열을
  잡고 채운다.
- 루프의 머리는 `Block.loop_head`(`mir.zig` 434행)로 표시되지만 함수에 루프가 있는지 담는 표시는 없다.
- 인라인은 받은 함수의 IR을 지점마다 다시 lowering한다(`inline_max_depth = 3`).
- 레지스터 배정의 정책 재시도(루프는 `mir_bc.zig` 50 ~ 59행, 정책 표는 110 ~ 115행)는 프레임이 65535칸을 넘을 때만
  일어난다. 그래서 보통 코드에서는 `assignRegs`와 `genBody`가 한 번만 돈다. 비용은 재시도가 아니라 한 번 도는 일 자체다.
- 바이트코드에는 실행마다 달라지는 값이 박힌다. 호스트 함수 포인터, 상수 문자열 포인터, `*cy.Sym` · `*cy.Type`, 타입
  id, vtable 번호가 그렇다.
- 재배치 표(`Chunk.relocations` · `rt_relocations`)는 메모리 포인터를 키로 쓴다.
- MIR도 `*cy.Type` · `*cy.Func` · `*ast.Node`를 직접 가리키고, 함수마다 쓰고 버린다.
- 그래서 실행을 넘는 캐시에는 안정된 이름으로 된 재배치 형식이 새로 필요하다.

## 5. 목표와 비목표

목표(조용한 기계에서 `task bench:compare -- -runs=5`의 첫 실행 기준)

1. 1단계 뒤: `map/count` · `text/lines` · `sort/records` · `json/roundtrip`의 기하 평균이 지금의 0.7배 시간 이하.
2. 2단계 뒤: `str <`가 `str ==`의 1.5배 시간 안. 위 네 벤치에서 실행되는 `copy_str` · `dtor_str` 명령의 수가 1단계 뒤의
   절반 이하. 닿지 못하면 남은 쌍이 왜 남는지(어떤 호출이 막는지)를 나눠 적는다. 계산 벤치 여덟은 나빠지지 않는다.
3. 3단계 뒤: `cyber compile examples/table_convert.cy`와 `examples/word_count.cy`의 CPU 시간이 지금의 0.9배 이하.
   `print(1)`과 `use os` + `print(1)`은 늘지 않는다.
4. 모든 단계: behavior 시험이 같은 출력, 같은 panic 문구, 같은 스택 trace를 낸다. fuel 소비는 JIT 계획과 같은 방법으로
   대조하고, 호출이 사라져 줄어드는 것은 따로 적는다.
5. 바뀌어도 되는 것: `src/trace_test.zig`는 `meta.trace_retains()`의 값을 18곳에서 단언한다. 2단계는 참조 계수의 횟수를
   줄이므로 이 기대값이 바뀐다. 자리마다 바뀐 까닭을 적고 고친다.

비목표

- 정규식 엔진(`regex/log`, 네이티브 69%). 엔진 자체의 일이라 따로 계획한다.
- 문자열 `+=` 반복(`string/append`). 리스트에 모아 `join`하라고 안내한다. `memset` 채우기는 3단계 5번에서 본다.
- JIT. 이 문서의 단계 뒤에 관문에서 다시 본다.
- 실행을 넘는 컴파일 캐시의 구현. 3단계에서는 설계 검토까지만 한다.

## 6. 단계

### 0단계: 바이트코드 프로파일러

지금 도구는 바이트코드 시간을 opcode까지만 나눈다. 어떤 Cyber 함수가 뜨거운지 모르면 1단계의 대상을 감으로 골라야 한다.

1. 표본마다 바이트코드의 pc를 얻어 바이트코드 함수로 묶는다. pc → 함수 표는 덤프의 함수 머리와 같은 정보를 쓰고, 인라인된
   본문은 `inline_sites`로 나눈다.
   - 어려운 점: `sampler.c`는 `thread_get_state`로 레지스터를 얻지만, 바이트코드 pc는 `execBytecode`의 C 지역 변수라 어느
     레지스터에 있는지 정해져 있지 않다.
   - 방법 후보: pc를 고정 레지스터에 두도록 `vm.c`를 고친다. 또는 DWARF의 변수 위치로 찾는다. 또는 개발 빌드에서만 pc를
     스레드 구조체에 써 둔다. 셋의 비용을 먼저 견준다.
   - 표본이 네이티브 함수 안에 있을 때는 그 호출을 낸 프레임에 저장된 pc를 쓴다.
2. 사용자에게 열 기능(`cyber -prof` 같은 것)으로 만들지는 9절 4번에서 정한다. 이 단계는 개발 도구로 충분하다.

완료 기준: 3절의 네 벤치와 실제 입력의 예제 15개에서 시간이 큰 Cyber 함수 10개의 표. 1단계의 대상 목록을 이 표로 고친다.

### 1단계: std 기본 연산

고치는 곳은 `src/builtins/core.cy` · `core.zig` · `string.zig`, `src/std/json.cy`, `src/vm.c`다. MIR과 sema는 건드리지
않는다.

1. 문자열 대소 비교를 네이티브로 한다. `<` · `<=` · `>` · `>=`와 `compare`가 `memcmp`를 쓰는 함수를 부르게 한다.
   `str.less`가 이미 있고 바이트 순서라 의미가 같다. 이것만으로는 호출하는 쪽의 `copy_str` 둘과 호스트 호출이 남고, 차가운
   자리에서는 `<`가 인라인되지 않는다. 그래서 `str ==` 수준(5절 목표 2)은 2단계 1번의 intrinsic이 맡는다.
2. `CMP_STR`의 바이트 루프를 `memcmp`로 바꾼다.
3. `HashMap.get_or_put`의 탐색을 줄인다. 순서는 찾기 → 없으면 필요할 때만 `grow` → `findSetSlot` → 넣기다. 그러면 새 키를
   넣는 일이 보통 탐색 두 번(표가 차서 키울 때만 세 번)이 된다. 지킬 것은 둘이다.
   - `findSetSlot`은 빈 칸이 있다고 가정하고 끝나는 조건이 없다. 그래서 `set`은 탐색 전에 `nvac == 0`이면 `grow()`한다.
   - 키가 이미 있을 때 표를 키우면 안 된다. 표가 커지면 맵을 도는 순서가 바뀌어 출력이 달라진다. 늘 먼저 `grow`해서 탐색을
     한 번으로 만드는 안은 이 때문에 쓰지 않는다.
4. JSON 스캔을 고친다.
   - `skip_ws` · `peek` · `digits`의 바이트 읽기를 `ptr` 읽기로, 루프 조건의 `len()`을 한 번 읽은 지역 변수로 바꾼다.
     경계는 루프 조건이 지킨다.
   - `string()`의 빠른 길에서 평범한 바이트를 네이티브 탐색(`index_any` 같은 것)으로 한 번에 건너뛴다. `"`과 `\`과 제어
     문자에서만 멈춘다.
   - `quote`는 바이트마다 부르는 `s[i]`를 `ptr` 읽기나 네이티브 탐색으로 바꾼다. 구간 복사는 이미 한다.
   - 파싱한 객체의 키 찾기(`index_of`)가 0단계의 표에 크게 나오면 키가 많은 객체에 색인을 두는 안을 본다.
5. `trim()` · `trim_left()` · `trim_right()`의 공백판, `int.parse`, `split()`(공백)을 네이티브로 옮기거나 `ptr` 읽기로
   바꾼다. 0단계의 표가 순서를 정한다.
6. 정렬을 원소 타입에 맞춰 특수화한다. `sort_order`가 인덱스와 클로저 대신 `T`와 비교 함수를 직접 받게 하고, 원소를
   빌려서 넘긴다. 안정 정렬과 비교 함수가 panic할 때의 동작은 지금과 같게 둔다. 인덱스를 정렬한 뒤 바이트로 옮기는 지금의
   구조를 고른 까닭은 `project_merge_sort.md`에 있으니 먼저 읽는다.
7. `join`에서 `T`가 `str`이면 원소마다 하는 `str(...)` 변환을 뺀다. 마지막 `str(out)` 복사를 빼려면 바이트 버퍼를 복사
   없이 `str`로 넘겨받는 경로가 필요하다. 그 경로가 있는지 먼저 보고, 없으면 네이티브 함수를 하나 둔다.

지킬 것

- 매뉴얼에 적힌 동작은 그대로다. 비교의 기준(바이트 순서), 빈 조각을 남기는 `split`, 안정 정렬이 그렇다.
- 네이티브로 옮긴 함수도 중단 검사(fuel)를 생각한다. 한 번의 호출이 입력 크기만큼 도는 함수는 지금도 네이티브 탐색이 있으므로
  같은 기준을 따른다. 큰 입력에서 멈추지 않는 시간이 길어지면 나눠서 검사한다.
- 맵의 표 형식(해시 저장, 태그 바이트)을 바꾸는 일은 9절 2번에서 정한 뒤에 한다.
- Cyber 루프를 네이티브로 옮기면 그 루프의 중단 검사(`CHECKPOINT`)가 사라져 fuel 소비가 준다. 출력은 같아야 하고, 준
  fuel은 5절 목표 4대로 따로 적는다.

완료 기준: 5절 목표 1. 시험은 behavior 전체와 `task verify`. 바꾼 함수마다 경계 입력(빈 문자열, 한글, 이스케이프, 정렬의 같은
키)의 시험을 더한다.

진행 (2026-12-25): 0단계 없이 3절의 분해와 미세 측정으로 대상을 골라 1 ~ 7번을 마쳤다. 네 벤치의 가장 빠른 실행이
`text/lines` 16.9 → 9.23 ms, `map/count` 37.0 → 27.6 ms, `sort/records` 25.0 → 12.0 ms, `json/roundtrip` 33.0 → 23.4 ms로,
기하 평균 0.61배다(목표 1 달성, ReleaseSafe, `bench_compare -runs=5`). 계획과 달라진 것과 새로 본 것은 이렇다.

- 4번: 파싱이 18.4 → 14.8 ms, `stringify`가 13.5 → 8.4 ms다. 파싱에서 가장 큰 몫은 수였다. `int.parse`가 다섯 자리에
  172 ns로 네이티브 `float()`의 열 배였으므로 5번의 `int.parse`를 네이티브 `str_parse_dec`로 앞당겼다(29 ns). 출력은
  `Writer.value`가 `&Value`를 받아 값을 복사하지 않게 했다. `index_of`를 빌림 순회로 바꾼 것은 차이가 없어 되돌렸다.
- `map/count`: `split(' ')`의 비용은 탐색이 아니라 `res += 조각`이었다. 혼자 가진 버퍼가 커질 때 `clone_copy`가 원소마다
  복사(retain)하고 옛 버퍼가 소멸시키던 것을 바이트 이동(`Slice.move_grow`)으로 바꿔 `[]str`의 append가 원소당 약 25 ns
  줄었다. 남은 맵 조회(약 75 ns, 해시는 10 ns)는 대부분 키 `str`의 `copy_str` · `dtor_str` 쌍이다. `Map.contains` →
  `HashMap.contains` → `find_slot`의 단계마다, 탐사마다 쌍이 생기므로 2단계 2번의 몫이다.
- 6번: `sort_order_less`가 `less`를 원소에 바로 부르고 인덱스를 `ptr`로 읽는다. 비교 함수의 매개변수가 값이라 원소 복사는
  남는다. `sort_by_key`는 그대로 `sort_order`를 쓴다.
- 5번의 `trim()`은 문자열 넷의 리터럴을 만들어 차례로 잘라 보던 것을 `ptr` 루프(`trim_ws`)로 바꿨다.

### 2단계: 문자열 intrinsic과 참조 계수 쌍 지우기

고치는 곳은 `src/bc_emit.zig` · `mir_lower.zig` · `mir_bc.zig`와 새 MIR 패스 하나, `src/vm.c` · `vm.h`다. 호출 규약은
바꾸지 않는다.

1. `str.len()`, `s[i]`, 문자열 대소 비교를 intrinsic으로 바꾼다. `cmp_str`과 같은 길(`bc_emit.zig` 72 ~ 79행,
   `mir_lower.zig` 1776행, `mir_bc.zig` 1937행)로 연결한다. 이 일을 쌍 지우기보다 먼저 하는 까닭은 둘이다.
   - 인라인된 `str` 본문은 대부분 `len()` 호스트 호출을 부른다. 호출을 넘지 못하는 쌍 지우기는 이것 때문에 거의 아무것도
     지우지 못한다.
   - `<`가 `==`처럼 명령 하나가 되어야 5절 목표 2에 닿는다.
   `s[i]`의 경계 검사는 지금과 같은 panic 문구와 trace를 낸다.
2. 함수 본문 안에서, 인라인이 끝난 뒤에 도는 MIR 패스를 더한다. 다음을 모두 만족하면 `copy_str(&y ← x)`와 그것에 짝을 이루는
   `dtor_str(&y)`들을 지우고, `y`를 읽는 자리를 `x`로 바꾼다.
   - `x`는 주소가 나가지 않은 지역 변수이거나 그 아래의 자리다.
   - 복사에서 `y`의 마지막 사용까지, `x`와 그 부모에 쓰지 않고 exclusive borrow로 빌리지 않는다.
   - 같은 구간에서 `x`가 move로 나가지 않는다. MIR의 `move`는 비트를 읽을 뿐이라 새 주인이 소멸시킬 수 있다. 그래서 move를
     가려 보는 방문자가 필요하다.
   - 같은 구간에서 `x`나 그 부모가 소멸하거나 통째로 덮이지 않는다. `y`가 `x`보다 오래 사는 경우가 흔하다.
   - 복사에서 시작하는 모든 경로가 `y`를 move하지 않고 `dtor_str(&y)`로 끝난다. 출구마다 소멸이 복제되어 있으므로 하나만
     보지 않는다. `y`가 반환, 저장, 캡처, +1 인자로 나가면 지우지 않는다.
   - 구간 안의 호출은 intrinsic과, 공유 borrow와 값만 받고 상태를 바꾸지 않는다고 표시한 `#[bind]` 함수만 허용한다. 그 밖의
     호출이 있으면 지우지 않는다. 표시는 core 쪽에 새로 둔다.
   - 구간이 멈춤 지점(`suspend`, generator의 반환)을 넘지 않는다. 넘게 넓히려면 cancel pad가 가진 `y`의 소멸도 함께 고쳐야
     한다.
3. `str`부터 하고, `^T` · 함수 값의 `retain` · `release`로 넓힌다. 사용자 `@copy` · `@deinit`이 있는 구조체는 대상에서 뺀다.
   그 코드가 도는 시점이 바뀌기 때문이다.
4. `xs[i] == xs[j]`처럼 평가 순서 때문에 만드는 숨은 복사(4.2절)는 sema 쪽 판정을 고쳐야 한다. `xs[j]`는
   `Slice.@index_addr`라는 Cyber 함수 호출이고 sema는 구문만 보고 판정하므로, 상태를 바꾸지 않는 `@index`임을 core 쪽에
   표시해야 가려낼 수 있다. 사용자 `@index`는 상태를 바꿀 수 있으므로 표시가 없으면 지금처럼 복사한다. 평가 순서
   결정(`project_eval_order.md`)과 N-211의 판정(`sema_move.seqPushPlaceArg` · `laterMayChange`)에 맞춘다.
5. 그 다음 단계로 매개변수의 borrow 추론을 검토한다. 받은 함수가 `str` 매개변수를 move하거나 저장하거나 캡처하지 않으면
   +0으로 받는다. Swift의 guaranteed 규약, Lean 4와 Koka(Perceus)의 borrowed 매개변수 추론과 같다. 호출 규약이 바뀌므로
   다음을 먼저 풀어야 한다.
   - 호출하는 동안 원래 자리가 바뀌는 경우: 전역 변수, 힙 필드, 별칭으로 공유한 `[]T` 원소, 다른 인자로 넘긴 `&&x`.
   - generator는 매개변수를 소유한다(`project_generator_borrow_params.md`). +1로 남긴다.
   - fiber 취소의 cancel pad가 매개변수를 소멸시킨다(`project_coroutines.md`). borrow로 받은 매개변수는 빼야 한다.
   - trait 호출, 함수 포인터, `#[bind]` 함수는 +1을 기대한다. 감싸는 함수가 필요하다.
   이 검토는 결정 문서로 따로 쓰고, 구현은 1 ~ 4를 마친 뒤 잰 값으로 정한다.

재사용할 것: `mir_opt.stmtPlaces` · `termPlaces` · `opPlace`(자리를 읽기 · 쓰기 · borrow로 나누는 방문자, `mir_opt.zig`
400 ~ 470행). 지금은 `move`와 `copy`가 모두 읽기이므로 move를 가리는 판을 더한다. 생존 구간은 `mir_coalesce`에 있다.

지킬 것: `project_mir_opt.md`의 "지키는 것" 전부(중단 검사 횟수, panic의 순서, `undef`, 스택 성장의 포인터 표). 별칭 판단은
모르면 바뀐다고 본다.

완료 기준: 5절 목표 2. 무작위 프로그램 생성기로 바꾸기 전 바이너리와 출력, panic, 누수를 대조한다(`project_mir_opt.md`
"확인"과 같은 방법). 누수는 시험 실패다.

진행 (2026-12-25): 1번을 마쳤다. `len()`, `@index`, `str_order`에 `gen_intrinsic`을 달아 명령 `str_len` · `str_byte` ·
`str_order`로 낮춘다. 대소 연산자 네 개와 `compare`는 core에서 이미 `str_order`를 부르므로 연산자 함수는 그대로 두었고,
인라인된 본문에 명령 하나가 남는다. `#[bind]` 호스트 함수는 함수 값으로 쓰일 때를 위해 남는다.

- 미세 측정(빈 루프 포함, ReleaseSafe): `s.len()` 3.0 → 2.4 ns, `s[i]` 4.5 → 3.6 ns(`s.ptr[i]` 3.2 ns), `str <` 31.8 →
  26.7 ns다. `str ==`는 22 ns이므로 목표 2의 앞 절(1.5배 안)은 1.21배로 닿았다. 네 벤치의 시간은 측정 오차 안이다. 이
  벤치들의 남은 시간은 호출과 `copy_str` · `dtor_str` 쌍이므로 2번의 몫이다.
- `str_byte`는 panic할 수 있어 `pushFCode`로 낸다. 그러지 않으면 trace 없는 빌드(ReleaseSafe)에서 debug sym이 없어
  panic의 사용자 줄이 빠진다. Debug 빌드는 모든 명령에 debug sym을 달아 behavior 시험으로는 드러나지 않았고 대조에서 잡혔다.
- 인자가 scalar가 아니면(`r ^str`의 `r.len()` · `r[i]`) intrinsic으로 낮추지 않고 `#[bind]` 호스트 함수를 부른다
  (`mir_lower.hostIntrinsicArgs`). 처음에는 이 경우가 내부 컴파일 오류였고 리뷰에서 잡혔다.
- `mir_prop`은 읽기만 하는 intrinsic(`cmp_str`과 새 셋)을 지날 때 주소가 나간 지역 변수의 사실을 지우지 않는다.

진행 (2026-12-26): 2번을 마쳤다. `src/mir_pair.zig`의 `elideStrCopies`가 `removeDead` 앞에서 돈다. 계획의 조건과 달리
호출은 공유 borrow 인자로 받기만 하면 넘는다. callee는 그 자리를 바꿀 수 없기 때문이다. 규칙은 셋이다.

- 읽기: `y = copy_str(&x)`부터 `y`의 소멸까지 `x`가 바뀌지 않으면 `y` 대신 `x`를 읽는다. 인라인된 `str` 매개변수가 거의
  이것이다. `x`는 본문이 소멸시키는 주인이어야 한다. 그렇지 않으면 비트 사본일 수 있다.
- 옮기기: 복사 뒤 `x`를 쓰지 않고 소멸만 하면 `y = move x`로 바꾸고 그 소멸을 지운다. `x`의 필드를 읽거나(view) 주소를
  호출에 주면(`scope` 반환) 하지 않는다.
- 힙 읽기: 포인터 너머의 문자열(`find_slot`의 원소)을 복사한 뒤 소멸까지 포인터 너머 쓰기, 다른 `dtor_str`, 호출이
  없으면 비트 사본으로 바꾼다.
- `z = copy y`로만 넘기는 사슬(인라인 매개변수로 다시 넘기기)은 끝을 주인으로 본다. 한 라운드는 지역 변수를 겹치지 않게
  쓰고, 미룬 후보가 있을 때만 다음 라운드를 돈다(8라운드까지).
- `AutoHash` · `AutoEq`에 `#[inline]`을 달았다. `find_slot`은 hot 표시가 한 단계만 전파되어 hot이 아니고, `AutoEq`는
  비용 18로 small 한도 16을 넘어 인라인되지 않았다. 인라인되지 않으면 키 복사가 호출 인자로 남는다.

네 벤치에서 실행된 `copy_str` · `dtor_str`(`_l` 포함) 명령 수(Trace 빌드 `-stats`)다.

| 벤치 | 1단계 뒤 | 2번 뒤 | 비율 |
| --- | --- | --- | --- |
| `map/count` | 46,957,894 | 11,222,858 | 0.24 |
| `text/lines` | 7,361,074 | 2,520,578 | 0.34 |
| `sort/records` | 14,197,410 | 14,197,396 | 1.00 |
| `json/roundtrip` | 5,913,556 | 4,916,820 | 0.83 |
| 합 | 74,429,934 | 32,857,652 | 0.44 |

목표 2의 뒤 절(절반 이하)은 합으로 닿았다. 남은 쌍과 막는 것이다.

- `sort/records`: 비교 클로저 `less(a, b)`가 `Record`를 값으로 받는다. 함수 값 호출이라 인라인되지 않는다. 5번의 몫이다.
- `map/count`: `HashMap.get_or_put`이 `find_slot(key)`에 키를 +1로 넘기고 `find_slot`이 소멸시킨다. `find_slot`은 커서
  인라인되지 않는다. 5번의 몫이다. `Slice.next`의 원소 복사와 `split` 결과의 해제는 필요한 것이다.
- `json/roundtrip`: `Parser.string`, `quote`, `Object.set` · `index_of`, `@copy[Value]` · `@copy[Entry]`에 남는다. 나누지
  않았다.

시간(ReleaseSafe, 가장 빠른 실행)은 `map/count` 27.2 → 20.8 ms, `text/lines` 9.27 → 8.04 ms, `file/filter` 6.89 → 6.27
ms이고 나머지는 오차 안이다. 계산 벤치 여덟도 오차 안이다. 컴파일 CPU 시간은 `table_convert` +3.1%, `word_count` +1.7%다.
처음에는 짝을 지운 라운드마다 다음 라운드를 돌아 +5.5%였다.

- 리뷰 두 번에서 결함 다섯 가지가 재현되었고 고쳤다(`src/test/memory/str_copy_elide.cy`). 무작위 생성기는 하나도 만들지
  못했다.
  - 힙 읽기가 다른 `dtor_str`를 허용해 `s := r.name; r.name = t`에서 옛 이름이 풀렸다.
  - 옮기기가 `x.span()`의 view나 `scope` 반환을 보지 않았다.
  - 두 번 대입되는 지역 변수(`var p &str = &a; if c: p = &b`)에 담긴 주소를 놓쳤다.
  - 주소를 담은 지역 변수의 주소(`pp = &p`)를 거친 `pp.*.*`를 놓쳤다. 해제 뒤 읽기와 바뀐 값 읽기가 났다.
  - 옮기기가 지운 소멸에 루프가 다시 닿는 경우(`x`를 루프에서 다시 대입)를 놓쳐 누수가 났다.
- 남은 틈: `&str`끼리의 `==`가 컴파일되지 않는다(`<`는 된다). 생성기는 `.*`로 우회했다.

진행 (2026-12-26): 3번을 마쳤다. N-56을 루프에서 먼저 닫고(안 2), 값 캡처 루프의 원소 사본 쌍을 `src/mir_elem.zig`가
지운다. `call/closure` −12.0%, `trait/shapes` −12.7%, `struct/particles` −7.9%(가장 빠른 실행)이고 컴파일은 1.2 ~
1.4% 느려졌다. 조건 · 결과 · 리뷰가 찾은 것은 `docs/decisions/project_rc_pairs_across_calls.md` '원소 쌍 지우기의 결과'
절에 있다.
- 확인: 문자열 연산(`len` · 인덱스 · 대소 비교 · `compare` · 정렬 · `get_or_put`)을 섞은 무작위 프로그램 4천 개를 1단계
  빌드와 대조해 출력과 panic이 모두 같았고, 6천 개를 더 대조해도 같았다(앞 4천 개 가운데 약 1,750개가 범위 밖 panic).
- 남은 틈: `&str`끼리 `==`는 아직 컴파일되지 않는다('`&str` has no `==` operator.'). 대소 연산자는 1단계부터 된다.

진행 (2026-12-26): 4번을 마쳤다. core에 표시를 더하지 않고 컴파일러가 내장 인덱스를 알아본다. 내장 chunk에 선언된
`@index_addr` · `@index` · `@slice`이고 수신자가 벡터 · `str` · slice · span · const span이면 아무것도 바꾸지 않는 호출이다.
`@index`가 원소를 값으로 돌려주며 사용자 `@copy`를 부르면(`[&const]U`) 호출로 본다. 리뷰에서 이것이 해제 뒤 쓰기로
재현되었다(`src/test/memory/index_copy_runs_program.cy`).

- IR: `ir.Buffer.call_count`가 내장 인덱스를 세지 않는다(`ir.Buffer.pureCall`). 평가 순서의 판정(`seqMayChange`)이 이
  수를 보므로 `xs[i] == xs[j]`의 왼쪽을 숨은 지역 변수에 복사하지 않는다. 모든 호출을 세는 `any_call_count`를 따로 두어,
  대입의 자리를 값보다 먼저 찾을지(`sema_assign.StorePlace`)는 전처럼 정한다.
- 소스로 보는 판정(`sema_move.runsCode`): `xs[i]`가 내장 인덱스이고 인덱스 식이 코드를 돌리지 않으면 코드를 돌리지 않는
  것으로 본다. 타입은 지역 변수와 구조체 필드의 선언으로 찾는다(`syntaxType`). 숨은 지역 변수(`_seq`)는 건너뛴다.
- 빌림 표시: `str`의 `==`는 제네릭 `@eq` 인스턴스로 불린다. 이 인스턴스가 프로그램 코드를 돌리지 않으면
  (`builtinInstanceRunsNone`) 인자를 표시하지 않는다(`sema_alias.callMayRunScript`).
- panic의 순서: 내장 인덱스는 아무것도 바꾸지 않지만 panic할 수 있다. 값으로 읽는 피연산자와 인자(값으로 받는 receiver
  포함)는 `SeqEntry.panics`를 달고, 뒤 피연산자가 문장을 더하면 그 앞에서 평가한다(`xs[i] == cs[j].v`,
  `xs[i].fmt(.dec, {width: ys[j]})`). 인자 분석이 끝나면 지운다(`seqDropPanics`). 호출이 인자 뒤에 더하는 receiver의
  빌림 표시가 인자를 앞당기지 않게 하려는 것이다. receiver를 통째로 잡으면 그 자리의 키를 따로 등록하지 않는다
  (`heldForPanic`). 둘이 같은 IR을 두 번 쓰면 내부 컴파일 오류였다(`examples/factorial.cy`). 뒤에 아직 잡힐 인자가
  있으면(`ps[i].set2(xs[j], ss[k])`의 `str` 인자) 앞 인자는 `panics`를 지우지 않는다. 그 인자와 함께 잡혀야 순서가 맞다.
- 결과: `xs[i] == xs[i-1]`(`[]str`)의 루프 본문이 25에서 11 명령이고 `copy_str` · `dtor_str_l` · `borrow_mark`가 없다.
  이 비교를 되풀이하는 미세 측정(ReleaseSafe, 번갈아 5회)이 0.15에서 0.10초다. 묶음 벤치는 오차 안이다. 바이트코드가
  바뀐 것은 `json/roundtrip` 하나로, `Object.index_of`의 비용이 줄어 `set`에 인라인되었다. 번갈아 7회의 중앙값이 34.27에서
  34.47 ms다. 나머지 벤치의 ±5 ~ 20% 차이는 바이트코드가 같은(포인터 상수만 다른) 실행에서 나온 잡음이다.
- 리뷰 다섯 번에서 재현된 것은 위의 해제 뒤 쓰기, panic 순서 차이 열 가지(대입, 이항 연산, 인자, receiver), 숨은 지역
  변수 이름에 걸리는 타입 판정, receiver 키의 이중 사용이다. 커밋 뒤 보안 리뷰가 하나를 더 찾았다. `panics`로 먼저 잡은
  관리형 값을 복사하지 않아, 뒤 피연산자의 사용자 `+`가 목록을 바꾸면 해제된 원소를 읽었다(`gs[i] == cs[0] + 1`). 이제
  `early`로 표시해 복사한다(`src/test/memory/index_panic_hold_copies.cy`). 시험은 `src/test/core/index_*_panic_order.cy`,
  `index_receiver_keys_arg.cy`에 있다. master가 내부 컴파일 오류를 내던 `xs[i].fmt(.dec, {width: opt(ys[j]) ?else 0})`
  같은 식(값 receiver와 문장을 더하는 인자)도 이제 컴파일된다.
- 바뀐 동작: `ss[xs[i]..(ys[j] + (opt(k) ?else 0))]`와 `ps[i].nm(xs[j], ys[j])`의 panic이 소스 순서를 따른다.
  master에서 인자가 하나일 때는 receiver가 먼저였고 둘일 때는 인자가 먼저였다. `h.xs[0] == h.xs[f()]`에서 `f`가
  `h.xs`를 바꾸면 빌림 충돌 panic 대신 왼쪽 사본으로 비교한다.

진행 (2026-12-27): 5번의 첫 단계(`str`)를 마쳤다. 추론 대신 타입으로 정했다(`docs/decisions/project_param_borrow.md`
안 1). `str` 매개변수는 `^T`처럼 호출한 쪽이 빌려 주고, 본문이 바꾸는 매개변수는 프롤로그에서, 옮기는 매개변수는 그
자리에서 복사한다. C API 계약도 +0으로 바꿨다(호스트는 `cl_str_deinit`을 부르지 않는다).
- 실행된 `copy_str` · `dtor_str`: `map/count` 11.2M → 7.2M, `text/lines` 2.52M → 2.32M, `json/roundtrip` 4.92M →
  4.10M. `sort/records`는 그대로다(`Record` 필드의 복사, 5번의 다음 단계).
- ReleaseSafe 중앙값: `map/count` −3.6%, `text/lines` −1.7%, `json/roundtrip` −0.8%. 인라인된 매개변수가 남기는 비트
  사본(`mov_3`)을 `mir_pair`가 접지 않으면 `map/count`는 오히려 2.7% 느렸다.
- 리뷰가 찾은 것: 바꾸는 매개변수의 복사가 만든 cancel pad가 뒤 매개변수를 소멸시킨 것, 별칭을 옮긴 뒤 별칭을 다시
  읽은 것, 앞 인자로 빌려 준 지역 변수를 뒤 인자가 옮긴 것(`^T`에도 있던 구멍), 별칭을 접은 뒤 `&z[1]`이 원래 값을
  가리킨 것. 모두 시험으로 남겼다.
- 남은 것: hook 없는 구조체 · 옵션(`Record`), `^Dyn[T]`.

진행 (2026-12-27): 5번의 둘째 단계(hook 없는 구조체)를 마쳤다. `str` · `^T` · 함수 값과 그런 구조체만 담고 `@copy` ·
`@deinit`이 없는 구조체도 빌려 준다. `Span.sort`의 비교 함수가 받는 `buf[a]`처럼 원시 포인터로 읽은 값도 복사하지
않는다. `sort/records`의 `copy_str` · `dtor_str`가 14.2M에서 1.32M, 명령이 153M에서 116M, ReleaseSafe 중앙값이 −18.2%다.
자세한 것은 `docs/decisions/project_param_borrow.md` '결과 (구조체)'. 남은 것: 옵션 · choice, `^Dyn[T]`.

진행 (2026-12-27): 옵션 · choice도 빌려 준다('결과 (옵션 · choice)'). 네 벤치의 수치는 그대로다. 남은 것: `^Dyn[T]`.

### 3단계: 컴파일 비용

진행 (2026-12-27). 기준선은 0.5.17 뒤 master(`62a705e8`)의 ReleaseSafe, `cyber compile`의 CPU 시간 중앙값이다.
`table_convert` 45.5 ms, `word_count` 13.4 ms, `fmt` 24.1 ms, `print(1)` 5.6 ms, `use os` + `print(1)` 7.5 ms. 두 빌드를
번갈아 재고(hyperfine 10회 × 4) cycle과 명령 수를 같이 본다. 다시 잰 분해는 다음과 같다.

- 2단계 2번의 `mir_pair.elideStrCopies`가 `table_convert` 컴파일의 13%였다. 거의 모두 `foldableAlias`가 후보마다 몸 전체를
  훑은 몫이다. 지역 변수마다 쓰는 블록을 모아 그 블록만 보게 했다(`buildUseBlocks`). 바이트코드는 시험과 예제 2287개에서
  같고, CPU 시간이 `table_convert` 7.8%, `fmt` 6.8%, `word_count` 2.9% 줄었다.
- `word_count`(14 ms)에서 `print(1)`의 몫이 5.6 ms다. 내장 모듈을 실행마다 다시 읽는 비용으로, 파싱이 17%(토큰화 8%),
  `loadBuiltinChunk`가 14%다. 목표 3의 0.9배는 이 몫을 건드리지 않으면 `word_count`가 고유하게 쓰는 8 ms의 17%를 줄여야
  닿는다.
- `cyber compile`이 찍는 바이트코드 덤프(`debug.dumpBytecode`)가 5.7 ~ 6.7%다. 스크립트 실행에는 없는 일이라 목표의
  측정에서 뺀다(사용자 결정, 2026-12-27). 대신 스크립트를 곧바로 끝나게 실행해 잰다: `table_convert.cy --help`(옵션 오류로
  끝남), 빈 입력의 `word_count.cy`, 인자 없는 `fmt.cy`. 이 방식의 기준선은 `table_convert` 42.2 ms, `word_count` 13.0 ms,
  `fmt` 22.5 ms, `print(1)` 5.4 ms, `use os` + `print(1)` 7.7 ms다. 위 첫 항목까지 넣으면 `table_convert` −9.2%,
  `word_count` −2.3%, `fmt` −6.7%다.
- 토큰화: 주석을 `indexOfScalarPos`로 건너뛰고(내장 모듈 344 KB 가운데 152 KB가 주석), 이름을 지역 인덱스로 훑고, 소문자로
  시작하지 않거나 길이가 맞지 않는 이름은 키워드 표를 찾지 않는다. 시작 시간이 1 ~ 2% 줄었다(토큰화는 `print(1)`의 13%).
- 2번(만들어지는 `@destruct[T]` · `@copy[T]`)은 하지 않는다. 그 함수의 `optimize`를 통째로 건너뛰어도 명령 수가 0.3 ~ 0.7%만
  준다.
- `print(1)`(5.7 ms)의 나머지: 내장 모듈 파싱 29%, dyld 22%, 코드 생성 17%. dyld의 몫은 `--version`만 찍어도 1.7 ms로
  `/usr/bin/true`보다 1 ms 긴 것이고, 대부분 fixup 적용(가져온 심볼 222개, rebase 약 4900개, `LC_DYLD_INFO_ONLY`)이다. 코드
  생성은 `print(1)` 하나에 함수 141개를 만드는 데서 온다. fiber · scope · 빌림 표시 같은 런타임 지원 함수를 쓰지 않아도
  만든다. 조사해 보니 VM이 찾는 길을 바꿀 필요 없이 `needsBody`의 `@` 규칙을 지우면 됐다
  (`docs/decisions/project_lazy_hook_bodies.md`). 141개가 37개가 되고 시작 CPU 시간이 `print(1)` 23.5%, `word_count` 5.8%,
  `fmt` 3.7%, `table_convert` 3.3% 줄었다. 이어서 trait 구현 메서드도 trait 객체를 만들 때만 닿게 했다(같은 문서
  '한 것 (trait 구현)'). 기준선에서 `table_convert` −12.4%, `word_count` −11.8%, `fmt` −13.1%로 목표 3에 닿았다. 남은
  후보였던 인스턴스 규칙도 지웠다(`docs/decisions/project_lazy_instance_bodies.md`). 기준선에서 `table_convert` −14.5%,
  `word_count` −15.5%, `fmt` −16.3%, `print(1)` −27.8%다.
- `assignRegs`(5 ~ 8%, 그 가운데 `mir_coalesce.coalesce` 3%)는 이미 비트 집합과 밀집 인덱스로 짜여 있어, 남은 것은 알고리즘을
  바꾸는 일이다. `memset`은 여러 곳에 퍼져 있고 대부분 ReleaseSafe의 해제 채우기다.

고치는 곳은 `src/mir_bc.zig`의 `optimize`와 패스의 시작 부분, `src/mir_lower.zig`다. 2단계와 같은 파일을 고치므로 둘은
차례로 한다(7절).

1. 할 일이 없는 패스를 건너뛴다. 조건은 "그 패스가 바꿀 것이 없다"로만 잡는다. 결과로 나오는 명령은 건너뛰기 전과 같아야
   한다.
   - 나눌 구조체 · 옵션 · choice 지역 변수가 없으면 `scalarize`를 건너뛴다.
   - 포인터 너머 읽기가 없으면 `reuseLoads`를 건너뛴다. 두 번째 `propagate`는 지금도 `reuseLoads`가 무언가를 바꿨을 때만
     돈다.
   - "루프가 없다"는 조건으로 쓰지 않는다. `project_mir_opt.md` "비용"에 따르면 루프 없는 함수에서 다시 읽기를 건너뛰자
     `shapes`가 15% 느려졌다. 루프 안에서 불리는 짧은 메서드에 그 패스가 듣기 때문이다.
   - 결과 (2026-12-27): 하지 않는다. 대부분의 패스가 이미 할 일이 없으면 일찍 끝난다(`scalarize`는 나눌 것이 없으면 첫 훑기
     뒤, `elideStrCopies`는 `hasStrCopy`, `forwardAddrs`는 `local_addrs`, `dropIdleMarks` · `elideElemRetains`는 후보 훑기,
     `simplify`는 블록이 둘 미만일 때, 두 번째 `propagate` · `simplify`는 앞 패스가 무언가를 바꿨을 때만). 패스 전후로 몸의
     지문을 비교해 재 보니 `table_convert`에서 바꾸는 것이 없는 호출에 드는 시간은 `optimize`의 19%(컴파일의 약 5%)였고, 그
     가운데 `scalarize`의 몫은 뒤 패스가 쓰는 `addressed`를 모으는 일이라 건너뛸 수 없다. 나머지에서 가장 큰
     `reuseLoads`(실행당 약 0.4 ms)를 "같은 지역 변수 너머의 읽기가 둘 이상"으로 거르게 해 보니 명령 수가 0.2 ~ 0.3% 줄고
     CPU 시간은 잡음 범위였다. 시간은 무언가를 바꾸는 호출에 든다(`elideStrCopies` 23%, `propagate` 16%, `simplify` 11%,
     `removeDead` 10%). 프로파일(`table_convert`, 300회)에서 `optimize`는 컴파일의 26%, `genBody`는 28%(`assignRegs` 13%),
     `_platform_memset`은 3.3%다.
2. 만들어지는 `@destruct[T]` · `@copy[T]`(`word_count`에서 46개)를 일반 MIR 경로보다 가볍게 만든다. 모양이 정해져 있으므로
   최적화 패스가 필요 없을 수 있다.
3. 패스가 지역 변수와 블록마다 배열을 다시 잡고 채우는 비용(`memset` 3 ~ 4%)을 줄인다. 함수 크기만큼만 지운다.
   - 결과 (2026-12-27): 하지 않는다. 지금 빌드의 `table_convert` 시작(300회)에서 `memset`은 3.1%이고, 패스가 배열을
     채우는 몫은 거의 남지 않았다. 2단계와 3단계에서 작업 목록을 함수 사이에 다시 쓰게 되면서(`mir_bc.Cache`) 줄었다.
     - 3.1% 가운데 1.9%는 ReleaseSafe의 `std.mem.Allocator`가 잡거나 놓는 메모리를 `undefined`로 채우는 몫이다. 토큰 목록,
       MIR 본문의 목록 키우기, 패드의 지역 변수 복사 등 수십 곳에 흩어져 있어 한 곳을 고쳐서 줄지 않는다. 할당 수
       자체를 줄여야 한다.
     - 나머지는 `sema_func.ArgBorrows`(호출을 맞출 때마다 인자 8개 몫의 자리를 `undefined`로 채움, 0.3%)와 패스의
       비트 집합 지우기(각 0.1% 안팎)다.
     - `ArgBorrows`의 자리를 청크가 호출 깊이마다 두고 다시 쓰게 하고, `mir_lower.inlineCost`에서 프레임의 지역 변수를 훑는
       `regEstimate`를 싼 검사 뒤로 옮겨 보았다. 명령 수가 `table_convert` 0.3%, 다른 예제는 0.1% 이하로 줄어 코드를
       늘릴 값이 없어 되돌렸다.
4. 레지스터 배정과 방출(`mir_bc`와 `bc_emit`, 컴파일의 21 ~ 33%)을 따로 프로파일해 피할 수 있는 일을 찾는다.
   `assignRegs`가 4.5 ~ 8.3%, `bc_emit.mark_stack_ptr_bytes`가 3.2%였다. 1 ~ 3번만으로는 목표 3에 모자랄 수 있으므로 이것이
   큰 몫이다.
   - 결과 (2026-12-27): `table_convert` 시작(300회)에서 `genBody`가 28%였고, 그 가운데 호출 자리의 포인터 배치가 7%
     (`setSiteLayout` 4%, 배치를 모으는 해시 3%), `assignRegs` 자체가 5%, `coalesce`가 4%였다. 호출 자리는 7,489개로 거의 모두
     포인터를 가졌고, 자리마다 살아 있는 포인터 지역 변수가 평균 6.5개, 빽빽한 배치가 평균 59칸이었다. MIR이 자리마다 살아
     있는 지역 변수로 배치를 다시 만들게 되면서 생긴 비용이다.
     - 지역 변수가 표시하는 칸을 함수마다 한 번 계산해 두고 자리에서는 복사한다(`Gen.siteMarks` · `markLocal`). 타입이
       표시하는 칸은 위치를 옮겨도 같다(태그까지의 거리는 상대값, 시작은 8바이트 정렬). 칸이 이미 차 있으면(곁 코드에서
       레지스터를 나눠 쓰는 두 지역 변수) 지금처럼 타입을 표시해 합친다.
     - 배치를 포인터 칸의 목록(`bytecode.PtrEntry`)으로 둔다. 해시 · 비교 · 복사가 짧아지고, `patch_frame_ptrs`도 빈 칸을
       건너뛸 일이 없다. 뒤에 빈 칸만 다르던 배치가 하나로 합쳐져 배치 수가 조금 준다.
     - 시험과 예제 2287개에서 자리마다의 배치(포인터 칸과 그 칸의 값)가 HEAD와 같다. 명령 수가 `table_convert` 5.2%,
       `fmt` 1.5%, `word_count` 1.3% 줄었다.
     - `assignRegs`에는 뜨거운 줄이 없다. 지역 변수 하나당 시간이 함수 크기에 따라 조금씩만 늘고(5.4 → 10.5 tick), 지역
       변수가 300개가 넘는 함수 18개가 그 시간의 46%다. 가장 큰 줄은 끝난 구간을 거르는 루프(`active`, 약 0.8%)다.
       `coalesce`도 고르게 퍼져 있다. 줄이려면 배정 방식을 바꿔야 한다.
5. ReleaseSafe의 큰 할당과 해제에서 `undefined` 채우기를 뺀다(`src/heap.zig`의 큰 객체 경로에서 `rawAlloc` · `rawFree`).
   JIT 계획 0단계 "재면서 찾은 것" 3번이다. `string/append` 시간의 약 2/3가 이 `memset`이었다. 실행 시간의 일이지만 작아서
   여기에 둔다.
   - 잃는 것: 해제할 때 채우는 값은 해제한 메모리를 다시 쓰는 결함을 드러낸다. Debug 빌드는 그대로 채우는지 확인하고,
     빼는 범위를 큰 객체로 한정한다.
   - 메모리 한도 계측(`mem_account`)이 같은 값을 세는지 확인한다.
   - 결과 (2026-12-27): `src/heap.zig`의 큰 객체(`allocBigObject` · `freeBigObject`)와 바이트 버퍼(`new_byte_buffer` ·
     `free_byte_buffer` · `freeAllBuffers`)가 `rawAlloc` · `rawFree`를 부른다(`allocBig` · `freeBig`). Debug와
     trace 빌드(`fill_big`)는 그대로 채운다. `mem_account`는 vtable을 감싸므로 같은 바이트를 센다. ReleaseSafe 벤치에서
     `string/append` 29.6 → 11.9ms(−60%), `for/for` −8.2%, `text/lines` −3.8%, `call/closure` −4.7%였고 나머지는 ±2% 안이다.
6. 실행을 넘는 캐시를 설계만 검토한다. 템플릿 인스턴스가 대부분이므로 "core와 std의 결과를 굽는" 안(`project_precompiled_bytecode.md`
   후보 1)의 이득이 생각보다 작을 수 있다. 사용자 스크립트를 통째로 캐시하는 안(`.pyc` 방식, 후보 2)과 견준다.
   필요한 것은 안정된 이름으로 된 재배치 형식(4.3절)이다. 결과는 `project_precompiled_bytecode.md`에 덧붙인다.
   - 결과 (2026-12-27): 둘 다 지금 하지 않는다(`project_precompiled_bytecode.md` '설계 검토'). 닿을 때만 만들게 된 뒤로
     인스턴스의 몫은 컴파일의 4 ~ 24%로 작고, `print(1)`과 `use os`는 컴파일의 84 ~ 88%가 라이브러리 소스의 토큰화와 파싱이다.
     캐시 대신 라이브러리 함수 본문의 파싱을 닿을 때로 미루는 일(기대 `print(1)` 약 10%)과, 큰 std 파서 함수의 코드 생성
     비용을 먼저 본다.
     - 본문 파싱 미루기를 했다(`docs/decisions/project_lazy_body_parse.md`). 시작 CPU 시간이 `print(1)` −10.2%,
       `use os` + `print(1)` −11.9%다.
     - 큰 std 파서 함수의 코드 생성(2026-12-28, `docs/decisions/project_lazy_codegen.md`): 인라인을 끄면 `table_convert`
       시작이 24% 줄지만, 덜 펼치는 손잡이는 모두 `json/roundtrip`에서 9 ~ 16%를 잃어 하지 않는다. 출력 바이트코드는 4.6%만
       크고 시간은 펼친 MIR을 모든 패스가 처리하는 데 고루 든다. 남은 지렛대는 실행이 쓰지 않는 함수(형식마다 갈리는 파서)의
       코드 생성을 첫 호출 때로 미루는 것이고, 바이트코드의 절대 주소와 스레드 때문에 큰 일이다. 사용자가 하지 않기로
       했다(2026-12-28).

완료 기준: 5절 목표 3. 1단계 · 2단계에서 얻은 실행 시간이 줄지 않는다(`task bench:compare`).

재 본 것 (2027-01-02, 고치지 않고 남김, 사용자 결정): 3단계 끝(`cf5ef861`) 뒤 `table_convert.cy --help`가 38.2 ms에서
42.6 ms(+11.5%)로 늘었다. ReleaseSafe, 같은 장비, `hyperfine -N` 40회. 한 커밋이 아니라 01-01 ~ 01-02의 빌림 건전성
수정(N-2xx · N-3xx 약 60개)을 따라 고르게 늘었다(N-220 직전 39.6, N-220 40.4, 01-02 00:04 41.6, 05:58 42.5). 같은 사이
`print(1)`은 5.9 → 4.5 ms, `use os` + `print(1)`은 8.3 → 5.7 ms로 줄었다. 프로파일(300회, 실행당 ms)에서:

- `performChunkSema` 5.3 → 9.4, `semaReachedFuncs` 1.3 → 2.3, `genAll` 23.5 → 24.4(함수 587 → 631). 파싱은 미룬 본문
  파싱(+0.9)과 앞 파싱(−0.6)이 거의 맞선다.
- `sema_alias.prepareBranchTag` 1.63(전체의 3.8%, N-220 `7396ce11a`): 문장마다 `ownText`의 원문에서 `countNames`로
  `else` · `switch`를 `std.mem.indexOfPos`로 두 번 찾는다. 복합 문장의 원문은 몸 전체라 안쪽 문장을 깊이마다 다시 훑는다
  (중첩 깊이에 제곱). 파서가 문장마다 분기 식 수를 세어 두거나, 함수 몸에 없으면 건너뛰면 약 1.5 ms를 되찾는다.
- `sema_call.destructMayRunScript` 0.52(새것): 호출 식마다(`ir.destructRunsProgram`)와 취소 패드마다 타입을 재귀로 훑고
  구조체마다 `@deinit`을 이름으로 찾는다. 타입마다 답을 캐시하면 약 0.4 ~ 0.5 ms.
- `sema_alias.markCallArgs` 0.24 → 0.90(N-363 `literalSlices`). 나머지 약 2 ms(`semaDestructBlock3` 1.5 → 2.7,
  `semaIfBlock2` 2.0 → 3.1, `matchFunc` +1.1)는 뜨거운 줄 없이 검사가 더해진 몫이다.

### 관문을 다시 잰다

1 ~ 3단계 뒤에 JIT 계획 7절 "관문"의 표를 같은 도구로 다시 잰다. 바이트코드가 빨라지고 컴파일이 줄면 두 몫이 함께 움직이므로,
셈하는 법(9절 1번)을 먼저 정해 두고 잰다.

2026-12-28: 하지 않았다. 사용자가 성능 계획에서 할 일은 끝났다고 보았다. JIT를 다시 볼 때 이 절부터 한다.

## 7. 단계마다 공통과 세션 나누기

공통

- `task verify`, `task bench:compare -- -runs=5`, `time_split.py`로 바이트코드 몫을 다시 잰다.
- 구현 하나마다 서브에이전트 리뷰. 리뷰는 `git archive <커밋>`으로 따로 빌드하게 한다.
- 사용자에게 보이는 변화는 `docs/releases/unreleased.md`, 성능 표는 `docs/performance.md`에 적는다.
- 결정이 생기면 `docs/decisions/project_<주제>.md`와 `INDEX.md`에 적는다. 2단계 5번(borrow 추론)과 3단계 6번(캐시)은
  결정 문서가 필요하다.

세션 나누기

| 단계 | 고치는 파일 | 함께 할 수 있는 단계 |
| --- | --- | --- |
| 0단계 | `src/tools/time_split/` | 모두 |
| 1단계 | `core.cy` · `core.zig` · `string.zig` · `json.cy` · `vm.c` | 0, 3 |
| 2단계 | `bc_emit.zig` · `mir_*.zig` · `vm.c` · `vm.h`, 4번은 `sema_move.zig`와 `core.cy`의 표시 | 0 |
| 3단계 | `mir_bc.zig` · `mir_lower.zig` · `mir_prop.zig` · `mir_load.zig` · `bc_emit.zig` · `heap.zig` | 0, 1 |

2단계와 3단계는 MIR 파일과 `bc_emit.zig`가 겹치므로 차례로 한다. 2단계 4번은 `core.cy`에 표시를 더하므로 1단계와도 그
부분이 겹친다. 3단계 1 ~ 3번을 먼저 하면 2단계의 새 패스가 처음부터 "할 일이 없으면 건너뛰는" 틀을 쓸 수
있다. 1단계의 6번(정렬 특수화)은 템플릿 인스턴스를 늘려 컴파일 시간에 영향을 준다. 3단계 측정과 같이 본다.

## 8. 위험

| 위험 | 대응 |
| --- | --- |
| 네이티브로 옮긴 std가 두 번째 구현이 된다 | 기본 연산(비교, 탐색, 스캔)만 옮긴다. 의미가 많은 함수는 Cyber에 두고 안쪽 루프만 네이티브 함수를 부른다 |
| 참조 계수 쌍을 잘못 지워 해제된 메모리를 읽는다 | 2단계 2번의 조건을 모두 지키고, 표시한 함수 밖의 호출은 넘지 않는다. 무작위 프로그램 대조와 누수 검사. borrow 검사가 놓치는 열린 구멍(등록부 '빌림의 열린 구멍' 절. 계산한 인덱스로 빌린 원소를 넘기는 `scope` 호출 N-179, 지역 변수에 담은 `scope` 호출 결과 N-180, 호출이 돌려준 공유 borrow로 쓰기 N-190 등)이 이 패스의 전제를 깨는지 먼저 본다 |
| 해제된 메모리를 읽는 기존 결함이 새 패스에서 드러난다. 버퍼를 나눠 쓰는 그릇과 그 원소를 함께 빌리는 경우(N-221)와 계산한 인덱스를 거친 안쪽 원소 borrow(N-222)다 | HANDOFF의 다음 할 일 1번과 순서를 맞춘다. 2단계는 그것을 닫은 뒤에 시작하기를 권한다 |
| 패스를 건너뛰는 조건이 틀려 실행이 느려진다 | 건너뛰기 전후에 만들어지는 명령을 behavior 시험 전체에서 대조한다. 바뀌면 안 된다 |
| 네이티브 함수가 오래 돌아 중단 검사가 늦어진다 | 입력 크기만큼 도는 네이티브 함수는 일정 크기마다 검사하거나, 지금의 네이티브 탐색과 같은 기준을 문서에 적는다 |

## 9. 정할 것

1. JIT 관문의 "CPU 시간의 50%"에 컴파일 시간을 넣을지(JIT 계획 9절 6번). 이 문서는 넣기를 권한다. 첫 용도가 스크립트 CLI이기
   때문이다. 지금(JIT 계획의 3단계 뒤) 잰 값으로는, 넣으면 예제 15개 가운데 4개만 조건을 넘는다.
2. 맵의 표 형식을 바꿀지. 해시를 저장하거나 태그 바이트(swiss table)를 두면 키 비교가 줄지만 메모리와 코드가 는다. 1단계 3번
   뒤의 측정으로 정한다.
3. 매개변수 borrow 추론(2단계 5번)으로 호출 규약을 바꿀지. 2단계 1 ~ 4번의 결과를 보고 정한다.
4. 0단계의 프로파일러를 사용자 기능(`cyber -prof`)으로 열지.
5. 실행을 넘는 컴파일 캐시(3단계 6번)를 구현할지. 설계 검토 뒤에 정한다.

## 10. 관련

- `docs/specs/2026-12-24-jit-plan.md`: 앞선 계획과 측정 도구, 관문
- `docs/decisions/project_jit_gate.md`: JIT 관문과 VM 불변식
- `docs/decisions/project_mir_opt.md`: MIR 최적화 패스와 지켜야 할 것
- `docs/decisions/project_vm_fast_calls.md`: 호출과 참조 계수의 빠른 길
- `docs/decisions/project_startup_compile_cost.md`: 시작 비용과 닿을 때만 컴파일하는 본문
- `docs/decisions/project_precompiled_bytecode.md`: 미리 컴파일한 바이트코드의 걸림돌
- `docs/decisions/project_eval_order.md`: 평가 순서와 숨은 복사
- `docs/decisions/project_merge_sort.md`: 지금의 안정 병합 정렬
- `docs/decisions/project_map_str_hash.md`: `Map[str]` 키 해시를 네이티브로 옮긴 앞선 일
- `docs/performance.md`: 지금 버전의 성능 표
