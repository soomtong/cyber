# 개발 노트

작업 방식 · 릴리스 · 테스트 요령 · 구현 함정처럼 세션이 바뀌어도 그대로 쓰는 지식. 진행 중인 일은 `HANDOFF.md`, 결정은
`docs/decisions/INDEX.md`. 2026-12-06 `HANDOFF.md`에서 옮겼다.

## 작업 방식

- 순서: scratchpad 재현 → 수정 → Debug CLI 확인(`zig build cli -p <scratchpad>/dbg`) → 회귀 테스트 → 문서 → 16단계 검증(약 9분) → 커밋.
- 검증: `src/tools/verify.sh [로그 디렉터리]`(`task verify`, 시간은 아래, 기본 로그 `zig-out/verify/`). 14단계는 `docs/api.json` 낡음,
  15단계는 REPL에 줄을 파이프로, 16단계는 스크립트 stdin 파이프 검사(옛 기록의 "14단계" ·
  "15단계" · "17단계 검증"은 그때의 단계 수. 17단계였던 `-Dmir=false` 트리 생성기 시험은 2026-12-20 트리와 함께 지움). MIR을 기본으로 켠 뒤 첫 실행(2026-12-18, 설정마다 다시
  컴파일)은 약 1시간 걸렸고 그중 Debug 시험이 약 30분이다. 그 시간의 거의 90%는 테스트 할당자가 할당마다 스택을 되감는 데 들었고,
  2026-12-21 기본 0프레임으로 바꿔 전체가 약 9분이 됐다(1단계 2분, 4단계 1분, 5단계 38초)(`project_test_alloc_stack_traces.md`).
  `run_in_background`로 돌리고 완료 알림 뒤 `rc=`를 확인하고 커밋한다(`tail`만 보지 않는다). 도는 동안 `src/`를 고치지 않는다
  (고쳤으면 죽이고 다시). 다른 작업을 이어 가려면 git worktree에서 돌리고 끝나면 `git worktree remove`.
  13 ~ 16단계는 ReleaseSafe CLI를 쓰고 끝에 Debug CLI를 다시 빌드한다. 전에는 ReleaseSafe가 남아 그 뒤의 누수 확인이
  ('unreleased refcount' 없음) 아무것도 보지 못했다(2026-12-04). 누수 확인 전 `stat -f %z zig-out/bin/cyber`가 약 20MB(Debug)인지 본다(ReleaseSafe는 약 5MB).
- 서브에이전트의 "통과" 보고는 `behavior_test.zig` 등록을 따로 본다(0.5.5 병합 뒤 json · time 테스트가 빠져 있었다).
- worktree 에이전트를 병렬로 띄울 때 Debug CLI 경로를 에이전트마다 다르게 준다(`<scratchpad>/dbg`를 같이 써서 내 빌드가 덮인 적 있음,
  2026-12-01). 에이전트에게는 공유 문서(`unreleased.md` · 결정 문서 · `docs.md`)를 고치지 말고 문단을 보고하게 하면 병합이 깨끗하다.
- 커밋은 의미 있는 diff면 묻지 않고 한다. push · 태그 · 릴리스는 사용자 지시 때만. `gh`는 `-R soomtong/cyber`.
- 사용자에게 보이는 변경은 같은 커밋에서 `unreleased.md`에, 언어 규칙이면 `docs/docs.md`에도. 설계 결정은 `docs/decisions/`,
  발견 이슈는 findings register에. 문서는 한국어, `**` 금지. 전체 `zig fmt` 금지(바꾼 줄만).
- 사용자 영향 변경은 tars-agent 프롬프트(`prompt/cyber-subset.md` · `.en.md`) · `docs/TODO.md`에도 반영한다. 그 저장소는 다른 세션이
  동시에 고칠 수 있으니 쓰기 전에 `git status`를 보고, 커밋은 지시 때만.
- core.cy 앞부분을 바꾸면 panic 테스트 trace 줄이 밀린다: `rg -ln 'core:[0-9]+' src/test`의 파일마다 Debug CLI 출력의 `core:줄:열`로
  바꾼다. `random.cy`의 줄이 밀리면 `modules/random_empty_range_panic.cy`도.

