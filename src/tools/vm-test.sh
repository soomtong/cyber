#!/bin/sh
# Run the CI's tests of another OS in a local VMPal VM (https://vmpal.com/docs/command-line).
# A golden VM per OS holds Zig and a warm build cache and stays shut down. Each test run clones it (this is instant,
# as the clone shares its disk), copies the working tree in, runs the stages one by one, and deletes the clone.
# Only the Mac that has VMPal uses this. It does not replace the remote CI: Intel macOS, the MSVC library, wasm and
# x86-64 Linux run there (docs/decisions/project_local_vm_test.md).
#
# usage: vm-test.sh <command> [<os>] [<stage>...]
#   list                   the OS keys, their VM, target and default stages, and whether the golden VM exists
#   setup <os>             create the golden VM if missing, install Zig, warm its build cache, shut it down
#   refresh <os>           warm the golden VM's build cache again with the working tree, then shut it down
#   test <os> [<stage>...] run stages in a fresh clone (default: the stages of that OS, see `list`)
#   shell <os>             start the golden VM and open a shell in it (Linux), or show its window (Windows)
#   stop <os>              shut the golden VM down
# Stages: debug, safe, fast (`zig build test` in Debug, ReleaseSafe, ReleaseFast), build (ReleaseSafe CLI and
# library). The log of a stage is zig-out/vm/<os>/<stage>.log, and each stage prints "<stage> rc=N".
# Environment: FILTER (as `task test FILTER=`), VM_CPUS, VM_MEMORY (GB) for the clone, VM_KEEP=1 to keep the clone.
# Do not edit the working tree while it is copied. After that, the run uses the copy.

root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root" || exit 1

ZIG_VERSION=0.17.1
SRC_DIR=cyber          # in the VM, relative to the account's home
TAR_NAME=cyber-src.tar # likewise
# Windows: the tests run `sh` (os.cmd), which the CI's windows-2022 has from Git for Windows. The VM gets it from
# PortableGit, a self-extracting 7-Zip archive that asks nothing during the installation. GIT_SHA is the sha256 digest
# of the GitHub release asset.
GIT_VERSION=2.56.1.2
GIT_NAME=PortableGit-$GIT_VERSION-64-bit.7z.exe
GIT_URL=https://github.com/git-for-windows/git/releases/download/v2.56.1.windows.2/$GIT_NAME
GIT_SHA=61c3b2828a05e801c8b0f70abfd6df3d8af8c25dfd117d96aadb28f6f326f391

if ! command -v vmpal >/dev/null 2>&1; then
  echo "vmpal not found. This tool runs only on the Mac with VMPal (https://vmpal.com/docs/command-line);" >&2
  echo "elsewhere, use task verify and the remote CI." >&2
  exit 2
fi

# os_info <os>: sets the variables that describe the golden VM of an OS. ZIG_ARCH is the architecture of the Zig that
# the VM runs. Windows on arm64 runs the x86-64 Zig in its emulator. That Zig takes the x86-64 tests as native, as on
# the CI's windows-2022. This is needed because `std.zig.system.getExternalExecutor` runs no foreign Windows binary.
os_info() {
  FLAGS=
  case $1 in
    ubuntu)
      SYSTEM=download:ubuntu; VM=cyber-ubuntu; FAMILY=linux; PKG=apt
      ZIG_ARCH=aarch64; ZIG_OS=linux; TARGET=aarch64-linux-gnu
      CPUS=8; MEMORY=6; DISK=48; STAGES="debug safe fast build" ;;
    fedora)
      SYSTEM=download:fedora; VM=cyber-fedora; FAMILY=linux; PKG=dnf
      # SELinux enforces there: tcc's mprotect fails without -Dselinux, as in the CI's x86_64-selinux-gnu job.
      ZIG_ARCH=aarch64; ZIG_OS=linux; TARGET=aarch64-linux-gnu; FLAGS=-Dselinux
      CPUS=8; MEMORY=6; DISK=48; STAGES="debug safe build" ;;
    windows)
      SYSTEM=download:windows; VM=cyber-windows; FAMILY=windows; PKG=
      ZIG_ARCH=x86_64; ZIG_OS=windows; TARGET=x86_64-windows-gnu
      CPUS=8; MEMORY=8; DISK=96; STAGES="debug safe build" ;;
    *) echo "unknown os '$1' (vm-test.sh list)" >&2; exit 2 ;;
  esac
  case $ZIG_ARCH-$ZIG_OS in
    aarch64-linux) ZIG_SHA=a1546d5646eb184437918d6635ca6b762a0e889eac09cef720ee7a1ed3fe7795; ZIG_EXT=tar.xz ;;
    x86_64-linux) ZIG_SHA=3581863e3cbcfd0fce0efc682ce7e9e93da96668a977791d356a26d2a7e9b17a; ZIG_EXT=tar.xz ;;
    x86_64-windows) ZIG_SHA=b03f477a1943673e02aca0f570e8030dffd536ce1f45cbc4d3326ec31159562e; ZIG_EXT=zip ;;
    aarch64-windows) ZIG_SHA=4789895bdb1e312a2ea73b2a7c0a0cc8d2ab62ba6976e834a7c54cf443377c15; ZIG_EXT=zip ;;
  esac
  ZIG_NAME=zig-$ZIG_ARCH-$ZIG_OS-$ZIG_VERSION
  ZIG_URL=https://ziglang.org/download/$ZIG_VERSION/$ZIG_NAME.$ZIG_EXT
}

