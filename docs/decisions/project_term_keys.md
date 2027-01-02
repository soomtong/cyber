# 키 입력 (`term.raw`, `term.read_key`)

2027-01-02. 계획 7절 7번 답: 넣는다(사용자). 터미널 UI(화살표 메뉴, y/n, 전체 화면 도구)의 바탕이다.
`project_std_stdin.md` 11의 안을 따른다.

## 비교

| 언어 | 방식 |
| --- | --- |
| Node · Bun | `process.stdin.setRawMode(true)` + `readline.emitKeypressEvents`, `keypress` 이벤트의 `{name, ctrl, meta, shift, sequence}` |
| Python | `tty.setraw` · `termios` 직접, Windows `msvcrt.getch`, 또는 `curses`. 표준에 키 해석은 curses뿐 |
| Rust | `crossterm::terminal::enable_raw_mode` + `event::read() -> Event::Key(KeyEvent{code, modifiers})`, Windows는 콘솔 API |
| Go | `golang.org/x/term.MakeRaw`(모드만), 키 해석은 패키지(`tcell`, bubbletea) |
| Nim | `terminal.getch()`(한 바이트, 해석 없음) |
| Zig | std에 없다 |

Node의 키 이름(`up`, `return`, `f5`)과 crossterm의 `KeyCode` + 수식 키가 모양의 기준이다. 해석은 어디서나 같다:
CSI · SS3 수열, `ESC x`는 Alt, 0x01–0x1a는 Ctrl, 홀로 온 `ESC`는 짧게 기다려 가린다.

## 결정

1. 모듈은 `term`이다. 바이트는 `os`의 stdin 버퍼(`stdin_buf`)를 지난다. 그래서 `os.input`과 섞어 써도 바이트를 잃지
   않는다. 커널은 `os_keys.zig`(`os`의 일부)에 두고 `term.cy`가 `os._raw_on` · `_raw_off` · `_raw_read`로 부른다
   (`os._socket_guard`와 같은 관례). `term.zig`에 두면 안 된다: CLI는 `os` 모듈을 자기 사본의 `os.zig`로 묶고
   (`cli.zig`), 라이브러리의 `term.zig`가 가져오는 `os.zig`는 다른 사본이라 전역(stdin 버퍼, 훅)이 둘이 된다. 또
   `main.zig`가 `os.zig`를 직접 가져오므로 `os.zig`는 VM 전체(`cyber.zig`)를 가져오는 파일을 가져올 수 없다.
2. `term.raw()!`은 stdin을 raw 모드로 두는 `term.Raw`를 준다. 값이 끝나면(`@deinit`) 되돌린다. stdin이 터미널이
   아니면 `error.NotTerminal`이다. `raw.read()! -> ?Key`는 키 하나, 입력 끝이면 `none`. `term.read_key()!`은 한 키만
   읽는 지름길(raw를 켜고 한 키 뒤 끈다). "아무 키나", y/n에 쓴다.
3. raw 모드는 `cfmakeraw`에서 둘을 남긴다. `OPOST`(출력의 `\n`이 줄 처음으로도 간다, `print`가 그대로 맞다)와
   `ISIG`(Ctrl-C가 여전히 SIGINT다). Ctrl-C는 기본으로 프로그램을 끝낸다(Node · crossterm은 키로 준다. 스크립트는
   끝나는 편이 안전하다). `RawOptions{signals: false}`이면 Ctrl-C · Ctrl-Z · Ctrl-\ 도 키다. `os.Trap`이 있으면
   그쪽으로 간다.