## 예제 작업 규칙

- 걸리는 곳을 우회하지 말고 언어 · std를 고친다. 언어 결정이 갈리면 권고를 붙여 AskUserQuestion으로 묻는다.
- 예제마다 매뉴얼(`docs/docs.md`)에 그 예제의 규칙 · 코드 패턴 · 이디엄을 해당 절에 짧은 예와 함께 더한다. 사용자가 매뉴얼로
  언어를 배우고 있어 예가 풍부하고 다양할수록 좋다(2026-12-03).
- 예제마다: `src/behavior_test.zig` 끝의 `compileCase("../examples/<이름>.cy")`, `examples/README.md` 한 줄, `unreleased.md` 절,
  tars-agent `docs/TODO.md`의 cyber 변경 항목(사용자 영향 변경만), 가능하면 Python 참조 구현과 대조.
- 예제 확인: `task test:behavior FILTER=<이름>.cy`가 `Compile.`의 그 예제도 컴파일한다(`FILTER=Compile.`은 전부). 통과한
  실행에도 붙는 `failed command:` 줄은 Zig 0.17.1 빌드 러너 버그다(rc=0이면 통과, `docs/build.md`).
- `cyber fmt <파일>`은 구조체 리터럴을 `name = 'x'`로 바꾸니 예제에 돌리지 않는다.
- `random`의 같은 시드 수열은 매뉴얼의 약속이다. `src/std/random.zig`의 알고리즘을 바꾸면 `src/test/modules/random.cy` 기준값이
  깨지고, 바꾼다면 릴리스 노트 호환성 절에 적는다.

## 릴리스

0. `gh run list --workflow 'Latest Build'`로 master가 녹색인지 본다. 빨간 채로 릴리스 커밋을 만들면 태그가 밀린다(0.5.11).
1. 버전 세 곳: `build.zig` · `build.zig.zon` · `install.sh`.
2. `unreleased.md` → `docs/releases/<v>.md`(요약 · 호환성 절을 새로 쓴다), `unreleased.md`는 머리말만 남긴다.
3. 17단계 검증 rc=0 → master push → 그 Latest Build가 끝난 뒤 annotated 태그 push(같이 올리면 `concurrency: latest`로 한쪽이 취소).
   로컬 verify는 wasm3 · wasi CLI 빌드 · msvc `-Dffi=false` · Linux 스레드를 덮지 않는다. 릴리스 커밋 전에 master를 push해 CI를
   한 바퀴 통과시키면 태그를 옮길 일이 준다(0.5.9).
4. 릴리스 run 확인(`gh run list`), `gh release edit <v> --notes-file docs/releases/<v>.md --latest`. Latest는 `gh release list`로 본다.
5. `install.sh <v>`를 scratchpad에 설치해 버전 문자열 · `cyber-lsp initialize` · 예제 하나 확인.
6. 노트에 태그 커밋 · 빌드 번호를 적어 커밋하고 `docs/decisions/project_fork_release_ci.md`에도 기록.
7. 새 문법 · 서버 기능이 든 릴리스면 cyber.nvim `lua/cyber/health.lua`의 `min_lsp_version`과 README `:checkhealth` 줄의 버전을
   올리고 `task test`.

- 재태깅 · macOS arm64 로컬 자산 업로드 · 러너 미배정 대응은 `project_fork_release_ci.md`.
- minor를 올릴 때(0.6.0 등)는 먼저 `<major>.<minor-1>` annotated 태그(예: `0.5`)를 마지막 이전 minor 릴리스 커밋에 찍어 push한다.
  CI 빌드 번호가 그 태그에서 센다(없으면 Setup 실패).

## 테스트 요령