ALL_OS="ubuntu fedora windows"

vm_exists() { vmpal info "$1" >/dev/null 2>&1; }
# vm_state <vm>: running, stopped, ... (plutil reads JSON as well).
vm_state() { vmpal info "$1" --json 2>/dev/null | plutil -extract state raw -o - - 2>/dev/null; }

# in_vm <vm> <cwd> <command>: runs one shell command in the VM, through sh (Linux) or cmd.exe (Windows). cwd is
# relative to the home folder. In Windows `vmpal exec --cwd` takes only an absolute path, so cmd.exe changes to cwd
# under %USERPROFILE%. PortableGit's bin (sh.exe) goes first in PATH, as Git's does in the CI.
in_vm() {
  if [ "$FAMILY" = windows ]; then
    vmpal exec "$1" -- cmd.exe /d /s /c "set PATH=%USERPROFILE%\\git\\bin;%PATH%&& cd /d %USERPROFILE%\\$2 && $3"
  else
    vmpal exec "$1" --cwd "$2" -- /bin/sh -c "PATH=/usr/local/bin:\$PATH; $3"
  fi
}
# ps_vm <vm> <script>: a PowerShell script in a Windows VM; it exits with $LASTEXITCODE or 1 on an error.
ps_vm() {
  vmpal exec "$1" -- powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command \
    "\$ErrorActionPreference = 'Stop'; \$ProgressPreference = 'SilentlyContinue'; $2"
}

# zig_cmd: prints how a command that runs in the tree calls Zig. In Windows this is a path relative to the tree
# (~\cyber), so that cmd.exe needs neither %USERPROFILE% nor quotes. A quote would break the command line of cmd /s /c.
zig_cmd() {
  if [ "$FAMILY" = windows ]; then printf '%s\n' "..\\zig\\$ZIG_NAME\\zig.exe"; else echo zig; fi
}

# stage_cmd <stage>: the command of a stage, with the CI's target flags (`-Dcpu=baseline`, as pr-build.yml).
stage_cmd() {
  z=$(zig_cmd)
  tf="-Dtarget=$TARGET -Dcpu=baseline${FLAGS:+ $FLAGS}"
  ff=
  [ -n "$FILTER" ] && ff="-Dtest-filter=$FILTER"
  case $1 in
    debug) printf "%s\n" "$z build test $tf $ff" ;;
    safe) printf "%s\n" "$z build test $tf -Doptimize=ReleaseSafe $ff" ;;
    fast) printf "%s\n" "$z build test $tf -Doptimize=ReleaseFast $ff" ;;
    build) printf "%s\n" "$z build cli -Doptimize=ReleaseSafe $tf && $z build lib -Doptimize=ReleaseSafe $tf" ;;
    *) echo "unknown stage '$1' (debug, safe, fast, build)" >&2; return 2 ;;
  esac
}

