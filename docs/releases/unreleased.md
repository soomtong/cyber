# 0.5.8 이후 변경 (미릴리스)

0.5.8(2026-12-04) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## 파일 다루기(karan Files 범주)

karan Files 범주의 예제 초안이 드러낸 `os`의 빈 곳. 결정 `docs/decisions/project_os_files.md`.

- 더함: `os.rename(src, dst)`. 파일이나 디렉터리의 이름을 바꾸거나 옮기고, `dst`의 파일을 바꿔 넣는다. 파일시스템을
  건너면 `error.CrossesDevices`.
- 고침: `os.copy_file`이 Linux에서 'copy_file not supported on this platform'으로 panic했다. 이제 macOS · Windows 밖에서는
  읽고 쓰기로 복사한다. 내용만 복사하고 권한 · 시각은 복사하지 않는다(문서에 적음).
- 고침(Fable 리뷰가 찾음, 예전부터 있던 것): `os.copy_file(p, p)`(같은 파일을 가리키는 두 경로, 링크 포함)가 원본을 비우고
  성공했다. 이제 `error.InvalidArgument`이고 파일은 그대로다. 디렉터리를 복사하면 빈 파일을 만들거나 대상을 비웠는데, 이제
  대상을 건드리기 전에 `error.IsADirectory`다(Windows 밖).
- 고침: `File.write_all`이 쓰기마다 남은 바이트를 새 목록에 한 바이트씩 옮겼다. 이제 그대로 쓰고, `error.Interrupted`는
  다시 쓴다.
- 고침(F-258): aarch64 · arm Linux에서 `os.open_dir` · `Dir.walk`가 `O_DIRECTORY` 대신 `O_DIRECT`(x86_64 값)로 열었다. 이제
  아키텍처로 갈린다. arm64 Linux 컨테이너에서 `modules/os.cy`로 확인했다.