- 클라우드 세션 컨테이너에는 Zig와 wasmtime이 없다. `pip install ziglang==0.17.1 wasmtime` 뒤 `ziglang` 패키지 안의 `zig`를 PATH에
  건다. Zig의 `git+https` 패키지 받기는 프록시에서 실패한다(`unable to discover remote git server capabilities`): `build.zig.zon`의
  두 패키지(translate-c, 그 안의 arocc)를 codeberg의 `/archive/<커밋>.tar.gz`로 받아 `zig-pkg/<zon의 hash 이름>/`에 푼다.
  `wasmtime run --dir=.::/ x.wasm`과 같은 일을 하는 Python `wasmtime`(`WasiConfig` · `preopen_dir`) 스크립트를 PATH에 두면
  `verify.sh` 9 ~ 12단계가 돈다.
- behavior 테스트는 `src/behavior_test.zig`에 `run.case`로 등록해야 돈다. 파일 끝에 `--cytest: pass` 꼬리. 새 파일을 만들기 전에
  같은 이름이 있는지 본다(덮어쓴 적 있음). 러너에 파일 필터가 없어 파일 하나는 Debug CLI로 돌린다(끝에 누수도 보고).
- `docs/agent-guide.md`의 "Write this, not that"과 "Errors whose message does not say the fix" 목록이 '...'로 인용한 오류는
  `src/test/agent_guide/`의 케이스와 cli 테스트 `doc: every error that the guide quotes has a case.`가 맞춰 본다. 문구를 바꾸면 케이스의
  기대 출력도 바꾸고, 인용을 더하면 케이스를 만들어 `run.case`로 등록한다. 인용의 `...` 뒤는 비교하지 않는다(앞부분 일치).
- `docs/agent-guide.md`나 `docs/agent-skill.md`를 고치면 빌드한 뒤 `zig-out/bin/cyber doc --skill --source > skills/cyber-lang/SKILL.md`로
  저장소 사본을 다시 만든다(cli 테스트 `doc: skills/cyber-lang/SKILL.md is the SKILL.md of the source.`가 어긋남을 잡는다). 안내에 `##`
  절을 더하면 `src/doc_cli.zig`의 `skill_sections`나 `skill_refs` 중 한 곳에 넣는다.
- `docs/agent-recipes.md`의 `~~~cy` 블록은 cli 테스트 `doc: every recipe runs.`가 실행한다. 레시피는 필요한 파일을 임시 디렉터리에
  만들고 `use test`로 결과를 확인해 혼자 돈다. 네트워크가 필요한 일은 함수 선언만 둔다. wasm32-wasi에서는 `os.cmd(` · `spawn ` ·
  `os.make_temp_dir(`가 든 블록을 건너뛴다.
- 안내의 "Methods that exist" 목록은 cli 테스트 `doc: every method that the guide lists compiles.`가 호출마다 작은 프로그램으로
  컴파일해 본다(실행하지 않음). 변수 `s` · `xs` · `m` 등은 테스트의 `method_preludes`에 있고, `xs`는 int 목록과 str 목록 둘로 해 본다.
  `` `A` is `B` ``처럼 ` is ` · ` are ` 앞의 span은 쓰지 말라는 코드로 보고 건너뛴다. 새 변수 이름을 쓰면 prelude에 더한다.
- "Modules" 절은 `doc: the guide names every module, ...`가 `docs/api.json`의 모듈이 모두 나오는지, 목록 머리의 이름이 `use name`으로
  컴파일되는지 본다. 모듈마다 `- `name`: ...`로 시작하는 항목이 있어야 한다. 새 표준 모듈을 더하면 안내에 한 줄을 쓴다.
  메서드 목록에서 `` `code` is a compile error ``라고 쓴 span은 컴파일이 실패해야 한다.
- `core.cy`를 고쳐 줄이 밀리면 기대 출력의 `--core:N:` 위치가 깨진다. 커밋 전에 `python3 src/tools/remap_core_lines.py`를
  한 번 돌린다(HEAD의 core와 diff해 옮김, 두 번 돌리면 두 번 밀린다).
- 오류 테스트(`--cytest: error`): 기대 출력은 Debug CLI 출력에서 경로를 `@MainPath()`로 바꿔 만들고, 마지막 `--` 줄 뒤 줄바꿈
  없이 끝낸다(`perl -pi -e 'chomp if eof'`). 문구만 뽑기는 `rg -A4 "^(Compile|Parse)Error"`.
