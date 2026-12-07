#!/usr/bin/env bash
# install.sh - put freespace on your PATH and add its skill to your AI coding agents.
#
# From a clone:   ./install.sh [--path | --no-path] [--uninstall]
# Without one:    curl -fsSL https://raw.githubusercontent.com/jcobhams/freespace/master/install.sh | bash
#                 curl -fsSL .../install.sh | bash -s -- --no-path
#                 curl -fsSL .../install.sh | bash -s -- --uninstall
#
# Run from a clone, it links to the clone. Piped from curl, it downloads freespace
# into ~/.local/share/freespace ($FREESPACE_HOME) first, and running it again updates
# that copy. $FREESPACE_REF picks a branch or tag (default master).
#
# The command goes in ~/.local/bin, or in $FREESPACE_BIN when set. If that folder
# is not on your PATH, it asks before adding a line for it to your shell's startup
# file (~/.zshrc, ~/.bash_profile, or fish's conf.d/freespace.fish).
#   --path      add the line without asking
#   --no-path   never add it, and never ask
# With no terminal to ask on (CI, agents, scripts), it adds nothing and does not wait.
# --uninstall takes the line out again.
#
# The skill is linked for each agent set up on this machine: Claude Code
# (~/.claude/skills, and $CLAUDE_CONFIG_DIR/skills when set), Codex and Gemini CLI
# (~/.agents/skills) and Grok (~/.grok/skills).

set -uo pipefail

REPO="jcobhams/freespace"
# Ends every line this script adds to a shell startup file, so --uninstall can find them.
PATH_MARK="# added by freespace install.sh"

# Everything runs from main, so a download cut off halfway runs nothing.
main() {
  local uninstall=0 path=ask arg src here bin found=0
  for arg in "$@"; do
    case "$arg" in
      --uninstall) uninstall=1 ;;
      --path) path=yes ;;
      --no-path) path=no ;;
      -h | --help) usage; return 0 ;;
      *) echo "Unknown option: $arg" >&2; return 1 ;;
    esac
  done

  src="${BASH_SOURCE[0]:-}"
  if [ -n "$src" ] && [ -f "$(dirname "$src")/freespace" ]; then
    here="$(cd "$(dirname "$src")" && pwd)"
  else
    here="${FREESPACE_HOME:-$HOME/.local/share/freespace}"
    if [ "$uninstall" = 0 ]; then
      download "$here" || return 1
    fi
  fi
  bin="${FREESPACE_BIN:-$HOME/.local/bin}"

  link "$uninstall" "$here/freespace" "$bin/freespace"
  if [ -d "$HOME/.claude" ]; then
    link "$uninstall" "$here/skills/freespace" "$HOME/.claude/skills/freespace"
    found=1
  fi
  # Claude Code reads its config from CLAUDE_CONFIG_DIR instead when that is set.
  if [ -n "${CLAUDE_CONFIG_DIR:-}" ] && [ -d "$CLAUDE_CONFIG_DIR" ] && [ "$CLAUDE_CONFIG_DIR" != "$HOME/.claude" ]; then
    link "$uninstall" "$here/skills/freespace" "$CLAUDE_CONFIG_DIR/skills/freespace"
    found=1
  fi
  if [ -d "$HOME/.codex" ] || [ -d "$HOME/.gemini" ] || [ -d "$HOME/.agents" ]; then
    link "$uninstall" "$here/skills/freespace" "$HOME/.agents/skills/freespace"
    found=1
  fi
  if [ -d "$HOME/.grok" ]; then
    link "$uninstall" "$here/skills/freespace" "$HOME/.grok/skills/freespace"
    found=1
  fi

  if [ "$uninstall" = 1 ]; then
    remove_from_path "$bin"
    # Only remove a copy this script downloaded, never a clone.
    if [ "$here" = "${FREESPACE_HOME:-$HOME/.local/share/freespace}" ] && [ -f "$here/.freespace-download" ]; then
      rm -rf "$here"
      echo "removed $(tilde "$here")"
    fi
    return 0
  fi

  [ "$found" = 1 ] || echo "No Claude Code, Codex, Gemini CLI or Grok setup found, so the skill was not linked."
  add_to_path "$bin" "$path"
  echo "Restart your agent sessions to load the skill."
}

