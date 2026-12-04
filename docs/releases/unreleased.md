# 0.5.7 이후 변경 (미릴리스)

0.5.7(2026-12-02) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## `os.Dir.walk`

`os.Dir.walk()`가 구현되었다(전에는 `panic('TODO')`). `dir.walk()`는 `os.Walker`를 돌려주고, `while w.next()! |e|:`로 디렉터리
트리를 깊이 우선으로 돈다. 디렉터리를 먼저 내고 그 내용을 낸다. 한 디렉터리 안의 순서는 OS가 주는 대로다. 항목 `os.WalkEntry`는
`path`(walk 루트 기준 상대 경로, 구분자는 `/`, Windows는 `\`), `name`(기본 이름), `kind`(`FileKind`)를 가진다. 심볼릭 링크는
`.sym_link`로 내고 따라가지 않는다. Walker는 루트 디렉터리의 핸들을 따로 열어 원래 `Dir`를 빌리지 않는다. 열린 하위 디렉터리는
다 읽었을 때, 또는 Walker가 해제될 때 닫힌다. 루트 열기 실패와 닫힌 `Dir`(`error.InvalidArgument`)는 첫 `next()`의 오류로
나온다. 하위 디렉터리를 열지 못하면 그 항목을 건너뛰고 오류를 돌려주며, 다음 호출은 그 뒤 항목부터 이어진다. 디렉터리를 읽다
오류가 나면 그 디렉터리를 닫고 부모의 나머지로 이어진다. Windows에서 reparse point(심볼릭 링크, junction)는 디렉터리를
가리켜도 `Dir.iterator()`와 `walk()`에서 `.sym_link`로 나온다(전에는 `.directory`). 결정 `docs/decisions/project_os_walk.md`.

## `str.lower` · `str.upper`의 유니코드 매핑

깨지는 변경: `lower()` · `upper()`가 ASCII만이 아니라 유니코드 대소문자를 바꾼다. Python · Rust와 같은 전체 매핑이다:
`'NAÏVE Café'.lower()`는 `'naïve café'`(전에는 `'naÏve café'`), `'Straße'.upper()`는 `'STRASSE'`처럼 글자 수가 바뀔 수 있고,
낱말 끝의 `Σ`는 `ς`가 된다(`'ΟΔΟΣ'.lower()`는 `'οδος'`). 터키어 같은 언어별 매핑은 하지 않는다. UTF-8이 아닌 바이트는 그대로
둔다. 표는 UCD 18.0.0(regex와 같은 판)에서 만든다(`src/tools/gen_unicode_case.cy`). 결정 `docs/decisions/project_unicode_case.md`.
`Σ` 앞에 UTF-8이 아닌 바이트가 있으면(`'A\xffΣ'.lower()`) 호스트가 assert로 죽던 것을 고쳤다(F-262): 그 바이트는 cased가 아니다.

## `m[k]`는 맵 안의 자리, `Map.get_or_put`

버그 수정(F-259): `m[k].append(x)`, `m[k].inc()`처럼 `m[k]`를 바꾸는 메서드가 맵 안의 값을 바꾼다. 전에는 복사본을 바꾸고
버려 아무 일도 없었다. `m[k].n = 5`(전에는 'CompileError: TODO')와 `m[k] += 1`도 맵 안의 값을 바로 바꾼다. 읽기
(`v := m[k]`)는 전처럼 복사다. Map · HashMap에 `@index_addr`를 더했다.

`get_or_put(key, val)`: 키가 없으면 `val`을 넣고 맵 안의 값을 `&&V`로 빌려 준다(Python `setdefault`, Rust
`entry().or_insert()`). `counts.get_or_put(w, 0).* += 1`, `index.get_or_put(word, {}).append(p)`.

깨지는 변경: 맵을 바꾸는 메서드(`m[k] = v`의 `@set_index`, `set`, `remove`, `try_remove`, `clear`)가 수신자를 `&&`로 받는다.
`r := &m[k]`나 `get_or_put`의 결과가 살아 있는 동안 맵을 바꾸면 'Expected exclusive access. There is another active borrow to
`m`.'이다. `&Map` 매개변수로 받은 맵에는 키를 넣고 빼거나 관리되는 값을 바꿀 수 없어 `&&Map`으로 받는다(`int` 같은 값을
제자리에서 바꾸는 `m[k] += 1`은 `&Array`의 `a[0] = 5`처럼 된다). `^Map`은 `^Array`처럼 `.*`로 바꾼다
(`counts.*[w] = 1`). 객체 안의 맵에 쓰는 `@set`은 `&&T` 수신자로 선언한다.

`for xs |m|:`가 `NoCopy` 원소를 복사하려 하면 오류가 빌림을 안내한다: '`Map[int, int]` can not be copied into `m`
(`NoCopy`). Borrow each element instead: write `&m` in the capture.'(전에는 'Cannot copy `R`, type implements `NoCopy`.')
결정 `docs/decisions/project_map_place.md`.

## 자리를 찾는 순서와 전역 버퍼의 빌림

버그 수정(F-260): `m[k].append(f())`, `xs[i].append(f())`, `m[k] += f()`에서 `f`가 같은 맵 · 리스트에 넣으면 해제된 메모리에
쓰거나 값을 잃었다(`m['a'] += ins(&&m)`가 1, 전역 `G['a'].append(grow())`가 panic · 이중 해제). 이제 키는 소스 순서대로 먼저
계산하고, 자리는 인자와 오른쪽을 계산한 뒤에 찾는다(Python과 같은 결과). 인자가 그 키를 지웠으면 `panic: MissingKey`,
리스트를 비웠으면 범위 밖 panic이다. `Array`는 맵 자리 이전부터 있던 구멍이다.

깨지는 변경(F-261): 전역 리스트 · 맵의 버퍼 안을 빌린 것을 지역에 둘 수 없다. `r := &G[k]`는 쓰레기 값을, `r := G.get_or_put(k, v)`는
컴파일러 panic을 냈다. 이제 '`G.get_or_put('a', 0)` borrows into a list or a map that a global holds, and a call can change the
global and move what the borrow points to. Use the borrow in the statement that takes it (`G[k] += v`,
`G.get_or_put(k, v).* += 1`), or copy the value.'이다. 같은 문장에서 쓰는 `G.get_or_put(k, {}).append(v)`는 되지만, 그 인자가
프로그램의 함수를 부르면(`.append(f())`, core의 `k.concat('!')` · `G.size()`는 된다) '... this argument can run code that changes the global and moves what
the borrow points to. Read the argument into a local first.'이다. 전역 리스트 · 맵 안의 구조체에 `&&` 메서드를 부르면
(`A[0].inc()`) 'Expected parent local.' 대신 지역에 복사해 바꾸고 되돌리라는 오류다.

## `else opt |x|:`

`else`의 조건도 `if`처럼 옵션을 풀어 캡처로 받는다: `if find(a, x) |i|: ... else find(b, x) |i|: ... else: ...`. 캡처 없는 `if` 뒤에도
쓰고, 컴파일 타임 `#else opt |x|:`도 된다. 전에는 'Expected colon after else if condition.'이라 조건을 `!= none`으로 보고 다시 읽어야
했다. tree-sitter 문법(`else_if_clause`의 `capture`)도 고쳤다. 결정 `docs/decisions/project_else_capture.md`.

## `str.count(needle)`

`s.count(needle)`가 `needle`이 겹치지 않게 나오는 횟수를 센다(`'aaaa'.count('aa')`는 2). 빈 `needle`은 Python · Go처럼 룬
수 + 1이다. 인자 없는 `count()`는 전처럼 룬 수. 매뉴얼에 문자열 찾기 절("Searching.")을 더했다.

## 예제 `examples/inverted_index.cy`

karan Data Structures의 역색인. 주어진 파일과 디렉터리 아래의 텍스트 파일(없으면 내장 표본 다섯)을 낱말마다
`Map[str, []Posting]`으로 색인하고, 한 줄씩 질의를 받는다: 모두 있어야 할 낱말, 따옴표 안의 구(차례대로 붙어 있어야 함),
`-낱말`(없어야 함, 낱말 안의 `-`는 아님: `e-mail`), 대소문자 무관. 읽을 수 없는 디렉터리는 알리고 건너뛴다. 맞는 문서는 tf-idf로 줄 세워 그 줄과 함께 보인다. 예제가 끌어낸 변경: `str.lower` ·
`upper`의 유니코드 매핑, `os.Dir.walk`, `m[k]` 자리와 `Map.get_or_put`, `str.count(needle)`. 매뉴얼에는 Maps의 "Changing a value
in place.", "Searching.", Regular expressions의 낱말 나누기와 갈래 질의 파싱을 더했다.

## `Heap[T]`

core에 우선순위 큐 `Heap[T]`를 더했다. `T`의 `<`로 비교하는 이진 최소 힙이다: `Heap[int]{5, 1, 4}`(O(n)로 쌓는다),
`push(val)`, `pop() -> ?T`(가장 작은 것), `peek() -> ?T`, `len()`, `clear()`. 다른 순서는 원소 구조체에 `<`를 선언한다.
원소는 복사할 수 있어야 하고 `<`가 있어야 한다. 아니면 만드는 자리에서 '`Heap` orders its elements with `<`, and `Q` has none.
Declare ``fn (&Q) `<`(o &Q) -> bool``.' 같은 오류다. 같은 원소가 나오는 순서는 정하지 않는다. 결정
`docs/decisions/project_heap.md`.

## 템플릿 매개변수 trait 제약의 오류 문구

`type Box[T Copyable]`에 `Box[Array[int]]`처럼 제약을 구현하지 않는 타입을 주면 '`Array[int]` does not implement `Copyable`,
which the parameter requires.'(전에는 'Expected type `Copyable`. Found `type`.').

## 그래프 예제 넷

karan Graph 범주: `examples/connected.cy`(links로 그래프 만들기, BFS 연결 성분, Kosaraju 강한 연결 성분),
`examples/shortest_path.cy`(Dijkstra), `examples/spanning_tree.cy`(Kruskal + union-find, Prim으로 대조),
`examples/euler_path.cy`(Hierholzer, 쾨니히스베르크 다리와 한붓그리기 집). 간선은 줄마다 `a - b`(양쪽) · `a -> b`(한쪽)와
선택적 무게로, 넷이 같은 파일을 읽는다. 노드 10만 · 간선 50만에서 Dijkstra 약 3초, 최소 신장 트리 약 4초(Release), 결과는
Python `heapq` · Kruskal과 같다. 입력이 비면 'No links.' · 'No edges.'로 알린다. `Heap`의 `items` · `sift_down` · `swap`은
비공개(`-`)다. 매뉴얼에는 "Heaps." 절과 슬라이스를 스택(`pop()`) · 큐(앞에서 걷는 인덱스)로 쓰는 깊이 우선 · 너비 우선 탐색
예를 더했고, 목차에서 빠졌던 절(Searching, Case conversion, Changing a value in place, Reading input,
Running programs, Files and directories, Paths)을 넣었다.

## 매뉴얼 보강: 지난 예제의 이디엄

`examples/README.md`의 Numbers · Classic Algorithms 서른셋에서 쓴 규칙 · 패턴 · 이디엄을 `docs/docs.md`의 해당 절에 예와 함께
채웠다. 나머지의 부호와 올림 · 반올림 나눗셈, 비트 읽기, `int.parse`의 `!else |err|` 분기, NaN을 막는 범위 검사, 센트로 세는
돈, 새 "Splitting and trimming." 절, `[]T(n, v)` · `last` · `contains` · `+= xs[i..]`, `[N]T[..]`, 부분 슬라이스 정렬, 값을
만드는 타입 네임스페이스 함수, enum 메서드 · 문자열에서 읽기 · case 목록, choice의 `switch self.*`, 값이 여럿인 `switch` 식,
함수 템플릿의 타입 인자와 람다, 문자열 템플릿 안 `if` 식과 `?else` 우선순위, `check(t) and all_ok`, `os.args` · `eprint` ·
`os.exit` · `!?T`, 파싱 함수를 받는 제네릭 `ask` · 빈 줄에서 멈춤 · `\r` `\e[K` `\a`, 새 "Math." 절, `int`를 넘는 수의 limb
계산, `unwrap_error()`, `[]byte`로 모은 문자열, 다음 시각까지의 `Duration`과 `subsec_nanos`, 프로세스 여럿을 한꺼번에 띄우고
기다리기, PEG 캡처 트리를 재귀로 계산하기.

## `x !else none`과 `if (c) x else none`

`!else`의 기본값이 `none`이면 결과가 payload의 옵션 `?T`다(`return int.parse(t) !else none`, `port := int.parse(s) !else none`).
목표 타입 없는 `if (c) x else none`도 `?T`라 람다에서 된다(`|s| if (s.len() > 3) s else none`). 전에는 'Expected `?T` to
infer `none` value, found `Int`.'. 예제 `parallel_jobs` · `background_job`은 숨은 `os.now()` · `os.sleep(ns)` 대신
`time.monotonic()` · `time.sleep(d)`를 쓴다. 결정 문서 `docs/decisions/project_none_default.md`.

## `[N]T`의 슬라이스 읽기 메서드

고정 길이 벡터 `[N]T`에 `contains` · `index` · `join` · `last` · `max` · `min` · `max_by_key` · `min_by_key` · `sort` ·
`sort_by_key` · `reverse`가 생겼다(`Array`처럼 `Span`에 맡긴다). 전에는 `Functions[..].contains(x)`처럼 `[..]`를 거쳐야
했다. 예제 `limit.cy`가 `Functions.contains` · `Functions.join`을 쓴다.

## `E.cases()`

모든 enum 타입에 `E.cases()`가 생겼다. 모든 case를 선언 순서로 담은 `[N]E`라 `for Base.cases() |b|:`로 돌고 `len` ·
`index`를 쓴다. enum이 `fn E :: cases()`를 선언하면 그것이 먼저다. `str(e)`가 보간과 같은 `Weekday.monday`를 준다(전에는 'Can not convert `Weekday` to `str`.'), 그래서
`Weekday.cases().join(' ')`도 된다. 결정 문서 `docs/decisions/project_enum_cases.md`.

## 룬 분류, `str(runes)`, `split()`

`r32`(`s.runes()`의 룬)에 Go 이름의 유니코드 판정이 생겼다: `is_letter` · `is_digit` · `is_number` · `is_space` ·
`is_upper` · `is_lower` · `is_punct`, 그리고 룬 하나를 바꾸는 `upper()` · `lower()`. `str(runes)`가 `[]r32`를 한 번에
문자열로 만든다. 인자 없는 `s.split()`이 공백의 연속에서 나누고 빈 문자열을 버린다(Python `s.split()`). 결정 문서
`docs/decisions/project_rune_class.md`.

## 룬의 출력, `\u{H..}`, `[&]T` 인자

- 깨지는 변경: `str(r32)`(그래서 `print`와 보간)는 룬의 글자다. 전에는 `0x1f436` 같은 16진수였다. 숫자는 `r.fmt()` ·
  `int(r)`. 룬이 아닌 값은 U+FFFD로 쓴다. `r.is_rune()`과 `r.len_utf8()`(UTF-8 바이트 수)이 생겼다.
- 문자열 이스케이프 `\u{H..}`: 16진 1..6자리의 룬을 UTF-8로(`'caf\u{e9}'`, `'\u{1F600}'`). 서로게이트와 `10FFFF` 너머는
  컴파일 오류.
- `[]T` · `Array[T]` · `[N]T`를 `[&]T` 매개변수에 그대로 넘긴다: `f(nums)`가 `f(nums.span())`과 같다. 제네릭 `[&]%T`도
  원소 타입을 묶는다. 오버로드에서는 span 없이 맞는 후보가 먼저다(`xs += xs`는 전처럼 복사). 결정 문서
  `docs/decisions/project_span_arg.md`, `project_rune_class.md`의 후속.
- 고침: 제네릭 함수의 `scope` 반환이 인자의 수명을 이어받는다. 전에는 `keep(mk().span())`(`fn keep(scope xs [&]%T) ->
  scope [&]T`)이 컴파일되고 해제된 메모리를 읽었다. 이제 'Cannot assign to local `s` with a value that has a shorter
  lifetime.' 오버로드 호출에 옮길 수 없는 `NoCopy` 값(`self.out.append(self.arr)`)이 'Cannot copy `Array[str]`' 대신 맞는
  후보를 찾는다.

## Text 예제 일곱

karan Text 범주: `examples/reverse.cy`(룬 단위 뒤집기), `examples/pig_latin.cy`, `examples/vowels.cy`,
`examples/palindrome.cy`(유니코드 글자 · 숫자로 판정, 가운데에서 넓혀 가장 긴 회문), `examples/word_count.cy`(`wc`와 많이
쓴 낱말, 결과는 Python과 같다), `examples/ciphers.cy`(Caesar · Vigenère · Vernam, `random.secure_bytes` 일회용 패드,
카이제곱으로 Caesar 풀기), `examples/regex_query.cy`(일치 표시, 그룹 이름, 패턴 오류 아래 caret). 룬 분류 · `str(runes)` ·
인자 없는 `split()`, `str(r32)` · `len_utf8` · `\u{H..}`, `[&]T` 인자 변환을 끌어냈다. 매뉴얼에는 글자별 개수 벡터와
상수 벡터 조회, `capture_names`, 룬 단위 caret, "인자 아니면 한 줄씩" 입력 꼴을 더했다.

## 여러 인덱스, 함수 안의 `const`, Classes 예제에서 나온 고침

- `m[r, c]`: 인덱스 연산자가 여러 인덱스를 받는다. `@index(r, c)` · `@set_index(r, c, v)` · `@index_addr(r, c)`.
  인덱스는 한 번씩 왼쪽부터 평가한다. 개수가 맞지 않거나 범위를 다른 인덱스와 섞으면 컴파일 오류. 결정
  `docs/decisions/project_index_multi.md`.
- 함수 본문과 블록의 `const`: 선언부터 블록 끝까지 보이는 컴파일 시간 상수. 지역 변수를 읽으면 오류. 결정
  `docs/decisions/project_const_local.md`.
- `?^Dyn[Shape]`를 돌려주는 함수가 `return ^Circle{...}`를 받는다(전에는 타입 오류).
- 옵션의 `== none` · `!= none`이 페이로드의 `==` 없이 태그를 본다: `^Dyn[Shape]` · `Map`을 담은 옵션도 된다.
- 반환값 없는 함수에서 맨 `return`이 식 안에도 온다: `seen.append(o ?else return)`, `max(o ?else return, 0)`.
- `[N]T.to_slice()`: 상수 벡터를 늘릴 수 있는 슬라이스로 복사(전에는 `Words[0..].to_slice()`).
- 고침: 임시 `^Dyn` 값의 메서드 호출(`parse().area()`)이 그 값을 해제하지 않아 누수가 났다.
- 고침: 인자 목록 밖의 `return ,a`는 전처럼 'Expected an expression after `return`.'

## Classes 예제 다섯

karan Classes 범주: `examples/shapes.cy`(trait `Shape`과 `[]^Dyn[Shape]`, 면적순 정렬), `examples/vending_machine.cy`(동전
상자로 거스름돈을 되짚어 찾고 못 주면 판매 거절, error set과 이유 `switch`), `examples/matrix.cy`(`float`과 정확한 분수 위의
`Matrix[T]`, 가우스-조르당 소거로 행렬식 · 역행렬 · 연립방정식, `m[r, c]`), `examples/family_tree.cy`(가장 가까운 공통 조상으로
촌수 이름, 사람은 `^Person`이 아니라 이름의 `Map`으로 가리킴), `examples/library.cy`(날짜 로그로 대출 · 반납 · 연장, 연체료).
위 절의 여러 인덱스 · 함수 안 `const` · `?^Dyn` 반환 · 옵션 `== none` · 식 안 맨 `return` · `[N]T.to_slice`와 임시 `^Dyn` 누수
수정을 끌어냈다. 매뉴얼에는 `[]^Dyn[Shape]` 목록과 템플릿의 `T(0)` 수 꼴을 더했다.

## `E.from_name`, Classes 예제 다듬기

- 모든 enum에 `E.from_name(text) -> ?E`: 선언한 이름 그대로의 case, 없으면 `none`(Zig `std.meta.stringToEnum`과 같다).
  명령 · 태그 문자열을 enum으로 바꿔 `switch`가 모든 case를 다루게 한다.
- 키워드 이름의 case(`case `return``)를 dot 리터럴 `.`return``과 `Action.`return``으로 쓴다(전에는 선언만 되고
  'Could not infer ...' · 'Expected identifier.').
- 깨지는 변경: `time`의 `Time` · `DateTime` · `Date` · `Duration`이 `Display`다. `print(d)` · `str(d)` · `'%{d}'`가
  `format()`의 텍스트(`2026-03-02`, `1h30m`)를 준다. 전에는 `Date{days=20514}` 같은 레코드 꼴. 결정
  `docs/decisions/project_enum_from_name.md`.
- Classes 예제에서 문자열 `switch`(명령, 도형 종류, 성별)를 enum과 `from_name`으로, 맵 키 모으기를 `keys()`로,
  `split('\n')`을 `lines()`로, 짝 인덱스 계산을 `step_by(2)`로, 한 줄씩 넣던 맵을 맵 리터럴로 바꿨다. `Matrix`는
  `with Display`로 `%{m}`에 찍히고, 파서는 행을 다시 복사하지 않는다.
- Fable 리뷰(2026-12-04) 뒤: library의 카탈로그를 맵 리터럴로, 같은 책 두 번 대출 · 들여쓴 주석 줄 고침, matrix의 정사각이
  아닌 행렬 · 크기가 다른 벡터가 panic 대신 안내, `map`으로 float 변환, 다중 대입 swap, family_tree의 `Sex.pick` ·
  `lineal`과 부모 중복 거절, vending_machine의 동전 오류를 따로 둔 error set · 대소문자 무시 명령, shapes의 `nan` · `inf`
  거절과 enum에서 만든 도형 목록. alarm · sieve · parallel_jobs도 `Duration`을 그대로 보간한다.

## Data Structures 예제 다섯, 출력의 빌림

- `print` · `eprint` · `log` · `str(x)`와 문자열 보간이 복사할 수 없는 변수 · 필드(`Map`, 맵을 가진 struct)를 옮기지 않고
  빌린다. 전에는 `print(m)` 뒤의 `m`이 'was moved'. 같은 동작의 사용자 함수는 `#[view]`. 결정
  `docs/decisions/project_print_view.md`.
- `for`가 `next`의 커서 매개변수가 `&&S`이면 배타 빌림으로 넘긴다: 연결 리스트가 `?^Node` 커서로 순회한다. 매뉴얼의
  `for` 설명을 실제 프로토콜(`iterator()`의 커서, `next(cursor)`)로 고쳤다.
- 제네릭 `?%T` 매개변수가 옵션이 아닌 값을 받는다(`count(first)` with `fn count(n ?^Node[%T])`, 전에는 'Expected template
  `Option`. Found `Ref`.'). 오버로드된 함수의 `?%T`는 그대로 옵션만 받아 오버로드 선택은 바뀌지 않는다.
- 예제(karan 밖, 사용자 결정 2026-12-04): `examples/linked_list.cy`(뒤집기, 두 커서로 가운데, 병합 정렬, 반복 제거),
  `examples/binary_tree.cy`(이진 탐색 트리, 스택 커서 순회, 범위, 삭제, 옆으로 그리기), `examples/trie.cy`(룬 트라이 자동 완성),
  `examples/lru_cache.cy`(맵 + 인덱스로 이은 이중 연결 슬롯), `examples/ring_buffer.cy`(`tail`과 이동 평균, `push`가 밀려난
  값을 돌려줌). 매뉴얼에 인덱스로 잇는 이중 연결과 커서 순회를 더했다.
- 고침(리뷰): 한 호출에서 빌린 값을 다른 인자가 옮기면 컴파일 오류(`keep(&m, move m)`, `#[view]`의 `two(m, move m)`,
  `two(&h.m, move h.m)`, `w.eat(move w)`). `==`의 왼쪽(`p == re(move p)`)과 리터럴의 빌림 필드(`V{r=&m, o=move m}`)도 같다.
  전에는 통과해 빌림이 옮겨진 값을 가리켰다. 'Cannot move `m`: `m` is borrowed earlier in the same call or expression, and the
  borrow is alive until it ends. Clone it, or move it in a statement of its own.' 필드 단위라 다른 필드는 옮겨진다
  (`l.all.append(move l.cur)`).
- 고침(리뷰): 앞 인자가 리스트 · 맵의 원소를 빌리면 뒤 인자의 중첩 호출이 그 지역을 `&&`로 빌리지 못한다
  (`two(&xs[0], grow(&&xs))`, `two(&xs[0], xs.clear())`, 전에는 해제된 원소를 읽음). 'Cannot borrow `xs` exclusively in a call that
  also borrows `xs[0]`: ...' 수신자는 인자 뒤에 자리를 찾으므로 `xs.append(xs.pop().?)`는 그대로.
- 고침(리뷰): `&Dyn[T]`가 `&T`처럼 주인을 빌린다. `var d &Dyn[Named] = &p` 뒤 `move p`, `three(&p, move p)`가 이제 오류(전에는
  해제된 값으로 `name()`을 부름).
- `for`의 `&&` 커서를 `next`의 모든 overload에서 찾는다(`next()`가 먼저 선언돼도). `#[view]` 함수가 `-> T`로 빌림을 돌려주면
  `scope x %T` · `-> scope T`를 안내한다.

## 전역 · `^` 뒤 자리의 실행 시간 배타성 검사

- 고침(리뷰의 남은 구멍): 전역이나 `^T` 뒤의 자리를 호출이나 `for`가 빌린 동안 다른 이름(전역, 같은 객체를 가리키는 다른
  `^`)으로 바꾸면 panic한다. 전에는 빌림이 해제된 메모리를 가리켰다(`for h.xs`의 몸에서 `g.xs = {}`, `f(&g)` 안의 `g = {}`,
  `print(h.m)` 중 원소의 `text()`가 `g.m[k] = v`). 'Cannot change `g.xs` while a call or a loop up the stack borrows `h.xs`,
  which shares its memory: the borrow would point to freed memory. Change it after that call or loop ends.'
- 같은 자리를 `&&`로 빌리면(`for g.xs`의 몸에서 `grow(&&h.xs)`, `&&` 메서드 안에서 `for g.xs`) 'Cannot borrow `h.xs`
  exclusively while a call or a loop up the stack borrows `g.xs`, ...'.
- `^T`를 빌림으로 넘기면(`h.walk()`의 `&H` 수신자, `for l |x|`의 `l ^[]str`) 대상 전체가 적힌다. 그래서 `&` 메서드 안에서
  전역 별칭으로 같은 객체의 관리형 필드를 바꾸면 panic한다.
- 단위는 메모리 범위다: 같은 객체의 다른 필드(`for p.a` 중 `p.b = v`)는 된다. 호출의 빌림은 호출이 끝나면 풀린다
  (`g.xs = plus(&g.xs)`). 빌림을 돌려주는 호출은 문장 끝까지 적혀 `if first(&g.xs).* == 1: g.xs = {}`는 panic한다.
  지역만 쓰는 코드는 검사하지 않는다. 결정 `docs/decisions/project_alias_exclusivity.md`.

## 다른 전역으로 초기화한 전역

- 고침(Fable 리뷰가 찾음, 예전부터 있던 것): 전역 초기화식이 다른 전역을 읽으면 복사하지 않고 같은 값을 공유했다.
  `global cur ^H = a` 뒤 `cur = b`가 `a`의 객체를 해제하고, `global ys []int = xs`는 `xs = {}` 뒤 해제된 버퍼를, `Map`은
  이중 해제로 abort했다. 이제 대입처럼 복사한다(`^T`는 retain). 복사할 수 없는 값은 컴파일 오류 'Cannot copy
  `Map[str, int]`, type member implements `NoCopy`.'

