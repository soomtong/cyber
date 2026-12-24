#!/bin/bash

# FIND: v0.5.16
TAG=0.5.16
if [[ "$@" != "" ]]
then
  TAG="$@"
fi

# GitHub repository that hosts the release bundles. Override with CYBER_REPO.
CYBER_REPO="${CYBER_REPO:-soomtong/cyber}"
CYBER_RELEASES="https://github.com/${CYBER_REPO}/releases/download/${TAG}"

abort() {
  printf "%s\n" "$@" >&2
  exit 1
}

# First check OS.
OS="$(uname)"
if [[ "${OS}" == "Linux" ]]
then
  CYBER_LINUX=1
elif [[ "${OS}" == "Darwin" ]]
then
  CYBER_MACOS=1
else
  abort "Install is only supported on macOS and Linux."
fi

# Pick the bundle for this machine.
if [[ -n "${CYBER_MACOS}" ]]
then
  UNAME_MACHINE="$(/usr/bin/uname -m)"
  if [[ "${UNAME_MACHINE}" == "arm64" ]]
  then
    CYBER_BUNDLE="${CYBER_RELEASES}/cyber-macos-arm64.tar.gz"
  else
    CYBER_BUNDLE="${CYBER_RELEASES}/cyber-macos-x64.tar.gz"
  fi
else
  CYBER_BUNDLE="${CYBER_RELEASES}/cyber-linux-x64.tar.gz"
fi

# The bundle holds the executable. Its standard modules are embedded since 0.4.7;
# older bundles also hold `src/`, which the executable looks up next to itself.
# Bundles after 0.4.9 also hold the language server `cyber-lsp`, which is linked the same way.
# Unpack under CYBER_HOME and link the binary into CYBER_BIN, which should be on PATH.
CYBER_HOME="${CYBER_HOME:-/usr/local/lib/cyber}"
CYBER_BIN="${CYBER_BIN:-/usr/local/bin}"

# Use sudo only when the destination is not writable by the current user.
# Set CYBER_SUDO=0 to never use sudo, or CYBER_SUDO=1 to always use it.
first_existing_parent() {
  local dir="$1"
  while [[ ! -d "${dir}" && "${dir}" != "/" ]]
  do
    dir="$(dirname "${dir}")"
  done
  printf "%s" "${dir}"
}

if [[ -z "${CYBER_SUDO}" ]]
then
  CYBER_SUDO=0
  for dir in "${CYBER_HOME}" "${CYBER_BIN}"
  do
    if [[ ! -w "$(first_existing_parent "${dir}")" ]]
    then
      CYBER_SUDO=1
    fi
  done
fi

if [[ "${CYBER_SUDO}" == "1" ]]
then
  if [[ "$(id -u)" == "0" ]]
  then
    SUDO=""
  else
    SUDO="sudo"
  fi
else
  SUDO=""
fi

echo "Downloading ${CYBER_BUNDLE}."
# The bundle is downloaded to a temporary file first, so that a download that fails changes nothing.
CYBER_TMP="$(mktemp "${TMPDIR:-/tmp}/cyber-bundle.XXXXXX")" || abort "Install failed."
trap 'rm -f "${CYBER_TMP}"' EXIT
curl -fsSL "${CYBER_BUNDLE}" -o "${CYBER_TMP}" || abort "Download failed."
chmod a+r "${CYBER_TMP}"

# A language server left by an earlier install is removed before unpacking: it has to be the version of the
# executable, and a bundle up to 0.4.9 does not replace it. If the bundle brings none, a link to it that
# now points nowhere goes too.
${SUDO} sh -c "mkdir -p '${CYBER_HOME}' '${CYBER_BIN}' && \
    rm -f '${CYBER_HOME}/cyber-lsp' && \
    tar -xzf '${CYBER_TMP}' -C '${CYBER_HOME}' && \
    chmod a+x '${CYBER_HOME}/cyber' && \
    ln -sf '${CYBER_HOME}/cyber' '${CYBER_BIN}/cyber' && \
    if [ -f '${CYBER_HOME}/cyber-lsp' ]; then \
      chmod a+x '${CYBER_HOME}/cyber-lsp' && \
      ln -sf '${CYBER_HOME}/cyber-lsp' '${CYBER_BIN}/cyber-lsp'; \
    elif [ -L '${CYBER_BIN}/cyber-lsp' ] && [ ! -e '${CYBER_BIN}/cyber-lsp' ]; then \
      rm -f '${CYBER_BIN}/cyber-lsp'; \
    fi" \
  || abort "Install failed."
echo "Installed to ${CYBER_HOME}, linked as ${CYBER_BIN}/cyber."
if [[ -f "${CYBER_HOME}/cyber-lsp" ]]
then
  echo "The language server is linked as ${CYBER_BIN}/cyber-lsp."
fi
# Releases before the agent skill have no `--skill`. The skill is not installed here: the directory is the user's
# and differs from agent to agent.
if "${CYBER_HOME}/cyber" doc --help 2>/dev/null | grep -q -- '--skill'
then
  echo "For a coding agent: cyber doc --skill <dir> writes the Cyber skill, for example into ~/.claude/skills."
fi
