#!/usr/bin/env bash
# install.sh PATH tests: run the installer from this clone against throwaway home folders.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
mark='# added by freespace install.sh'

fail() { echo "FAIL: $*" >&2; exit 1; }

# run HOME SHELL [args...]: runs install.sh with only the environment it needs and
# no terminal, as CI and agents do, even when these tests run in one. Killed after
# 30 seconds, so a prompt that waits fails the test instead of hanging it.
run() {
  local home="$1" shell="$2"
  shift 2
  env -i HOME="$home" SHELL="$shell" PATH="${TEST_PATH:-/usr/bin:/bin}" TMPDIR="$fixture" \
    ${FREESPACE_BIN:+FREESPACE_BIN="$FREESPACE_BIN"} \
    perl -MPOSIX -e 'if (my $pid = fork) { waitpid $pid, 0; exit($? & 127 ? 124 : $? >> 8) }
      POSIX::setsid(); alarm 30; exec @ARGV or die' \
    /bin/bash "$root/install.sh" "$@" </dev/null >"$fixture/output" 2>&1 ||
    fail "install.sh $* exited non-zero: $(cat "$fixture/output")"
}

fresh() { rm -rf "$fixture/home"; mkdir -p "$fixture/home"; echo "$fixture/home"; }

# zsh with --path: writes .zshrc once, the line works, and uninstall removes only it.
home="$(fresh)"
printf 'alias ll="ls -l"' >"$home/.zshrc" # no newline at the end
run "$home" /bin/zsh --path
[ "$(grep -cF "$mark" "$home/.zshrc")" = 1 ] || fail 'zsh: line not added once'
[ "$(head -n 1 "$home/.zshrc")" = 'alias ll="ls -l"' ] || fail 'zsh: joined onto the last line'
grep -qxF "export PATH=\"\$HOME/.local/bin:\$PATH\" $mark" "$home/.zshrc" || fail 'zsh: unexpected line'
run "$home" /bin/zsh --path
[ "$(grep -cF "$mark" "$home/.zshrc")" = 1 ] || fail 'zsh: second run added another line'
grep -q 'already adds' "$fixture/output" || fail 'zsh: second run did not say it was already there'
if command -v zsh >/dev/null; then
  found="$(env -i HOME="$home" PATH=/usr/bin:/bin zsh -c 'source ~/.zshrc; command -v freespace')"
  [ "$found" = "$home/.local/bin/freespace" ] || fail "zsh: freespace not found on PATH ($found)"
fi
run "$home" /bin/zsh --uninstall
! grep -qF "$mark" "$home/.zshrc" || fail 'zsh: uninstall left the line'
[ "$(cat "$home/.zshrc")" = 'alias ll="ls -l"' ] || fail 'zsh: uninstall changed other lines'

# A .zshrc that is a link into a dotfiles folder is written through and stays a link.
home="$(fresh)"
mkdir "$home/dotfiles"
: >"$home/dotfiles/zshrc"
ln -s "$home/dotfiles/zshrc" "$home/.zshrc"
run "$home" /bin/zsh --path
grep -qF "$mark" "$home/dotfiles/zshrc" || fail 'zsh: linked .zshrc not written through'
run "$home" /bin/zsh --uninstall
[ -L "$home/.zshrc" ] || fail 'zsh: uninstall replaced the linked .zshrc'
! grep -qF "$mark" "$home/dotfiles/zshrc" || fail 'zsh: uninstall left the line in the linked file'

# bash: uses an existing .profile rather than creating a .bash_profile that hides it.
home="$(fresh)"
echo 'export EDITOR=vi' >"$home/.profile"
run "$home" /bin/bash --path
grep -qF "$mark" "$home/.profile" || fail 'bash: .profile not used'
[ ! -e "$home/.bash_profile" ] || fail 'bash: created .bash_profile next to .profile'

# bash with nothing yet: creates .bash_profile.
home="$(fresh)"
run "$home" /bin/bash --path
grep -qF "$mark" "$home/.bash_profile" || fail 'bash: .bash_profile not created'

# fish: its own conf.d file, removed whole on uninstall.
home="$(fresh)"
run "$home" /usr/local/bin/fish --path
fish_rc="$home/.config/fish/conf.d/freespace.fish"
grep -qxF "fish_add_path -g \"\$HOME/.local/bin\" $mark" "$fish_rc" || fail 'fish: unexpected conf.d file'
run "$home" /usr/local/bin/fish --uninstall
[ ! -e "$fish_rc" ] || fail 'fish: uninstall left the conf.d file'

# A folder beside the home folder whose name starts the same is not written as $HOME...
home="$(fresh)"
FREESPACE_BIN="${home}tools/bin" run "$home" /bin/zsh --path
grep -qxF "export PATH=\"${home}tools/bin:\$PATH\" $mark" "$home/.zshrc" || fail "sibling folder: wrong line: $(cat "$home/.zshrc")"
grep -qF "added ${home}tools/bin to PATH" "$fixture/output" || fail 'sibling folder: shown as if inside the home folder'

# Uninstall keeps the line while other commands live in the folder.
home="$(fresh)"
mkdir -p "$home/.local/bin"
touch "$home/.local/bin/other-tool"
run "$home" /bin/zsh --path
run "$home" /bin/zsh --uninstall
grep -qF "$mark" "$home/.zshrc" || fail 'uninstall removed the line while other commands were in the folder'
grep -q '^kept the PATH line' "$fixture/output" || fail 'uninstall did not say it kept the line'