4. 되돌리기는 여러 길로 한다. 한 프로세스에 터미널 상태는 하나이므로 전역 하나(`saved`)와 깊이를 둔다.
   - `Raw`의 `@deinit`
   - VM 정리 목록(`cl_thread_add_cleanup`): panic · 인터럽트로 heap이 쓸릴 때
   - `os.exit`(libc `exit` 전에 `_restore_terminal`)
   - 신호: SIGINT · SIGTERM · SIGHUP · SIGQUIT는 되돌린 뒤 기본 동작으로 다시 올린다.
     SIGTSTP(Ctrl-Z)는 되돌리고 멈추며, 이어지면 다시 raw로 한다(vim과 같다). SIGTSTP가 무시되던 프로세스면 달지 않는다.
   - 핸들러는 `os.zig`의 하나(`signalHandler`)를 `os.Trap`과 함께 쓴다(리뷰 High 2건). 처음에는 raw와 Trap이 각자
     핸들러를 깔고 앞 것을 `prev`로 잡았는데, LIFO가 아닌 순서(Trap 먼저 만들고 먼저 끝, raw → Trap → raw 끝 → Trap 끝
     → raw)에서 체인이 끊기거나 자기 자신을 불러 무한 재귀했다. 지금은 사용 수(`sig_users`)만 세고 처음 사용이 원래 동작을
     `trap_prev`에 두며 마지막이 되돌린다. 신호가 오면 그때 고른다: Trap이 잡으면 센다, 아니면 원래 동작(호스트 핸들러면
     부르고, 무시면 그대로, 기본이면 터미널을 되돌리고 기본 동작). 핸들러는 errno를 지키고, 터미널 설정 동안 SIGTTOU를 막아
     백그라운드에서 멈추지 않는다. Windows 콘솔 핸들러도 Trap이 Ctrl-C를 잡으면 되돌리지 않는다.
5. `Key`는 struct다: `code KeyCode`(`.char` · `.enter` · `.tab` · `.backspace` · `.escape` · 화살표 · `.home` · `.end` ·
   `.page_up` · `.page_down` · `.insert` · `.delete` · `.f1`–`.f12`), `char str`(`.char`의 글자, 적힌 대로), `ctrl` ·
   `alt` · `shift`. `key.name()`은 `'a'`, `'A'`, `'space'`, `'ctrl+c'`, `'alt+x'`, `'shift+tab'`, `'up'`, `'ctrl+up'`,
   `'f5'`, `'enter'`를 준다. `switch key.name():`으로 가르는 것이 쉬운 길이다.
6. 해석은 순수 Cyber `term.parse_keys(bytes) -> []Key`다. 시험할 수 있고, `os.Pty`로 받은 바이트에도 쓴다.
   - CSI `A`–`D` · `H` · `F` · `Z`(shift+tab), `n~`(1 · 7 home, 4 · 8 end, 2 insert, 3 delete, 5 · 6 page, 11–24 F키),
     `1;m X`의 수식(m-1의 비트: 1 shift, 2 alt, 4 ctrl), SS3 `O A`–`D` · `H` · `F` · `P`–`S`.
   - `ESC x`는 alt, 0x0d enter, 0x09 tab, 0x7f · 0x08 backspace, 0x01–0x1a ctrl+글자, 0x00 ctrl+space, UTF-8 글자.
   - 모르는 CSI 수열은 버린다(한 수열을 통째로). 잘린 UTF-8은 U+FFFD.
7. raw로 들어갈 때도 나올 때도 `TCSANOW`다. `TCSAFLUSH`는 미리 친 키(프롬프트와 raw 사이에 온 것)를 버린다.
   `confirm` · `select`는 raw에 먼저 들어간 뒤 그린다. 그사이 친 키가 메아리되지 않게.
   홀로 온 `ESC`(또는 끝나지 않은 수열)는 50 ms 더 기다린다. 그동안 스레드가 기다린다(fiber에서도, 짧다). 처음 바이트는
   fiber에서 `@await_fd`로 기다려 다른 fiber를 막지 않는다.
