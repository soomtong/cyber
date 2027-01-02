# `archive`: tar · tar.gz · zip 묶기와 풀기

2027-01-02. 계획 `docs/specs/2026-12-31-std-node-bun-plan.md` 4.2. 사용자 결정: std에 내장.

## 비교

| | 읽기 | 쓰기 | 한 번에 풀기 · 묶기 | 풀 때의 안전 |
| --- | --- | --- | --- | --- |
| Python | `tarfile.open` 반복 · `extractfile`, `zipfile.ZipFile.read` | `TarFile.add`(재귀) · `addfile`, `ZipFile.write` · `writestr` | `extractall`, `shutil.make_archive` · `unpack_archive` | 3.14부터 `filter='data'`가 기본: 절대 경로 · `..` · 바깥 링크 · 장치 파일 거절, setuid 제거 |
| Go | `archive/tar.Reader.Next`(흐름), `archive/zip.Reader`(중앙 목록) | `tar.Writer` · `zip.Writer` | 없음(직접 짠다) | 없음. 1.20부터 zip의 위험한 이름을 `ErrInsecurePath`로 알림 |
| Rust | `tar::Archive::entries`, `zip::ZipArchive::by_index` | `tar::Builder::append_dir_all`, `ZipWriter` | `Archive::unpack`, `ZipArchive::extract` | `unpack`은 `..` · 절대 경로를 막고 바깥으로 나가는 링크 뒤 쓰기를 막는다 |
| Node | 코어에 없음(`tar`, `yauzl`) | `tar.c`, `archiver` | `tar.x` | `tar`가 경로 정리 · 링크 검사 |
| Bun | `Bun.Archive`(기억 기준, tar · tar.gz) | 객체 `{이름: 내용}`으로 만든다 | `extract(dir)` | 문서상 경로 정리 |
| Zig | `std.tar.Iterator`(흐름), `std.zip.Iterator` | `std.tar.Writer` | `std.tar.extract`, `std.zip.extract` | 진단에 모으는 정도 |

공통점: 읽기는 "다음 항목 → 그 내용" 흐름이고, 묶기는 경로를 재귀로 더하는 것과 메모리의 내용을 이름으로 더하는 것 둘
다 있다. 풀기의 안전은 Python `data` 필터가 가장 분명한 기준이다.

## 결정

1. 입구 넷: `archive.extract(src, dest[, opts])`, `archive.create(dest, paths[, opts])`, `archive.open(src)` →
   `Reader`(항목 반복, 지금 항목의 내용 읽기), `archive.writer(dest[, opts])` → `Writer`(`add_path` · `add_bytes` ·
   `add_dir` · `finish`). `list(src)`는 `open`을 도는 편의 함수.
2. 형식: 읽기는 tar(ustar, GNU 긴 이름, pax) · tar.gz · tar.zst · tar.xz · zip(stored · deflate). 쓰기는 tar · tar.gz ·
   zip(deflate). 읽을 때 형식은 내용의 머리로 정하고, 쓸 때는 `opts.format` 또는 `dest`의 확장자(`.tar`, `.tar.gz`,
   `.tgz`, `.zip`)로 정한다. zstd · xz 쓰기는 `compress`가 못 해서 뺀다. zip64(4 GiB 넘는 항목 · 묶음)는
   `error.TooBig`으로 시작한다.
3. 구현을 둘로 나눈다. Zig(`archive.zig`)는 형식만 맡는다: 파일을 흐름으로 읽고 쓰며 압축층을 겹친다(메모리는
   항목 하나의 조각만큼). Cyber(`archive.cy`)는 정책과 파일 시스템을 맡는다: 이름 검사, 링크 규칙, 한도,
   디렉터리 만들기와 쓰기. 정책은 리뷰하기 쉬운 곳에 두고, 바이트 처리는 빠른 곳에 둔다.