# fetch_deps <vm>: runs `zig build --fetch` with retries, as the CI does, because the host of a dependency
# (codeberg.org) can be slow or down.
fetch_deps() {
  if [ "$FAMILY" = windows ]; then
    ps_vm "$1" "Set-Location \"\$HOME\\$SRC_DIR\"; \$ErrorActionPreference = 'Continue';
      foreach (\$i in 1..5) { & \"\$HOME\\zig\\$ZIG_NAME\\zig.exe\" build --fetch; if (\$LASTEXITCODE -eq 0) { exit 0 };
        Start-Sleep -Seconds (\$i * 20) }; exit 1"
  else
    in_vm "$1" "$SRC_DIR" "for i in 1 2 3 4 5; do zig build --fetch && exit 0; sleep \$((i * 20)); done; exit 1"
  fi
}

# make_tar <file>: writes the working tree to a tar: the tracked and untracked files that git does not ignore, without
# the files deleted from the tree. COPYFILE_DISABLE keeps macOS from adding ._ files, which change the directory
# listings that src/test/modules/os.cy counts (docs/dev-notes.md, cross tests).
make_tar() {
  list=$(mktemp) || return 1
  # NUL separated and unquoted (core.quotePath), so that no name is changed or dropped.
  git -c core.quotePath=false ls-files -z -co --exclude-standard | perl -0 -ne 'chomp; print "$_\0" if -f' > "$list"
  COPYFILE_DISABLE=1 tar --no-xattrs --no-mac-metadata --null -cf "$1" -T "$list"
  rc=$?
  rm -f "$list"
  return $rc
}

# sync_tree <vm>: replace the tree in the VM by the working tree, keeping its .zig-cache and zig-pkg.
sync_tree() {
  tmp=$(mktemp -d) || return 1
  make_tar "$tmp/$TAR_NAME" || { echo "making the tar failed" >&2; rm -rf "$tmp"; return 1; }
  vmpal cp "$tmp/$TAR_NAME" "$1:$TAR_NAME" >/dev/null
  rc=$?
  rm -rf "$tmp"
  [ $rc -eq 0 ] || return 1
  if [ "$FAMILY" = windows ]; then
    ps_vm "$1" "New-Item -ItemType Directory -Force -Path \"\$HOME\\$SRC_DIR\" | Out-Null;
      Get-ChildItem -Force \"\$HOME\\$SRC_DIR\" | Where-Object { \$_.Name -notin '.zig-cache', 'zig-pkg' } |
        Remove-Item -Recurse -Force;
      \$ErrorActionPreference = 'Continue';
      tar.exe -xf \"\$HOME\\$TAR_NAME\" -C \"\$HOME\\$SRC_DIR\"; if (\$LASTEXITCODE) { exit \$LASTEXITCODE };
      Remove-Item \"\$HOME\\$TAR_NAME\""
  else
    # The committed src/test/ffi/test_lib.so is x86-64 (its build line is in test_lib.c). Another guest builds its
    # own over the copy, as the docker cross test does (docs/dev-notes.md).
    lib=
    [ "$ZIG_ARCH" != x86_64 ] &&
      lib="&& zig cc -target $TARGET -shared -o src/test/ffi/test_lib.so src/test/ffi/test_lib.c"
    in_vm "$1" . "mkdir -p $SRC_DIR && find $SRC_DIR -mindepth 1 -maxdepth 1 ! -name .zig-cache ! -name zig-pkg \
      -exec rm -rf {} + && tar -xf $TAR_NAME -C $SRC_DIR && rm -f $TAR_NAME && cd $SRC_DIR $lib"
  fi
}