8. Windows는 콘솔 모드에서 `ENABLE_LINE_INPUT` · `ENABLE_ECHO_INPUT`을 끄고 `ENABLE_VIRTUAL_TERMINAL_INPUT`을 켠다.
   그러면 콘솔이 같은 VT 수열을 바이트로 주므로 해석이 하나다. 입력 코드 페이지는 바꾸지 않는다: 콘솔은 `ReadConsoleW`로
   읽으므로 상관이 없고, 콘솔 전체의 상태라 비정상 종료 때 부모 셸에 남는다(처음에는 65001로 두었다가 Fable 리뷰로 뺐다).
   `signals`는 `ENABLE_PROCESSED_INPUT`이다. ESC 대기는 `WaitForSingleObject`이고, 키 뗌 · 포커스 · 크기 같은 문자 없는
   이벤트로 풀리면 그것을 `ReadConsoleInputW`로 버리고 남은 시간을 다시 기다린다(그러지 않으면 `ReadFile`이 다음 키까지
   막힌다). 콘솔은 `ReadConsoleW`로 읽으므로(`project_std_stdin.md` 한계) 옛 conhost의 65001 `ReadFile` 문제와 상관이
   없다. 전에는 raw 모드의 이모지가 U+FFFD 키 둘이었다.
   Windows PC에서 확인(2027-01-02): 진짜 conhost 창에 `WriteConsoleInputW`로 키보드 · IME와 같은 키 이벤트(누름과 뗌,
   한글은 `VK_PACKET`, 이모지는 서로게이트 둘)를 넣었고, ConPTY(`os.Pty`)로 VT 바이트도 쳤다. 화살표 · Ctrl+화살표 ·
   F키 · Alt · Tab · Backspace · 한글 · 이모지, 홀로 온 Esc(다음 키 전에 `escape`가 나옴), 끝 · `os.exit` · panic · Ctrl-C ·
   Trap 순서 둘 뒤 콘솔 모드와 입력 코드 페이지 복구, `nosig`, `os.input` 뒤 버퍼 공유, `select` · `confirm`(화면 버퍼와
   커서 확인), `select` 중 키보드 Ctrl-C(목록 지움, 커서 보임, 130). 고친 것: `os.input`이 친 한글을 CP949 바이트로
   읽었다(위). 남는 것: 바깥에서 온 콘솔 이벤트(Ctrl-Break, `GenerateConsoleCtrlEvent`)는 `select` 중에도 키가 아니라
   콘솔 핸들러로 가서, 모드는 되돌지만 목록과 숨긴 커서가 남는다(POSIX의 SIGTERM과 같다). Windows의 `select`는
   Ctrl-C 뒤 자기에게 SIGINT를 보낼 수 없어 `os.Trap`이 있어도 130으로 끝난다. `keys.cy`의 Windows 절은 ConPTY로 VT 키 ·
   한글 · Esc, `os.input`의 한글, 프롬프트와 raw의 Ctrl-C, `nosig`를 본다.
9. 같은 단계에서 그 위에 `term.select(prompt, items) -> !?int`(화살표 · j/k · Enter · Esc), `term.confirm(prompt) -> !bool`.
   stdin이 터미널이 아니면 `select`는 줄 번호(또는 항목 글)를, `confirm`은 `y`/`n` 줄을 읽는다. 둘 다 stderr에
   그린다(fzf처럼, `$(...)`이 stdout만 받게). `select`는 한 번에 10개까지 보이고 스크롤한다. 둘은 `signals: false`로
   raw에 들어가 Ctrl-C를 키로 받고, 목록을 지우고 커서를 보인 뒤 자기에게 SIGINT를 보낸다(Trap이 잡으면 `none` · 거짓).
   프롬프트와 항목의 제어 문자는 공백이 된다(줄 수 계산이 맞게).
10. 시험: 해석은 behavior `modules/term_keys.cy`. 터미널 동작은 `verify.sh` 16단계가 `src/test/stdin/keys.cy`를
    돌리고, 그것이 `os.Pty`로 `keys_child.cy`를 띄워 키를 친다: 이름 · 메아리 없음, 끝 · `os.exit` · panic · Ctrl-C
    뒤 `stty`로 되돌림 확인, `os.input`과 버퍼 공유, `signals: false`, `select` · `confirm`. Windows는 8번 끝의 일부.
11. 남김: 마우스, 창 크기 바뀜 이벤트(SIGWINCH), bracketed paste, kitty 키보드 규약, 줄 편집(`readline`).
