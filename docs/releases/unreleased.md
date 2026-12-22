# 0.5.13 이후 변경 (미릴리스)

0.5.13(2026-12-22) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## 메모리

- 전역을 선언 역순으로 소멸한다(N-134). 전에는 선언 순서라, 뒤 전역의 `@deinit`이 앞 전역에 쓰면(`global closed []str`,
  `global conn Conn`, `@deinit`에서 `closed << name`) 이미 해제된 메모리에 써서 'Reference cycle' panic이나 'Double free'가 났다.
  깨지는 변경: 자기보다 뒤에 선언한 전역을 `@deinit`에서 쓰면 이제 'Cannot use the global `closed`: it is deinitialized
  already. ... Declare `closed` before the global whose `@deinit` uses it.' panic이다. 힙 값이 없는 전역(`int`)은 끝까지 쓸 수 있다.
- REPL과 `persist_main` 세션에서 힙 값을 담은 전역을 다음 입력이 쓰면(`global xs []int = {1}` 뒤 `xs << 2`) 'Double free'로
  프로세스가 죽었다. 입력이 끝날 때마다 전역을 소멸했기 때문이다. 이제 전역은 지역처럼 세션이 끝날 때까지 산다. 세션 전역의
  `@deinit`은 지역처럼 돌지 않는다. panic은 전역의 값도 해제하고, 그 뒤에 쓰면 'Cannot use the global `xs`: an earlier panic
  freed its value. Declare it again, and the functions that use it.' panic이다.
- 프로그램 끝의 순환 panic('Reference cycle: ...')이 아직 도는 spawn 스레드를 먼저 멈춘다(N-124). 전에는 await하지 않은 future의 스레드가
  `os.Process`의 `wait` · `read_line`에서 기다리는 동안 그 자원을 해제해 프로세스가 크래시했다. `os.Watcher`도 같은 정리를 거친다.
- 세션이 아닌 VM에서 앞 eval이 불러온 모듈의 힙 값 전역을 다음 eval이 쓰면 해제된 메모리를 읽던 것이 같은 panic이 됐다.

- `m[k]`와 `m.get_or_put(k, v)`가 부르는 키의 `hash`나 `==`(`get_or_put`이 버리는 값의 `@deinit`도)가 그 맵을 바꾸면(전역이나 `^T`의 다른 이름으로) 해제된 메모리를 읽어
  프로세스가 죽었다(N-142). 이제 `m.contains(k)`처럼 'Cannot change `g.?.m` while a call or a loop up the stack borrows `h.m`, ...'
  panic이다. 문장의 나머지 부분에서 맵을 바꾸는 것(`g.m[k].xs.append(grow())`)은 그대로 된다.
- 취소한 fiber의 `@deinit`이 panic하면 릴리스 빌드가 문구 없이 'unexpected 4'로 끝나고, 그 VM을 다시 쓰는 호스트는 다음 panic에서
  abort했다(N-143). 이제 panic 문구와 trace가 나오고 VM을 이어 쓸 수 있다. trace를 만들지 못하는 panic도 문구는 보고한다.

## 평가 순서

- 전역에서 닿는 리스트 · 맵을 제자리에서 바꾸는 호출은 인자 뒤에 자리를 찾는다(N-133). `R.m['a'] = f()`, `R.xs << f()`,
  `R.xs.append(f())`에서 `f`가 `^T` 전역 `R`을 바꾸면 값이 옛 객체로 가서 사라졌다. 이제 필드 대입처럼 새 객체에 쓴다.
- 같은 이유로, 그런 호출의 인자가 다른 이름으로 받는 쪽 객체 전체를 빌리면(`r := R` 뒤 `R.b.obj(&r.*)`) 'Cannot change `R.b` while
  a call or a loop up the stack borrows `r.*`, which shares its memory' panic이다. 전에는 불린 함수가 비어 있는 `b`를 보았다.

## 표준 모듈

- `os.File`을 `spawn`의 인자와 결과로 보낼 수 있다(`File.@send`, N-126): `spawn work(move file)`. 받는 스레드는 같은 열린 파일의 새 핸들을
  갖고(위치도 같다) 스스로 닫는다. 보낸 스레드가 그 뒤 panic해도 닫히지 않고, 받은 스레드가 panic하면 닫힌다. 전에는 'Expected
  sendable: `File`. ...' 컴파일 오류였다. 사용자 `@send` 안에서 연 파일도 `f.@send(dst)`로 넘기면 받는 쪽 것이 된다. `Trap` · `Process` ·
  `Dir` · `Watcher`는 여전히 보낼 수 없고, `s.spawn(f, {file})`은 인자를 복사하므로 안 된다(결과로는 된다).

- `type.runs_script(T)`: 컨테이너가 `T` 값에 프로그램의 코드(`hash`, 연산자, `@deinit`)를 부를 수 있는지 컴파일 타임에 답한다.
  `type.drops_script(T)`: 값으로 받은 `T`를 버릴 때 프로그램의 `@deinit`이 도는지.

## 언어

- choice의 `switch`에서 한 갈래에 여러 case를 쓸 수 있다: `case .int, .float: ...`. 전에는 설명 없는 'TODO' 컴파일 오류였다. payload 타입이
  같으면 캡처도 된다(`case .name, .string |s|`). 다르면 'One capture takes payloads of one type: `.int` has `int` and `.float` has
  `float`. ...' 컴파일 오류다.
- 본문 없는 case가 payload 타입이 다른 캡처로 이어지면(`case .c:` 다음 줄 `case .s |x|:`) 같은 컴파일 오류다. 전에는 `int`를 `str`로 읽어
  프로세스가 죽거나 틀린 값을 냈다.
- 오류 문구: choice를 `V{b = x}`로 만들면 '`V` is a choice, which `{...}` does not make. Name a case and pass its payload:
  `.case(value)`.', Zig식 `.{a = 1}`은 'Expected a name after `.`, ... A struct literal takes no `.`: `{a = 1}`.'이다. 전에는 'Can not infer
  initializer type `V`.'와 'Unsupported node: dot'이었다.

## 예제

- `examples/table_convert.cy`(CSV · TSV · JSON · JSON Lines · TOON 변환), `examples/log_stats.cy`(웹 서버 접속 로그 집계),
  `examples/table_join.cy`(CSV 두 개의 join과 그룹별 합계). Data 범주.