- lib 테스트 하나: `zig build lib-test -Dtest-filter="lib_test.await"`(필터는 하나만). 로그 끝 `failed command:`는 오류 테스트
  stderr 탓이니 종료 코드로 판정한다. sema를 건드리면 lib 테스트도 돌린다(`cy` 모듈 · `deny_raw_ptrs` 경로가 다르다).
- `spawn`을 쓰는 behavior 테스트는 wasm에서 뺀다(`if (!is_wasm)`). wasm behavior 테스트의 필터는 빌드 때 `-Dtest-filter`.
- ReleaseSafe는 해제된 메모리를 `0xaa`로 채운다. Debug · Fast만 통과한 것은 통과가 아니다. 누수는 테스트 실패다
  (`project_test_leak_checks.md`).
- 테스트 누수 보고에는 블록 주소 · 크기만 나온다. 할당 위치 스택은 `CYBER_TEST_STACK_FRAMES=7 task test FILTER=<경로>`처럼
  켜고 그 테스트만 다시 돌린다(모든 테스트 러너 · 케이스별 VM 할당자 공통, 다시 빌드할 필요 없음). 전체 실행에 켜면 Debug가
  수십 배 느려진다. lib · cli · lsp 테스트는 Zig 기본 러너 대신 `src/unit_test_runner.zig`를 쓴다.
- 끝나지 않는 테스트는 결함일 수 있다. 탐침은 백그라운드로 띄우고 몇 초 뒤 `pgrep`으로 판정한다(포그라운드 `sleep`은 막혀 있다).
- 취소 탐침은 정상 경로의 `@deinit` 횟수와 비교한다(목록 리터럴은 임시 복사본을 만들고 버린다).
- 차분 시험(해당 std를 고치면 다시 돌리고 `0 differ`여야 한다):
  - regex: `python3 src/tools/regex_fuzz_gen.py <seed> 5000 <out.json>` 뒤 `cyber src/tools/regex_fuzz_run.cy <out.json>`.
    fixture는 `src/test/assets/regex-spec/README.md`(`convert.py`), Unicode 표는
    `cyber src/tools/gen_regex_unicode.cy <ucd 폴더> src/std/regex_unicode.zig`.
  - peg(`lua`에 `lpeg` · `re` 필요): `peg_fuzz_gen.py <seed> 4000` · `peg_fuzz_run.cy`. `rejected only here`는 LPeg가 보지 않는
    닿지 않는 규칙 · 대안의 검사.
  - time: `time_fuzz_gen.py <seed> 15000` · `time_fuzz_run.cy`, 시간대는 `time_zone_fuzz_gen.py <seed> 12000` ·
    `time_zone_fuzz_run.cy`(시스템 zoneinfo). TZif fixture는 `src/test/assets/time-zone/README.md`. TOON fixture는
    `src/test/assets/toon-spec/README.md`.
- 실패한 `t.eq`를 한 번에 다 보려면 `t.eq(`를 줄 번호를 받는 지역 함수로 바꾼 사본을 돌린다.
- `.cy`를 넓게 고치는 규칙 변경은 변경 전 CLI(worktree에서 `zig build cli -p <dir>`)와 새 CLI로 저장소의 `.cy`를 모두 돌려 첫 오류
  줄 · 종료 코드가 달라진 파일만 본다(behavior 러너는 샤드마다 첫 실패에서 멈춘다).
- 세션 탐침은 `cy.VM`으로 입력 목록을 한 세션에 eval하는 스크립트가 빠르다. LSP 탐침은 scratchpad의 JSON-RPC 클라이언트
  (Python, `Content-Length` 프레이밍)로 서버에 직접 보낸다.
- 벤치는 다른 프로세스가 CPU를 쓰는지 먼저 본다(tars-linux `services_test`, 종료 금지). 테스트와 동시에 돌리지 않는다.
- 도구: zsh는 `$files`를 단어로 나누지 않는다(`rg -l0 ... | xargs -0`). `cat >> /dev/null`을 섞으면 stdin을 기다려 멈춘다.
  macOS `head -n -3`은 없다(`sed '$d'`).

