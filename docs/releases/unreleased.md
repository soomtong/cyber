# 0.5.15 이후 변경 (미릴리스)

0.5.15(2026-12-24) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의
원본이다. 사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다. 전체
발견 이슈 표는 `docs/study/10-findings-register.md`에, 컴파일러 한계의 결정은
`docs/decisions/project_compiler_limits.md`에 있다.

## 오류 문구

- 컴파일 오류, panic, 표준 모듈과 CLI의 오류 문구 670여 개를 다시 썼다. 첫 문장은 무엇이 잘못됐는지, 다음 문장은 어떻게
  고치는지를 말하고 마침표로 끝난다. 오류를 내는 조건과 위치는 그대로다. 규칙은 `docs/writing-guide.md`의 "오류 메시지"
  절에 있다.
  - 이름만 있던 panic이 문장이 됐다: 'OutOfBounds' → 'Out of bounds.', 'InvalidArgument' → 'Invalid argument.',
    'MissingKey' → 'The map does not have this key.', 'Out of bounds index: 5' → 'The index 5 is out of bounds.'
  - 'Expected exclusive access. There is another active borrow to `a`.' → 'This needs exclusive access to `a`, but
    another borrow of it is alive.'
  - 'Missing return statement.' → 'A path through this function ends without a `return`. Return a value on every path.'
  - `Can not` · `can not`는 `cannot`으로, `got` · `Found`는 `found`로 통일했다.
  - 깨지는 변경: 오류 문구를 글자로 비교하는 도구와 테스트는 고쳐야 한다. `error.OutOfBounds`, `error.InvalidArgument`
    같은 오류 값과 `os.Error`의 이름은 바뀌지 않았다.

## 컴파일러

- 전역 변수의 `^T`가 가리키는 값 안에 리스트가 있을 때, 그 리스트에서 `span()`으로 얻은 원소를 빌려 넘기는
  호출(`one(&g.xs.span()[0])`)이 컴파일된다. 그런 원소의 `span()`을 도는 루프(`for g.rows.span()[0].span() |x|:`)도
  컴파일된다. 전에는 'Internal error: the code generator does not cover `address_of` in `main`.'이었다. 필드에 든
  참조(`&h.next.xs.span()[0]`)와 `^[]T`의 원소(`&p.rows[0].span()[0]`)도 같다. 지역 변수를 거칠 때처럼, 호출이나 루프가
  도는 동안 그 리스트를 바꾸면 panic이다.
  - borrow를 검사하려면 참조를 한 번 더 읽어야 한다. 다음 방법으로 읽는 참조는 그럴 수 없어 컴파일 오류다: 호출, 계산한
    인덱스(`&h.es[i - 1].r.xs.span()[0]`), 상수가 아닌 `str` 키나 `hash`를 정의한 키(`&g.m[s].xs.span()[0]`). 이때는
    참조를 먼저 지역 변수에 담는다(`n := g.m[s]`).
- `span()`의 원소를 빌리거나 지역 변수에 담을 borrow를 만든 뒤, 같은 문장에서 아래 코드가 돌면 컴파일 오류다. 전에는 그
  코드가 빌린 자리를 바꾸면 해제된 메모리를 읽었다. 보통 함수 호출에 있던 규칙과 같고, 코드가 실제로 무엇을 바꾸는지는
  보지 않는다.
  - `hash`나 `==`를 정의한 키로 맵 읽기: `two(&h.xs.span()[0], m[K{k=1}])`, `print(h.xs.span()[im[k]])`
  - 프로그램이 정의한 `@init` · `@index` · `@index_addr`: `two(&h.xs.span()[0], C(5).k)`
  - `==`를 정의한 타입을 담은 옵션 · choice · 구조체의 `==`: `two(&h.xs.span()[0], if (a == b) 1 else 2)`
  - `Display`를 구현한 타입의 `str(x)`, `hash`를 정의한 원소의 `Set[K]{...}`: `p, n := &h.xs[0], str(d)`
  - `@copy`를 정의한 타입의 값이나 그런 값을 담은 값의 복사: `two(&h.xs.span()[0], if (W{c=c, n=5}.n > 3) 1 else 2)`
  - 고치려면 먼저 계산할 값을 앞 문장으로 옮긴다(`n := m[K{k=1}]`).
- 맵의 키를 두 번 해제하던 문제를 고쳤다. 참조 뒤에 있는 맵의 값을, 값을 소유하는 키로 읽어 `scope` 함수에 빌려 줄 때
  그랬다(`one(via(&g.m[s]))`, `first(g.m[s].next.?)`). 전에는 그 뒤에 `s`를 쓰면 해제된 메모리를 읽었다. `hash`를 정의한
  키, `for via(&g.m[s]) |x|:`, 맵에 든 `^Dyn[T]`의 메서드 호출(`g.d[s].text()`)도 같았다. 호출이 도는 동안 맵이나 그
  값을 바꾸면 지금처럼 panic이다.
  - 이제 키를 숨은 지역 변수에 담고 읽을 때마다 복사한다. `@copy`를 정의한 키는 `@copy`가 더 불린다.
- `^T`가 키인 맵에서 키 객체를 해제하지 않던 누수를 고쳤다. 맵이 전역 변수이거나 참조 뒤에 있을 때 제자리에서 바꾸는
  호출(`G[p].append(f())`)과 `h.xs[p] += f()`에서 샜다. 전에는 끝에 'Reference cycle: ...' panic이었다.
