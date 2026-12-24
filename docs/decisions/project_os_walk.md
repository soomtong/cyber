# `os.Dir.walk`: 깊이 우선 Walker (2026-12-03)

상태: 구현됨, 사용자 결정(2026-12-03, "Walker 반복자"). 전에는 `fn (&Dir) walk() -> DirIterator`가 `panic('TODO')`였다.

## 계기

역색인 예제(`examples/inverted_index.cy`)는 디렉터리를 통째로 색인한다. 하위 디렉터리까지 도는 길이 `walk`뿐이었는데
구현이 비어 있었다.

## 비교

- Zig `std.fs.Dir.walk`: 할당자를 받아 `Walker`를 만들고 `next()`로 `{basename, path, kind, dir}`를 낸다. 깊이 우선이고
  디렉터리를 먼저 낸다. 심볼릭 링크는 따라가지 않는다. 하위 디렉터리를 열다 오류가 나면 그 항목에서 오류를 돌려주고 다음
  호출은 계속된다. `deinit`이 열린 디렉터리를 닫는다.
- Python `os.walk`: `(dirpath, dirnames, filenames)`를 디렉터리 단위로 낸다. top-down이 기본이고 `dirnames`를 고쳐
  가지치기한다. 링크는 기본으로 따라가지 않는다(`followlinks`). 오류는 기본으로 무시하고 `onerror`로 받는다.
- Go `filepath.WalkDir`: 콜백 `fn(path, DirEntry, err)`를 받아 이름순으로 돈다. `SkipDir` · `SkipAll`로 가지치기한다.
  링크는 따라가지 않는다.
- Rust `walkdir` crate: `Result<DirEntry>`를 내는 반복자다. 빌더에 `min_depth` · `max_depth` · `follow_links` ·
  `sort_by` · `contents_first`가 있고, `skip_current_dir()` · `filter_entry`와 열린 fd 수 제한(`max_open`)도 있다.

## 결정

1. `fn (&Dir) walk() -> Walker`, `fn (&&Walker) next() -> Error!?WalkEntry`로 한다. 쓰는 꼴은 `w := dir.walk()` 뒤
   `while w.next()! |e|:`다. Zig를 따랐고, 할당자 인자가 없다.
2. `WalkEntry`의 필드는 `path`(walk 루트 기준, OS 구분자 `/` · Windows `\`), `name`, `kind`다.
3. 깊이 우선으로 돌고 디렉터리를 먼저 낸다. 한 디렉터리 안의 순서는 OS가 주는 대로다(정렬하지 않는다, Zig · walkdir
   기본과 같다). 정렬은 쓰는 쪽이 한다.
4. 심볼릭 링크는 `.sym_link`로 내고 따라가지 않는다. Windows는 reparse point(링크 · junction)를 디렉터리보다 먼저 보아
   `.sym_link`로 낸다(`Dir.iterator()`의 `kind`도 바뀐다, Zig와 같은 순서).
5. Walker는 루트를 따로 연다(unix `openat(fd, ".")`, Windows는 경로). 그래서 `&Dir`를 빌리지 않고, 원래 `dir`를 닫아도
   계속된다. 닫힌 `Dir`의 walk는 첫 `next()`가 `error.InvalidArgument`다. 닫힌 fd 번호가 다른 파일에 다시 쓰였을 수 있기
   때문이다.
6. `Walker`는 `NoCopy`이고 열린 디렉터리 스택을 쥔다. 다 읽은 디렉터리는 그때 닫히고, 나머지는 Walker가 해제될 때
   닫힌다.
7. 오류가 나도 다음 호출은 이어진다.
   - 디렉터리를 읽다 나면 그 디렉터리를 닫고 오류를 낸다. 다음 호출은 부모의 나머지로 간다.
   - 하위 디렉터리를 열다 나면 그 항목을 내지 않고 오류를 낸다. 다음 호출은 그 뒤 항목부터다.
8. 정렬, 깊이 제한, 가지치기(`skip_dir`), 링크 따라가기는 하지 않았다. 필요하면 walkdir식 옵션이나 `Walker.skip_dir()`을
   둔다.

## 구현

- `src/std/os.cy`: `Walker` · `WalkFrame` · `WalkEntry` · `open_walk_root` · `open_dir_at`. `iterator()` 본문을
  `new_dir_iterator()`로 뺐다.
- `src/std/libc.cy`의 `openat`, `src/std/os.windows.cy`의 `fileKindFromAttributes`.
- 테스트 `src/test/modules/os.cy`(자산 `src/test/assets/walk/`): 경로 중복, 부모 먼저, 일찍 멈춤, 닫은 뒤 계속, 닫힌 dir
  오류.
- fd 누수 탐침: `ulimit -n 256`에서 일찍 멈춘 walk 5,000회와 끝까지 돈 walk 2,000회.

## 한계

- Windows는 실행하지 못했다(경로로 하위 디렉터리 열기, reparse 순서).
- Windows `DirIteratorImpl`은 끝까지 돌아야 `FindClose`를 부른다. walk를 중간에 멈추면 find 핸들이 샌다(전부터 있던
  문제다. 그 타입은 복사된다).
- Linux의 `DT_UNKNOWN` 항목(일부 파일시스템)은 `.unknown`이라 내려가지 않는다(Zig와 같다).
- 하위 디렉터리를 열 때 `O_NOFOLLOW`를 쓰지 않아, 읽은 뒤 열기 전에 링크로 바뀌는 경쟁이 남는다.
- 전부터 있던 문제: `libc.cy`의 linux `O_DIRECTORY`(0x10000)는 x86_64 값이고 aarch64 linux는 0x4000이다.