## 교차 시험 · 측정 요령

- 교차 테스트 바이너리: `zig build build-test -Dtarget=... -Dcpu=baseline [-Doptimize=ReleaseSafe] -p <dir>`로 테스트 바이너리
  넷(behavior · lib · cli · trace)을 만들어 저장소 루트에서 직접 실행한다. Linux docker는 저장소를 같은 절대 경로로 마운트하고
  (경로가 박힌 기대 출력), `zig cc -target aarch64-linux-gnu -shared`로 만든 `test_lib.so`를 `src/test/ffi/test_lib.so`
  위에 읽기 전용으로 마운트한다(저장소의 것은 x86-64). Windows는 `git ls-files src examples README.md docs`를 tar로 보낸다.
  tar는 `COPYFILE_DISABLE=1`로 만든다. 빼면 macOS가 `._file.txt`를 끼워 넣어 `modules/os.cy`의 디렉터리 항목 수가 틀린다.
- 측정 요령: 태그 worktree를 scratchpad에 만들고 `zig build cli -Doptimize=ReleaseSafe -p <dir>`, `hyperfine -N`. 프로파일은
  `-Dstrip=false` 빌드를 `xctrace record --template 'Time Profiler' --all-processes` 중에 500번 돌리고 time-profile 표를
  집계한다(1 ms 샘플 = 실행당 ms). `src/tools/profile/record.sh <bin> <out-dir> [runs] [-- args]`가 기록 · 내보내기 · 집계
  (`aggregate.py`)를 하고, 내보낸 표는 `children.py`(함수 아래 callee별), `leaf.py`(잎 함수), `callers.py`(잎의 호출자,
  `--skip-alloc`)로 나눠 본다.
- 로컬 VM(VMPal이 있는 메인 PC만): `task vm:test OS=ubuntu|fedora|windows [FILTER=...] -- [debug safe fast build]`가 골든 VM의
  복제본에 작업 트리를 넣고 CI 단계를 돌린다(`src/tools/vm-test.sh`, 로그 `zig-out/vm/<os>/`). 처음 한 번 `task vm:setup OS=...`,
  캐시가 낡으면 `task vm:refresh OS=...`. 원격 CI를 대신하지 않는다: x86-64 Linux · Intel macOS · MSVC는 원격에서만 돈다
  (`docs/decisions/project_local_vm_test.md`).
- Windows: `es@192.168.219.111`, 키 `~/.ssh/id_ed25519_godot`. 늘 켜져 있지 않으니 필요하면 사용자에게 켜 달라고 한다.
  2026-12-23부터 zig 0.17.1과 clone(`~/Repository/cyber`)이 있어 `zig build test -Dtarget=x86_64-windows-gnu -Dcpu=baseline`을 직접
  돌린다(Debug 약 6분). 두 모드를 동시에 돌리면 `fiber_sleep.cy`가 부하로 실패할 수 있다. 아래는 교차 빌드로 할 때다.
  scratchpad의 `wintest.sh`가 교차 빌드 · 전송 · 파일별 `timeout 120` 실행을 한다(zsh에서는 파일 목록을 `${=T}`로).
  scratchpad가 지워졌으면 다시 만든다: `zig build cli -Dtarget=x86_64-windows-gnu -Dcpu=baseline -Doptimize=ReleaseSafe -p <dir>`,
  `bin`과 `src/test` · `examples`를 tar로 보내 `~/cytest`에서 `./bin/cyber.exe`.
- Linux: `zig build cli -Dtarget=aarch64-linux-gnu -Dcpu=baseline -Doptimize=ReleaseSafe -p <dir>` 뒤
  `docker run --rm [--cpuset-cpus=0] -v <dir>:/cy -v $PWD:/src -w /src debian:trixie-slim` 안에서 `timeout`으로.