- 전역 변수의 리스트나 맵에서 빌린 자리를 받는 호출의 인자에 `%`나 `*` 같은 연산이 있으면(`one(&g.xs.span()[i % 2])`)
  Debug 빌드의 컴파일러가 'Expected .add, found .imod.'로 멈추던 문제를 고쳤다.
- 값 옵션의 payload에서 원소를 빌린 뒤에 그 옵션을 바꿀 수 있는 인자가 오면 컴파일
  오류다(`two(&h.o.?.xs.span()[0], change())`). 전에는 해제된 메모리를 읽었다.
- 템플릿 매개변수(`%T type`, `%N int`)가 있는 오버로드가 인자를 받을 수 없을 때 다음 오버로드로 간다.
  `fn g(%T type, x T)`와 `fn g(a str, b ?int)`가 있으면 `g('ab', 3)`은 둘째를 부른다. 전에는 'Expected type `type`,
  found `EvalStr`.'로 끝났다. 지역 변수, 람다, `{...}` 리터럴처럼 컴파일 타임에 평가할 수 없는 인자는 아직
  오류다(`g(s, 3)`은 'Cannot find the symbol `s`.').
- `scope` 블록 이름을 허용되지 않은 방식으로 썼을 때의 오류 문구가 이제 허용되는 호출을 모두 든다: 'the block uses `s`
  other than in `s.start(...)`, `s.spawn(...)`, `s.active()`, `s.timeout(...)` and `s.cancel_after(...)`, ... Use `s`
  only in these calls, ...'. 전에는 `timeout`과 `cancel_after`가 빠져 있었다.

## URL import와 캐시

URL로 받은 것을 두는 캐시를 다시 만들었다. `use m 'https://...'`, `#c.bind_lib('https://...')`, `os.cache_url`이 함께
쓴다. 규칙은 매뉴얼의 "Import URL."에 있다.

- 보안: URL에 `..`이 든 import가 캐시 디렉터리 밖에 파일을 쓸 수 있던 결함을 고쳤다. 실행뿐 아니라 `cyber check`와
  `cyber-lsp`에서 파일을 열 때도 일어났다. 이제 파일 이름은 SHA-256이고 URL에서는 짧은 확장자만 쓴다. 0.5.15까지의 모든
  판이 해당하므로 업그레이드한다.
- 보안: `http://`로 받은 내용을 같은 주소의 `https://` import가 그대로 쓰던 결함을 고쳤다. 이제 URL이 한 글자라도 다르면
  따로 받는다.
- 깨지는 변경: 이 컴퓨터(`localhost`, `127.0.0.0/8`)가 아닌 곳의 `http://` import는 컴파일 오류다: 'Cannot import
  `http://...` over `http`, which does not protect the source from changes. Use `https`.' `https`에서 `http`로, 또는 이
  컴퓨터에서 다른 곳의 `http`로 가는 redirect도 오류다(`error.RedirectToPlainHttp`). `os.cache_url`은 `http://`를 계속
  받는다.
- 캐시의 내용이 받은 때와 다르면 멈춘다: 'The cached copy of `...` is damaged. Run the script with `cyber -r` to
  download it again.' 전에는 바뀌거나 잘린 파일을 그대로 컴파일했다. 이 검사는 손상을 찾을 뿐 서명이 아니다.
- 연결이 끊겨 `Content-Length`보다 짧게 온 응답은 오류다(`error.IncompleteResponse`). 전에는 잘린 내용을 캐시에 넣었다.
  길이를 알리지 않고 연결을 닫아 끝내는 서버의 응답은 잘렸는지 알 수 없다.
- 204나 304처럼 본문이 없는 응답에서 멈추지 않고 바로 오류로 끝난다.
- 캐시의 자리가 `~/.cyber/url`로 바뀌었다. 옛 캐시(`~/.cyber/entries`와 `~/.cyber/<host>`)는 읽지 않으므로 한 번 다시
  받는다. 지워도 된다.
- 호스트를 찾지 못했을 때의 문구: 'Cannot connect to `host`.' → 'Cannot load `url`. The host was not found.'
- 캐시의 파일은 소유자만 읽을 수 있다(0600). URL에 암호가 들 수 있기 때문이다.
- 받지 못한 `#c.bind_lib('https://...')`와 host가 없는 URL(`https:///x`)이 프로세스를 중단하지 않고 오류로 끝난다.
- `os.cache_url`의 panic이 URL과 까닭을 말한다: 'Cannot load `...`. The response code is .not_found.' 전에는
  'UnknownError'였다.
- GitHub 주소를 `raw.githubusercontent.com`으로 바꾸는 규칙은 `github.com`과 `www.github.com`에만 적용한다. 전에는
  `notgithub.com`처럼 `github.com`으로 끝나는 모든 host에 적용했다. 바꾼 주소는 `-v`를 줄 때만 출력한다.

## 도구

- `cyber fmt`가 `::` 양쪽의 공백을 없앤다. `fn Email :: parse(s str)`와 `fn Email ::parse(s str)`는
  `fn Email::parse(s str)`가 된다. `const Int[]::umin`, `global`, `type` 선언도 같다. 전에는 쓴 대로 남았다. 문법은
  그대로라 띄어 쓴 선언도 컴파일된다.
  - 이런 선언이 있는 파일은 `cyber fmt --check`가 바뀔 파일로 꼽으니 한 번 다시 포맷한다.
  - 표준 모듈, 예제, 매뉴얼과 `cyber doc --api`의 출력도 붙인 표기를 쓴다.