install_zig() {
  echo "installing $ZIG_NAME in $VM"
  if [ "$FAMILY" = windows ]; then
    ps_vm "$VM" "\$dir = \"\$HOME\\zig\"; \$zip = \"\$env:TEMP\\$ZIG_NAME.zip\";
      if (Test-Path \"\$dir\\$ZIG_NAME\\zig.exe\") { exit 0 };
      New-Item -ItemType Directory -Force -Path \$dir | Out-Null;
      Invoke-WebRequest -UseBasicParsing -Uri '$ZIG_URL' -OutFile \$zip;
      if ((Get-FileHash -Algorithm SHA256 \$zip).Hash -ne '$ZIG_SHA') { Write-Error 'sha256 mismatch' };
      \$ErrorActionPreference = 'Continue';
      tar.exe -xf \$zip -C \$dir; if (\$LASTEXITCODE) { exit \$LASTEXITCODE };
      Remove-Item \$zip"
  else
    case $PKG in
      apt) deps="DEBIAN_FRONTEND=noninteractive apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl xz-utils ca-certificates" ;;
      dnf) deps="dnf install -y -q curl xz tar ca-certificates" ;;
    esac
    vmpal exec "$VM" --admin -- /bin/sh -c "set -e; $deps
      if [ ! -x /opt/$ZIG_NAME/zig ]; then
        curl -fsSL --retry 5 -o /tmp/zig.$ZIG_EXT '$ZIG_URL'
        echo '$ZIG_SHA  /tmp/zig.$ZIG_EXT' | sha256sum -c -
        tar -xJf /tmp/zig.$ZIG_EXT -C /opt
        rm -f /tmp/zig.$ZIG_EXT
      fi
      ln -sf /opt/$ZIG_NAME/zig /usr/local/bin/zig"
  fi
}