- core.cy를 고치면 panic 테스트의 `core:N`이 밀린다. HEAD core.cy와 difflib 줄 대응으로 고치는 스크립트를 쓰면 빠르다(같은
  줄이 여러 번 나오면 가까운 줄 찾기는 틀린다).
- `net`은 builtin 모듈이 아니라 `@` 내장을 못 부른다(`markBuiltinModule`은 `src/builtins`·`src/std/*.zig` 바인드 모듈만).

## 구현 함정

- wasm32: 값 칸은 8바이트, 포인터는 4바이트. 칸의 위 32비트는 쓰레기라 포인터로 쓸 때는 아래 절반만(F-140 · F-143). 비교 ·
  0 검사도 같다: `cmp` · `is_zero`는 64비트를 보므로 좁은 값은 먼저 `zext`(N-99, `pushCmp` · `push_is_zero`). 구조체는
  4바이트 필드 둘을 한 칸에 담아 칸을 통째로 쓰면 옆 필드가 지워진다(F-156, `PtrSlot.ptr_hi`). native에서 스택 이동은
  `alloc.resize`가 제자리로 끝나 안 일어날 때가 많아 wasm 단계가 더 잘 잡는다. `@intFromPtr`는 `usize`라 `u64`에 넣을 때
  `@as(u64, ...)`. 스크립트 하나를 wasm에서: `zig build cli -Dtarget=wasm32-wasi -Doptimize=ReleaseSafe -p <dir>` 뒤 스크립트가
  있는 곳에서 `wasmtime run --dir=.::/ --dir=<repo>/zig-out/bin::/zig-out/bin <dir>/bin/cyber.wasm x.cy`.
- core `.cy`에서 포인터를 정수 주소로 바꿀 때는 `@unsafeCast(int, p)`. `@bitCast(int, p)`는 wasm32에서 'Expected a value
  of the same size as the target type: the value has 4 bytes, the target 8.' 컴파일 오류다(native 시험은 통과해 verify 9단계에서야 드러남). 주소 계산의 `+ 8`처럼
  `int` 필드 뒤 오프셋은 wasm에서도 8이다.
- `Heap` · `Pool` 등 C 미러 구조체(`vm.h`)가 있는 타입에 필드를 더하면 오프셋 검사에 걸린다. 끝(`c` 뒤)에 두거나 전역으로 뺀다.
  VM 필드를 더하면 `ZVM padding` 빌드 실패(`VM.data`를 쓴다).
- opcode 추가: `vm.h` enum과 `vm.c` `JENTRY` 표 같은 위치, `bytecode.zig`의 enum · 길이 · 덤프 · opcode 수 테스트.
- 새 AST 노드: `ast.zig`의 enum · 타입 맵 · `src` · `pos` · `end` 다섯 곳 + 노드 수 테스트 + `cy.cy` 미러 + tree-sitter 코퍼스.
  tree-sitter 문법을 고치면 cyber.nvim에 sync(`project_tree_sitter.md`).
- IR 지역 id는 선언 문장 순서와 같아야 한다(`Expected next IR local to be N, got M.`). 람다 인자는 `pushProc`이 먼저.
- 템플릿 타입의 메서드는 쓰지 않아도 인스턴스마다 본문이 검사되는 경우가 있다(core 타입). 원소 타입에 따라 안 되는 메서드는
  `#[cond=...]`로 막는다. 호출 자리마다 달라지는 검사는 core의 `meta.error`가 아니라 sema 호출 경로에 둔다.
- 제네릭 함수 안 `#switch type.info(T)`에서 `return` 뒤의 `meta.error`는 늘 평가되어 오류다. `#else` 갈래에 두거나 판정을 비공개
  함수로 뺀다. 그 안의 `info.child == Display` 같은 비교는 `#if`로 쓴다.