usage() {
  # The comment block at the top of this file, up to the first blank line.
  sed -n '2,/^$/p' "${BASH_SOURCE[0]:-/dev/null}" 2>/dev/null | sed -n 's/^# \{0,1\}//p'
}

tilde() {
  case "$1" in
    "$HOME" | "$HOME"/*) printf '~%s' "${1#"$HOME"}" ;;
    *) printf '%s' "$1" ;;
  esac
}

# add_to_path BIN MODE: when BIN is not on PATH, adds a line putting it there to the
# startup file of the user's shell. MODE is ask (the default), yes (--path) or no
# (--no-path). Running it again adds nothing new.
add_to_path() {
  local bin="$1" mode="$2" dir rc line answer
  case ":$PATH:" in *":$bin:"*) return 0 ;; esac
  # Written as $HOME/... so the line still works if the home folder moves. Only a
  # folder inside the home folder: /Users/jo2/bin is not $HOME2/bin.
  case "$bin" in
    "$HOME"/*) dir="\$HOME/${bin#"$HOME"/}" ;;
    *) dir="$bin" ;;
  esac
  case "$mode:$bin" in
    no:* | *[\"\\\`$]* | *$'\n'*) path_hint "$bin"; return 0 ;;
  esac
  case "$(basename "${SHELL:-}")" in
    zsh)
      rc="${ZDOTDIR:-$HOME}/.zshrc"
      line="export PATH=\"$dir:\$PATH\" $PATH_MARK"
      ;;
    bash)
      # A login bash reads only the first of these it finds, and Terminal opens
      # login shells. Creating .bash_profile would hide an existing .profile.
      rc="$HOME/.bash_profile"
      [ -f "$rc" ] || [ ! -f "$HOME/.bash_login" ] || rc="$HOME/.bash_login"
      [ -f "$rc" ] || [ ! -f "$HOME/.profile" ] || rc="$HOME/.profile"
      line="export PATH=\"$dir:\$PATH\" $PATH_MARK"
      ;;
    fish)
      rc="${XDG_CONFIG_HOME:-$HOME/.config}/fish/conf.d/freespace.fish"
      line="fish_add_path -g \"$dir\" $PATH_MARK"
      ;;
    *) path_hint "$bin"; return 0 ;;
  esac
  if [ -f "$rc" ] && grep -qxF -- "$line" "$rc"; then
    echo "$(tilde "$rc") already adds $(tilde "$bin") to PATH; open a new terminal to run freespace from any folder."
    return 0
  fi
  if [ "$mode" = ask ]; then
    # Never wait on an answer nobody can give: CI, agents and other runs with no terminal.
    # Piped from curl, stdin is the script itself, so the question goes through /dev/tty.
    case "${CI:-}" in "" | false | 0) ;; *) mode=none ;; esac
    if [ "$mode" = none ] || ! (: </dev/tty) 2>/dev/null; then
      echo "Add $(tilde "$bin") to your PATH to run freespace from any folder, or run the installer with --path to add it to $(tilde "$rc")."
      return 0
    fi
    printf 'freespace is not on your PATH. Add %s to it in %s? [Y/n] ' "$(tilde "$bin")" "$(tilde "$rc")" >/dev/tty
    read -r answer </dev/tty || answer=n
    case "$answer" in
      "" | [Yy] | [Yy][Ee][Ss]) ;;
      *) path_hint "$bin"; return 0 ;;
    esac
  fi
  if ! mkdir -p "$(dirname "$rc")" ||
    ! { if [ -s "$rc" ] && [ -n "$(tail -c 1 "$rc")" ]; then echo; fi; printf '%s\n' "$line"; } >>"$rc"; then
    echo "Could not write to $(tilde "$rc")." >&2
    path_hint "$bin"
    return 0
  fi
  echo "added $(tilde "$bin") to PATH in $(tilde "$rc"); open a new terminal to run freespace from any folder"
}

path_hint() { echo "Add $(tilde "$1") to your PATH to run freespace from any folder."; }

# remove_from_path BIN: takes the lines add_to_path wrote out of every startup file
# it might have used, whichever shell is in use now.
remove_from_path() {
  local bin="$1" keep=0 rc real tmp fish="${XDG_CONFIG_HOME:-$HOME/.config}/fish/conf.d/freespace.fish"
  # Other tools put their commands in ~/.local/bin too (pipx, uv, Claude Code), and
  # this line may be what puts them on PATH, so it stays while the folder holds anything.
  [ -z "$(ls -A "$bin" 2>/dev/null)" ] || keep=1
  for rc in "${ZDOTDIR:-$HOME}/.zshrc" "$HOME/.bash_profile" "$HOME/.bash_login" "$HOME/.profile" "$fish"; do
    [ -f "$rc" ] && grep -qF -- "$PATH_MARK" "$rc" || continue
    if [ "$keep" = 1 ]; then
      echo "kept the PATH line in $(tilde "$rc"): $(tilde "$bin") still holds other commands"
      continue
    fi
    if [ "$rc" = "$fish" ] && ! grep -qvF -- "$PATH_MARK" "$rc"; then
      rm "$rc" && echo "removed $(tilde "$rc")"
      continue
    fi
    # Write the new copy beside the real file and rename it over that file. A write
    # that fails (on a full disk, say) then leaves the old file whole, and a startup
    # file that is a link into a dotfiles repo stays a link. cp -p keeps its mode.
    real="$(resolve "$rc")"
    if tmp="$(mktemp "$(dirname "$real")/.freespace.XXXXXX")" &&
      cp -p "$real" "$tmp" &&
      { grep -vF -- "$PATH_MARK" "$real" >"$tmp"; [ $? -le 1 ]; } &&
      mv -f "$tmp" "$real"; then
      echo "removed the PATH line from $(tilde "$rc")"
    else
      rm -f "$tmp"
      echo "Could not update $(tilde "$rc"). Remove the line ending in \"$PATH_MARK\" yourself." >&2
    fi
  done
}

# resolve FILE: follows links until it reaches the file itself.
resolve() {
  local f="$1" t
  while [ -L "$f" ]; do
    t="$(readlink "$f")"
    case "$t" in
      /*) f="$t" ;;
      *) f="$(dirname "$f")/$t" ;;
    esac
  done
  printf '%s' "$f"
}

# download DEST: fetches the repo into DEST, replacing an earlier download.
download() {
  local dest="$1" ref="${FREESPACE_REF:-master}" tmp
  if [ -e "$dest" ] && [ ! -f "$dest/.freespace-download" ]; then
    echo "$(tilde "$dest") already exists and was not made by this installer. Set FREESPACE_HOME to install somewhere else." >&2
    return 1
  fi
  command -v curl >/dev/null && command -v tar >/dev/null || {
    echo "Installing needs curl and tar." >&2
    return 1
  }
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/freespace.XXXXXX")" || return 1
  if ! curl -fsSL "https://codeload.github.com/$REPO/tar.gz/$ref" | tar -xz -C "$tmp" --strip-components 1; then
    echo "Could not download $REPO at $ref." >&2
    rm -rf "$tmp"
    return 1
  fi
  if [ ! -x "$tmp/freespace" ]; then
    echo "The download did not contain the freespace script." >&2
    rm -rf "$tmp"
    return 1
  fi
  printf '%s\n' "$ref" >"$tmp/.freespace-download"
  mkdir -p "$(dirname "$dest")"
  rm -rf "$dest"
  mv "$tmp" "$dest"
  echo "downloaded freespace ($ref) to $(tilde "$dest")"
}

# link UNINSTALL TARGET LINK: points LINK at TARGET, or removes it when UNINSTALL is 1.
# Leaves anything that is not one of our links alone.
link() {
  local uninstall="$1" target="$2" path="$3"
  if [ "$uninstall" = 1 ]; then
    if [ -L "$path" ] && [ "$(readlink "$path")" = "$target" ]; then
      rm "$path"
      echo "removed $(tilde "$path")"
    fi
    return 0
  fi
  if [ -e "$path" ] && [ ! -L "$path" ]; then
    echo "skipped $(tilde "$path"): something else is already there"
    return 0
  fi
  mkdir -p "$(dirname "$path")"
  ln -sfn "$target" "$path"
  echo "linked $(tilde "$path")"
}

main "$@"