4. 풀기 안전(Python `data` 필터를 기준으로 더 좁게):
   - 이름: 빈 이름, 절대 경로, 드라이브(`C:`), `\`, NUL, `..` 구성 요소는 `error.UnsafePath`. 앞의 `./`는 떼어낸다.
   - 풀기는 링크를 따라가지 않는다. 항목의 부모 중 이미 있는 것이 링크면 `error.UnsafePath`. 마지막 구성 요소가
     링크면 지우고 새로 만든다(GNU tar처럼).
   - 심볼릭 링크는 `links: .inside`(기본)일 때 만든다. 대상이 절대 경로거나, 링크의 디렉터리에서 풀어 `dest` 밖이면
     `error.UnsafePath`. `.skip`은 링크를 건너뛴다. Windows는 늘 건너뛴다(권한 문제).
   - 하드 링크는 앞서 푼 보통 파일일 때만, 내용을 복사해 만든다. 장치 · FIFO 항목은 건너뛴다.
   - 권한은 하위 9비트만, setuid · setgid · sticky는 버리고 소유자 읽기 · 쓰기를 더한다. 소유자(uid · gid)는
     쓰지 않는다.
   - 한도: `max_size`(풀린 크기 합, 기본 4 GiB)와 `max_entries`(기본 100000). 넘으면 `error.TooBig`, 압축 폭탄
     대비다. zip은 중앙 목록의 크기를 믿지 않고 실제로 풀린 바이트를 센다.
   - 같은 이름이 다시 나오면 뒤의 것이 이긴다(tar의 덧붙이기 관례).
5. 묶기:
   - `paths`의 디렉터리는 재귀로 더하고, 이름은 준 경로 그대로(앞의 `/`와 `./`는 뗀다). `..`를 담은 경로는
     `error.InvalidArgument`: 풀 때 막힐 묶음을 만들지 않는다.
   - `opts.base`가 있으면 그 디렉터리에서 찾고 이름은 그 아래 경로가 된다.
   - 링크는 링크로 담는다(tar). zip은 대상 파일을 담는다.
   - 순서는 이름순이라 같은 입력에서 같은 묶음이 나온다. mtime은 파일의 것, `opts.mtime`으로 고정할 수 있다
     (재현 가능한 빌드).
6. `Reader.read()`는 지금 항목의 내용 전체(1 GiB까지), `read_part()`는 최대 1 MiB 조각. 큰 파일을 메모리에
   올리지 않고 옮기기 위한 것이다.
7. 오류: `os.Error`에 `ArchiveError{InvalidArchive, UnsafePath, TooBig}`를 더한 `archive.Error`(`Unsupported`는
   `os.Error` 것). CRC가 틀린 zip 항목은 `InvalidArchive`. 암호화 · 미지원 압축 zip 항목은 `next`가 아니라 `read` ·
   `extract`에서 `Unsupported`라 `list`는 된다.
8. 예제: 백업 스크립트(날짜 붙은 `.tar.gz`, 오래된 것 지우기), 배포 묶음(`add_bytes`로 `VERSION` 넣기).
9. Fable 리뷰 반영(2027-01-02):
   - 크기 필드(base-256, pax `size`)는 2^62까지만 받는다. 넘으면 `InvalidArchive`(덧셈 overflow panic 방지).
     `extract`의 합산은 `e.size > max_size - total`로 비교한다.
   - xz는 블록을 통째로 풀므로 메모리 상한을 1 GiB로 고정(`max_size`와 분리). `xz -T0`처럼 블록을 나눠 쓴 파일은 크기와
     상관없이 읽힌다. `list`도 항목 100000개 한도.
   - zip 쓰기는 65534개까지(65535는 zip64 표시값이라 읽는 쪽이 `Unsupported`로 본다).
   - zip 묶기는 대상 없는 링크를 건너뛴다. 옛 tar의 `/`로 끝나는 파일 이름은 디렉터리. 자기 자신을 가리키는 하드
     링크는 건너뛰고, 하드 링크 원본은 복사 직전에 보통 파일인지 다시 본다(대소문자 무시 파일 시스템).
   - `add_*`가 항목을 쓰다 실패하면 `Writer`는 그 오류를 계속 돌려준다(깨진 묶음을 `finish`하지 않게). 파일을 열기 전
     실패는 묶음이 멀쩡하므로 이어 쓸 수 있다. `finish`는 파일을 닫는다.
   - Windows에서는 `:` · 예약 이름(`CON`, `NUL`, `COM1` 등) · `<>"|?*` · 끝의 `.`과 공백을 담은 이름 부분도 `UnsafePath`.
   - 보안 리뷰: zip 중앙 목록의 이름 · extra 길이를 `usize`로 넓혀 더한다(65535바이트 이름에서 `u16` overflow
     panic). pax `path` · `linkpath`는 64 KiB까지. `list`는 이름 · 링크 대상 합 64 MiB까지.
   - 남김: zip DOS 시각은 UTC로 쓰고 읽는다(재현 가능한 묶음, `UT` 확장 필드를 함께 씀). 잘못된 UTF-8 이름은 그대로 둔다.