- 정수 오버로드를 `float` 판 옆에 더하면 정수 인자가 암시적 변환으로 `float` 판에 먼저 맞는다. 제네릭 하나(`fn abs(x %T) -> T`)로.
- `+=` 경로에서 받는 쪽을 `semaExpr`로 읽으면 복사본에 append한다(이중 해제). `semaExprSkipSym`을 쓴다.
- `xs.append(xs.span())` · `self.sets.append(self.ops.span())`은 빌림 오류다(안전). 지역 사본(`ops := self.ops`)으로 우회한다.
- enum `with` 파싱에서 `parseImplDecls` 뒤에 줄을 한 번 더 소비하지 않는다. payload 없는 enum의 `with NoCopy`는 선언에서 막는다.
- 검사를 엄격히 하는 수정은 core.cy · std의 숨은 불일치를 드러낸다. 전체 테스트로 확인한다.
- core.cy는 `zig-out/bin/src/`에서 읽힌다. 고친 뒤 `zig build cli`를 다시 한다.
- `@ptr_init` 같은 `@` 함수는 builtin 모듈(`markBuiltinModule`, std `json` · `toon` 포함)만 쓴다. 구조체를 필드별로 만들 때는
  `var res T = undef` + `@ptr_init(*meta.access(res, name), v)`, `#for`로 펼친 본문은 `begin:` 블록으로 감싸 지역 이름이 겹치지 않게.
- 네이티브 함수가 `str` 인자를 받으면 `defer t.heap.destructStr(&s)`로 놓는다(안 하면 원본 버퍼가 샌다).
- `src/parser.zig`에서 지역 이름 `t`는 모듈 수준 `t`를 가려 컴파일 오류다(`tok` · `ty`).
- 무시된 신호(`SIG_IGN`)와 신호 mask는 exec를 넘어 자식에게 간다. Darwin의 `sigprocmask`는 프로세스 전체에 적용된다. 스레드 하나는
  `pthread_sigmask`, 파이프 하나는 `F_SETNOSIGPIPE`. 무시된 `SIGPIPE` 재현은 `sh -c 'trap "" PIPE; exec zig-out/bin/cyber x.cy'`.
- 옛 문서의 `sema.semaOwn` 같은 이름은 분할 전 것이다. `rg -n "fn semaOwn" src`로 찾는다(`project_sema_split.md`).
- 언어 메모: `Slice`의 `append` 등은 제자리, 새 목록은 `appended` · `+`. 값을 바꾸는 메서드는 `fn (&&T)`, 출력 매개변수는 `out &&T`
  (호출은 `&&x`), `^T`로 `&&` 메서드를 부를 때는 `r.*.m()`. `&T`로는 관리형이 아닌 필드만 쓴다. 비트 OR은 `||`, AND는 `&&`. 전역은
  `global g int = 5`. `var x = 0`은 문법 오류(`x := 0`). `os.parseArgs`는 `-name=value`만. `Map`의 개수는 `size()`.
  `out.* += fut.await()`는 await 전에 `out.*`를 읽는다. `!else`는 붙여 쓸 때만. `[]T` 복사는 크기가 바뀌기 전까지 원소를 공유한다(Go 꼴).

## 알려진 한계

원문 목록(템플릿 · 이동 · 컴파일 타임 · `time` 세부 등)은 보관 파일의 "알려진 한계" 절, 대부분 해당 결정 문서에도 있다.

- 이동: `and` · `or`의 오른쪽, `?else` · `!else`의 기본값 · 블록, `while` 조건식, 하위 블록의 `move` · `meta.consume`은 바깥 변수를
  옮기지 못한다. `g := f(move g)`는 '`g` is no longer alive in this scope.'(`t := f(move g)` 뒤 `g := move t`). `project_last_use.md`.
- 최상위 `#x := ...`는 뒤의 최상위 실행문에서 못 쓴다. 보간 안의 보간 없음. 변수에 담은 `FnTuple`로는 빌림을 못 넘긴다.
- std: `regex` · `peg` · `time`의 받지 않는 문법 · 기능은 각 결정 문서. 시간대 DB를 내장하지 않아 Windows · wasm에서
  `time.zone(name)` · `time.local()`은 `error.NotFound`. `json`은 17자리 넘는 소수를 근사(`exact`면 원문).
- 실행으로 확인하지 못한 경로: Windows `FallbackReadLine`, `os.cmd`(교차 컴파일만), Windows OS 오류 이름 매핑.
