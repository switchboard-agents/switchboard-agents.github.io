#!/usr/bin/env bash
# Switchboard installer for macOS and Linux (works without Node.js):
#
#   curl -fsSL https://switchboard-agents.github.io/install.sh | bash
#
# Installs Node.js 24 privately if needed, installs the `switchboard-remote` npm package, then runs `sb setup`.
# Never uses sudo. SWITCHBOARD_HOME moves its data (default ~/.switchboard).
# SWITCHBOARD_PACKAGE installs a local .tgz instead; SWITCHBOARD_SKIP_SETUP=1 stops before `sb setup`.
#
# Everything runs inside main(), and main is called on the very last line: a download that is cut off
# part-way runs nothing.
set -euo pipefail

SB_HOME="${SWITCHBOARD_HOME:-$HOME/.switchboard}"
LOCAL_NODE="$SB_HOME/node"
PACKAGE="${SWITCHBOARD_PACKAGE:-switchboard-remote}"
OS="$(uname -s)"
TMP_DIR=""

say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
die() { printf '\nError: %s\n' "$*" >&2; exit 1; }

node_ok() {
  command -v node >/dev/null 2>&1 && [ "$(node -p 'process.versions.node.split(".")[0]')" -ge 24 ]
}

install_node() {
  local os arch base file sum sums
  case "$OS" in Darwin) os=darwin ;; Linux) os=linux ;; *) die "unsupported system: $OS" ;; esac
  case "$(uname -m)" in arm64 | aarch64) arch=arm64 ;; x86_64 | amd64) arch=x64 ;; *) die "unsupported CPU: $(uname -m)" ;; esac
  base="https://nodejs.org/dist/latest-v24.x"
  sums="$(curl -fsSL "$base/SHASUMS256.txt")" || die "couldn't reach nodejs.org"
  file="$(printf '%s\n' "$sums" | awk -v want="-$os-$arch.tar.gz" 'index($2, want) {print $2; exit}')"
  sum="$(printf '%s\n' "$sums" | awk -v f="$file" '$2 == f {print $1}')"
  [ -n "$file" ] && [ -n "$sum" ] || die "couldn't find Node.js 24 for $os-$arch at $base"
  say "Installing Node.js ($file) into $LOCAL_NODE…"
  TMP_DIR="$(mktemp -d)"
  trap 'rm -rf "$TMP_DIR"' EXIT
  curl -fL --progress-bar "$base/$file" -o "$TMP_DIR/$file"
  if command -v shasum >/dev/null 2>&1; then echo "$sum  $TMP_DIR/$file" | shasum -a 256 -c - >/dev/null
  else echo "$sum  $TMP_DIR/$file" | sha256sum -c - >/dev/null; fi || die "Node.js download failed its checksum"
  rm -rf "$LOCAL_NODE" && mkdir -p "$LOCAL_NODE"
  tar -xzf "$TMP_DIR/$file" -C "$LOCAL_NODE" --strip-components=1
  rm -rf "$TMP_DIR"
  trap - EXIT
  export PATH="$LOCAL_NODE/bin:$PATH"
}

ensure_node() {
  node_ok && return 0
  command -v curl >/dev/null 2>&1 || die "curl is needed to download Node.js"
  install_node
  node_ok || die "Node.js 24 didn't install correctly"
}

# The startup file of the login shell, or nothing for a shell this script doesn't know.
rc_file() {
  case "$(basename "${SHELL:-}")" in
    zsh) echo "${ZDOTDIR:-$HOME}/.zshrc" ;;
    bash) if [ "$OS" = Darwin ]; then echo "$HOME/.bash_profile"; else echo "$HOME/.bashrc"; fi ;;
  esac
}

# One marked block, rewritten in place on every run. The folders are looked up when the shell starts,
# so a Node that is installed (or removed) later is picked up without touching the file again.
path_block() {
  local node npm
  if [ "$SB_HOME" = "$HOME/.switchboard" ]; then node='"$HOME/.switchboard/node/bin"'; npm='"$HOME/.switchboard/npm/bin"'
  else node="$(printf '%q' "$SB_HOME/node/bin")"; npm="$(printf '%q' "$SB_HOME/npm/bin")"; fi
  printf '%s\n' '# >>> switchboard-bin >>>' \
    "for d in $node $npm; do [ -d \"\$d\" ] && case \":\$PATH:\" in *\":\$d:\"*) ;; *) PATH=\"\$d:\$PATH\" ;; esac; done; export PATH" \
    '# <<< switchboard-bin <<<'
}

add_to_path() {
  local rc block tmp
  rc="$(rc_file)"
  block="$(path_block)"
  if [ -z "$rc" ]; then
    echo "Add these lines to your shell's startup file so sb is found in new terminals:"
    printf '%s\n' "$block"
    return 0
  fi
  [ -f "$rc" ] || : >"$rc"
  if grep -qF '# >>> switchboard-bin >>>' "$rc"; then
    tmp="$(mktemp)"
    local line skip=0
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in
        "# >>> switchboard-bin >>>") printf '%s\n' "$block"; skip=1; continue ;;
        "# <<< switchboard-bin <<<") skip=0; continue ;;
      esac
      [ "$skip" = 1 ] || printf '%s\n' "$line"
    done <"$rc" >"$tmp"
    cat "$tmp" >"$rc" && rm -f "$tmp"
  else
    printf '\n%s\n' "$block" >>"$rc"
  fi
}

# Can npm write below this prefix? Tests lib/node_modules, or its nearest folder that exists.
prefix_writable() {
  local dir="$1/lib/node_modules"
  while [ ! -e "$dir" ] && [ "$dir" != "/" ]; do dir="$(dirname "$dir")"; done
  [ -w "$dir" ]
}

install_package() {
  local prefix
  prefix="$(npm prefix -g 2>/dev/null || true)"
  if [ -n "$prefix" ] && prefix_writable "$prefix"; then
    say "Installing switchboard-remote…"
    npm install -g --no-audit --no-fund --loglevel=error "$PACKAGE"
  else
    prefix="$SB_HOME/npm"
    say "Installing switchboard-remote into $prefix (the global npm folder isn't writable)…"
    mkdir -p "$prefix"
    npm install -g --prefix "$prefix" --no-audit --no-fund --loglevel=error "$PACKAGE"
  fi
  export PATH="$prefix/bin:$PATH"
  case "$prefix" in "$SB_HOME"/*) add_to_path ;; esac
  command -v sb >/dev/null 2>&1 || die "sb wasn't installed correctly"
}

main() {
  [ "${1:-}" = run ] || die "the installer was cut off; download it again"
  [ -x "$LOCAL_NODE/bin/node" ] && export PATH="$LOCAL_NODE/bin:$PATH"
  mkdir -p "$SB_HOME" && chmod 700 "$SB_HOME"
  ensure_node
  install_package
  [ -x "$LOCAL_NODE/bin/node" ] && add_to_path
  echo "Installed: $(sb --version)"
  if [ "${SWITCHBOARD_SKIP_SETUP:-}" = 1 ]; then echo "Skipping sb setup (SWITCHBOARD_SKIP_SETUP=1)."; return 0; fi
  exec sb setup
}

main run