# Uninstall keeps the startup file's mode, and a failed write leaves the file whole.
home="$(fresh)"
for i in $(seq 1 60); do echo "alias a$i='echo $i'"; done >"$home/.zshrc"
chmod 640 "$home/.zshrc"
run "$home" /bin/zsh --path
cp "$home/.zshrc" "$fixture/zshrc.before"
env -i HOME="$home" SHELL=/bin/zsh PATH=/usr/bin:/bin TMPDIR="$fixture" \
  /bin/bash -c 'trap "" XFSZ; ulimit -f 1; exec /bin/bash "$1" --uninstall' _ "$root/install.sh" \
  </dev/null >"$fixture/output" 2>&1 || true
cmp -s "$home/.zshrc" "$fixture/zshrc.before" || fail 'failed write during uninstall changed .zshrc'
grep -q '^Could not update' "$fixture/output" || fail 'failed write during uninstall was not reported'
[ -z "$(find "$home" -maxdepth 1 -name '.freespace.*')" ] || fail 'failed write left a temp file behind'
run "$home" /bin/zsh --uninstall
[ "$(grep -c . "$home/.zshrc")" = 60 ] || fail 'uninstall did not leave the 60 other lines'
[ "$(stat -f %Lp "$home/.zshrc")" = 640 ] || fail "uninstall changed the mode to $(stat -f %Lp "$home/.zshrc")"

# No terminal and no option: does not wait, changes nothing, and says how to add it.
home="$(fresh)"
run "$home" /bin/zsh
[ ! -e "$home/.zshrc" ] || fail 'no terminal: wrote .zshrc without being asked to'
grep -q 'with --path' "$fixture/output" || fail 'no terminal: did not mention --path'
grep -q '^linked ~/.local/bin/freespace$' "$fixture/output" || fail 'no terminal: command not linked'

# --no-path, already on PATH, or an unknown shell: no startup file is touched.
home="$(fresh)"
run "$home" /bin/zsh --no-path
[ ! -e "$home/.zshrc" ] || fail 'wrote .zshrc with --no-path'
grep -q 'to your PATH' "$fixture/output" || fail 'no PATH hint with --no-path'
TEST_PATH="$home/.local/bin:/usr/bin:/bin" run "$home" /bin/zsh --path
[ ! -e "$home/.zshrc" ] || fail 'wrote .zshrc although the folder was on PATH'
run "$home" /bin/tcsh --path
[ -z "$(find "$home" -maxdepth 1 -name '.*' -type f)" ] || fail 'tcsh: wrote a startup file'
grep -q 'to your PATH' "$fixture/output" || fail 'tcsh: no PATH hint'

# With a terminal: the question, answered the way a person would.
if ! command -v expect >/dev/null; then
  echo 'install-path: ok (expect not found, skipped the terminal prompt tests)'
  exit 0
fi
cat >"$fixture/answer.exp" <<'EXP'
set timeout 30
spawn -noecho /bin/bash -c $env(CMD)
expect {
  -exact {[Y/n] } { send -- "$env(ANSWER)\r"; exp_continue }
  timeout { puts TIMEOUT; exit 1 }
  eof
}
EXP

# ask HOME ANSWER [CMD [VAR=value...]]: runs CMD (install.sh by default) in a terminal
# and types ANSWER at the prompt if it comes.
ask() {
  local home="$1" answer="$2" cmd="${3:-exec /bin/bash \"\$INSTALL\"}"
  shift 3 2>/dev/null || shift $#
  env -i HOME="$home" SHELL=/bin/zsh PATH=/usr/bin:/bin TMPDIR="$fixture" INSTALL="$root/install.sh" \
    ANSWER="$answer" CMD="$cmd" "$@" expect "$fixture/answer.exp" >"$fixture/output" 2>&1 ||
    fail "expect run failed: $(cat "$fixture/output")"
}
asked() { grep -qF '[Y/n]' "$fixture/output"; }

home="$(fresh)"
ask "$home" y
asked || fail 'terminal: did not ask'
grep -qF "$mark" "$home/.zshrc" || fail 'terminal: yes did not add the line'

home="$(fresh)"
ask "$home" ''
grep -qF "$mark" "$home/.zshrc" || fail 'terminal: Enter did not add the line'

home="$(fresh)"
ask "$home" n
asked || fail 'terminal: did not ask before no'
[ ! -e "$home/.zshrc" ] || fail 'terminal: no still wrote .zshrc'

# Piped from curl, stdin is the script, so the answer has to come from the terminal.
home="$(fresh)"
ask "$home" y 'exec /bin/bash "$INSTALL" </dev/null'
grep -qF "$mark" "$home/.zshrc" || fail 'terminal: answer not read from the terminal when stdin is not one'

home="$(fresh)"
ask "$home" y 'exec /bin/bash "$INSTALL" --no-path'
! asked || fail 'terminal: asked with --no-path'
[ ! -e "$home/.zshrc" ] || fail 'terminal: wrote .zshrc with --no-path'

home="$(fresh)"
ask "$home" y 'exec /bin/bash "$INSTALL" --path'
! asked || fail 'terminal: asked with --path'
grep -qF "$mark" "$home/.zshrc" || fail 'terminal: --path did not add the line'

home="$(fresh)"
ask "$home" y 'exec /bin/bash "$INSTALL"' CI=true
! asked || fail 'terminal: asked in CI'
[ ! -e "$home/.zshrc" ] || fail 'terminal: wrote .zshrc in CI'

echo 'install-path: ok'