# install_git: PortableGit in ~\git of a Windows VM (see GIT_URL).
install_git() {
  [ "$FAMILY" = windows ] || return 0
  echo "installing $GIT_NAME in $VM"
  # Extracted beside ~\git and renamed into place, so that a broken extraction never passes for an installed one.
  ps_vm "$VM" "\$dir = \"\$HOME\\git\"; \$tmp = \"\$HOME\\git.part\"; \$exe = \"\$env:TEMP\\$GIT_NAME\";
      if (Test-Path \"\$dir\\bin\\sh.exe\") { exit 0 };
      Remove-Item -Recurse -Force -ErrorAction SilentlyContinue \$dir, \$tmp;
      Invoke-WebRequest -UseBasicParsing -Uri '$GIT_URL' -OutFile \$exe;
      if ((Get-FileHash -Algorithm SHA256 \$exe).Hash -ne '$GIT_SHA') { Write-Error 'sha256 mismatch' };
      \$p = Start-Process -FilePath \$exe -ArgumentList ('-o\"' + \$tmp + '\" -y') -Wait -PassThru;
      Remove-Item \$exe;
      if (\$p.ExitCode -or -not (Test-Path \"\$tmp\\bin\\sh.exe\")) { Write-Error 'PortableGit did not extract' };
      Rename-Item \$tmp git"
}

start_golden() {
  case $(vm_state "$VM") in
    running) ;;
    *) vmpal start "$VM" --background --wait || return 1 ;;
  esac
}

# warm: build the stages in the golden VM so that its clones start with a warm cache. A failing test does not
# stop it: the compiled artifacts are cached anyway.
warm() {
  sync_tree "$VM" || return 1
  fetch_deps "$VM" || { echo "zig build --fetch failed" >&2; return 1; }
  for s in $STAGES; do
    echo "warming: $s"
    in_vm "$VM" "$SRC_DIR" "$(stage_cmd "$s")" > /dev/null 2>&1
    echo "warming: $s rc=$?"
  done
}

cmd_list() {
  printf '%-8s %-14s %-30s %-8s %-22s %s\n' OS VM TARGET ZIG STAGES GOLDEN
  for o in $ALL_OS; do
    os_info "$o"
    g=missing
    vm_exists "$VM" && g=$(vm_state "$VM")
    printf '%-8s %-14s %-30s %-8s %-22s %s\n' "$o" "$VM" "$TARGET${FLAGS:+ $FLAGS}" "$ZIG_ARCH" "$STAGES" "${g:-?}"
  done
}

cmd_setup() {
  if ! vm_exists "$VM"; then
    echo "creating $VM from $SYSTEM (downloads the system, can take long)"
    extra=
    [ "$FAMILY" = linux ] && extra="--terminal-only --install-updates"
    # shellcheck disable=SC2086
    vmpal create "$SYSTEM" --name "$VM" --cpus "$CPUS" --memory "$MEMORY" --disk "$DISK" $extra --wait --timeout 4h \
      || return 1
  fi
  start_golden || return 1
  install_zig || return 1
  install_git || return 1
  warm || return 1
  vmpal stop "$VM" || return 1
  echo "golden VM $VM is ready"
}

cmd_refresh() {
  vm_exists "$VM" || { echo "$VM is missing: vm-test.sh setup $OS" >&2; return 1; }
  start_golden || return 1
  install_git || return 1 # a golden VM made before Git came into setup
  warm || return 1
  vmpal stop "$VM"
}

cleanup() {
  trap '' INT TERM
  if [ "${VM_KEEP:-0}" = 1 ]; then
    echo "kept $name: vmpal delete '$name' --force --permanently"
  else
    # A clone was once left behind unnoticed, because the output of the delete was hidden. So try again until the
    # clone is gone, and say so when it is still there in the end.
    for _ in 1 2 3; do
      vm_exists "$name" || return 0
      vmpal delete "$name" --force --permanently >/dev/null 2>&1 || sleep 10
    done
    vm_exists "$name" && echo "the clone is left: vmpal delete '$name' --force --permanently" >&2
  fi
}

cmd_test() {
  vm_exists "$VM" || { echo "$VM is missing: vm-test.sh setup $OS" >&2; return 1; }
  if [ "$(vm_state "$VM")" != stopped ]; then
    echo "$VM is $(vm_state "$VM"): a clone needs it shut down (vm-test.sh stop $OS)" >&2
    return 1
  fi
  [ $# -gt 0 ] && STAGES=$*
  for s in $STAGES; do stage_cmd "$s" >/dev/null || return 2; done
  logs=zig-out/vm/$OS
  mkdir -p "$logs" || return 1
  name=$VM-run-$(date +%H%M%S)-$$
  # The trap is set before the clone is made, and deletes it by name: an interrupt during `vmpal clone` leaves
  # none behind, and a second interrupt does not stop the delete.
  trap cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  echo "cloning $VM as $name"
  clone=$(vmpal clone "$VM" --name "$name" -q) || return 1
  if [ -n "$VM_CPUS" ] || [ -n "$VM_MEMORY" ]; then
    vmpal set "$clone" ${VM_CPUS:+--cpus "$VM_CPUS"} ${VM_MEMORY:+--memory "$VM_MEMORY"} >/dev/null || return 1
  fi
  vmpal start "$clone" --background --wait >/dev/null || return 1
  echo "copying the working tree"
  sync_tree "$clone" || return 1
  fail=0
  for s in $STAGES; do
    start=$(date +%s)
    in_vm "$clone" "$SRC_DIR" "$(stage_cmd "$s")" > "$logs/$s.log" 2>&1
    rc=$?
    echo "$s rc=$rc ($(( $(date +%s) - start ))s)"
    [ $rc -eq 0 ] || fail=1
  done
  if [ $fail -eq 0 ]; then echo "DONE $OS all stages rc=0"; else echo "FAILED $OS, see $logs"; fi
  return $fail
}

cmd_shell() {
  vm_exists "$VM" || { echo "$VM is missing: vm-test.sh setup $OS" >&2; return 1; }
  start_golden || return 1
  if [ "$FAMILY" = linux ]; then vmpal ssh "$VM"; else vmpal show "$VM"; fi
}

usage() { sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; }

# A long run must survive an edit of this file. sh reads a script while it runs it, so the call and the exit are on one
# line, which sh reads whole before the call starts.
main() {
  command=$1
  [ $# -gt 0 ] && shift
  case $command in
    list) cmd_list ;;
    setup|refresh|test|shell|stop)
      [ $# -gt 0 ] || { usage >&2; exit 2; }
      OS=$1; shift
      os_info "$OS"
      case $command in
        setup) cmd_setup ;;
        refresh) cmd_refresh ;;
        test) cmd_test "$@" ;;
        shell) cmd_shell ;;
        stop) vmpal stop "$VM" ;;
      esac ;;
    ''|-h|--help|help) usage ;;
    *) usage >&2; exit 2 ;;
  esac
}

main "$@"; exit $?
