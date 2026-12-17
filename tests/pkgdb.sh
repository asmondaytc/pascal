#!/usr/bin/env bash
# pkgdb and the Lite XL pascalkit plugin. Run from anywhere.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PKGDB="$ROOT/tools/pkgdb"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail=0

ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n%s\n' "$1" "${2:-}" >&2; fail=1; }

export PK_NO_GDBINIT=1

if command -v luac5.4 >/dev/null; then
  if luac5.4 -p "$ROOT/editor/lite-xl/pascalkit.lua"; then ok "plugin syntax"
  else bad "plugin syntax"; fi
else
  echo "skip plugin syntax (no luac5.4)"
fi
if command -v shellcheck >/dev/null; then
  if shellcheck "$PKGDB"; then ok "pkgdb shellcheck"
  else bad "pkgdb shellcheck"; fi
fi

# ---- a lone program ---------------------------------------------------------
cat > "$TMP/hello.pas" << 'EOF'
program hello;
begin
  writeln('before');
  writeln('after');
end.
EOF
out="$("$PKGDB" --build "$TMP/hello.pas" 2>"$TMP/hello.err")" || { bad "lone build" "$(cat "$TMP/hello.err")"; exit 1; }
bin="$(printf '%s\n' "$out" | sed -n 's/^pascalkit-built: //p')"
[[ -x "$bin" ]] && ok "lone build" || bad "lone build" "$out"
got="$("$bin")"
[[ "$got" == "before"$'\n'"after" ]] && ok "lone run" || bad "lone run" "$got"
path="$("$PKGDB" --out-path "$TMP/hello.pas")"
[[ "$path" == "$bin" ]] && ok "lone out-path" || bad "lone out-path" "$path"

# stop on the second writeln: "after" is the source line gdb prints, and the
# program has already printed "before"
gdo="$("$PKGDB" --batch -b 4 "$TMP/hello.pas" 2>&1)" || true
printf '%s\n' "$gdo" | grep -q 'Breakpoint' && printf '%s\n' "$gdo" | grep -q 'hello.pas:4' \
  && ok "gdb stops at a line" || bad "gdb stops at a line" "$gdo"
addr="$("$PKGDB" --addr "$bin" "$TMP/hello.pas:4")"
[[ "$addr" =~ ^0x[0-9a-fA-F]+[[:space:]]+$TMP/hello.pas:4$ ]] && ok "addr" || bad "addr" "$addr"

# ---- a compile error --------------------------------------------------------
cat > "$TMP/bad.pas" << 'EOF'
program bad;
{$mode objfpc}{$H+}
begin
  writeln(missing);
end.
EOF
set +e
"$PKGDB" --build "$TMP/bad.pas" >"$TMP/bad.out" 2>"$TMP/bad.err"
rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'bad.pas(4,.*Error: Identifier not found' "$TMP/bad.err" \
  && ok "lone error" || bad "lone error" "$(cat "$TMP/bad.err")"

cat > "$TMP/unitfile.pas" << 'EOF'
unit unitfile;
interface
implementation
end.
EOF
set +e
"$PKGDB" --build "$TMP/unitfile.pas" >"$TMP/unit.out" 2>"$TMP/unit.err"
rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'is a unit' "$TMP/unit.err" && ok "unit refused" || bad "unit refused" "$(cat "$TMP/unit.err")"

# ---- a pascalkit project ----------------------------------------------------
mkdir -p "$TMP/proj/src"
cat > "$TMP/proj/pascalkit" << 'EOF'
program = bin/hi
build = make
EOF
cat > "$TMP/proj/Makefile" << 'EOF'
all: bin/hi
bin/hi: src/hi.pas
	mkdir -p bin
	fpc -g -Mobjfpc -Sh -FEbin src/hi.pas
EOF
cat > "$TMP/proj/src/hi.pas" << 'EOF'
program hi;
begin
  writeln('from-project');
end.
EOF
out="$("$PKGDB" --build "$TMP/proj/src/hi.pas" 2>"$TMP/proj.err")" || { bad "project build" "$(cat "$TMP/proj.err")"; exit 1; }
pbin="$(printf '%s\n' "$out" | sed -n 's/^pascalkit-built: //p')"
[[ "$pbin" == "$TMP/proj/bin/hi" && -x "$pbin" ]] && ok "project build" || bad "project build" "$out"
[[ "$("$pbin")" == "from-project" ]] && ok "project run" || bad "project run" "$("$pbin")"
# a second build is up to date and still names the program
out2="$("$PKGDB" --build "$TMP/proj" 2>"$TMP/proj2.err")"
[[ "$(printf '%s\n' "$out2" | sed -n 's/^pascalkit-built: //p')" == "$pbin" ]] && ok "project up to date" || bad "project up to date" "$out2"
# debugging the executable does not need a rebuild; gdb can name the line
gdo="$("$PKGDB" --batch -b "$TMP/proj/src/hi.pas:3" "$pbin" 2>&1)" || true
printf '%s\n' "$gdo" | grep -q 'Breakpoint' && ok "gdb on a built program" || bad "gdb on a built program" "$gdo"

# ---- Makefile only, no pascalkit file ---------------------------------------
mkdir -p "$TMP/mk/src"
cat > "$TMP/mk/Makefile" << 'EOF'
all: src/hi
src/hi: src/hi.pas
	fpc -g -Mobjfpc -Sh src/hi.pas
EOF
cat > "$TMP/mk/src/hi.pas" << 'EOF'
program hi;
begin
  writeln('from-make');
end.
EOF
out="$("$PKGDB" --build "$TMP/mk" 2>"$TMP/mk.err")" || { bad "makefile build" "$(cat "$TMP/mk.err")"; exit 1; }
mbin="$(printf '%s\n' "$out" | sed -n 's/^pascalkit-built: //p')"
[[ -x "$mbin" && "$("$mbin")" == "from-make" ]] && ok "makefile build" || bad "makefile build" "$out / $(cat "$TMP/mk.err")"
set +e
"$PKGDB" --out-path "$TMP/mk" >"$TMP/mk.out" 2>"$TMP/mk.err2"
rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'pascalkit' "$TMP/mk.err2" && ok "makefile needs pascalkit for --out-path" \
  || bad "makefile needs pascalkit for --out-path" "$(cat "$TMP/mk.err2")"

# ---- this game --------------------------------------------------------------
gout="$("$PKGDB" --out-path "$ROOT")"
[[ "$gout" == "$ROOT/bin/iso" ]] && ok "game out-path" || bad "game out-path" "$gout"
"$PKGDB" --build "$ROOT" >"$TMP/game.out" 2>"$TMP/game.err" || { bad "game build" "$(tail -30 "$TMP/game.err")"; exit 1; }
gbin="$(sed -n 's/^pascalkit-built: //p' "$TMP/game.out")"
[[ "$gbin" == "$ROOT/bin/iso" && -x "$gbin" ]] && ok "game build" || bad "game build" "$(cat "$TMP/game.out")"
file -b "$gbin" | grep -q 'debug_info' && ok "game debug info" || bad "game debug info" "$(file -b "$gbin")"
gaddr="$("$PKGDB" --addr "$gbin" "$ROOT/src/iso.pas:1747")"
[[ "$gaddr" =~ ^0x[0-9a-fA-F]+ ]] && ok "game line address" || bad "game line address" "$gaddr"

# ---- Lite XL plugin ---------------------------------------------------------
LXAPP="$(ls "$HOME"/bin/LiteXL*.AppImage 2>/dev/null | head -1 || true)"
if [[ -n "$LXAPP" ]]; then
  mkdir -p "$TMP/lx/user/plugins" "$TMP/work"
  ( cd "$TMP/lx" && "$LXAPP" --appimage-extract >/dev/null 2>&1 )
  ln -s "$ROOT/editor/lite-xl/pascalkit.lua" "$TMP/lx/user/plugins/pascalkit.lua"
  if [[ -f "$HOME/development/nasmkit/editor/lite-xl/nasmkit.lua" ]]; then
    ln -s "$HOME/development/nasmkit/editor/lite-xl/nasmkit.lua" "$TMP/lx/user/plugins/nasmkit.lua"
  fi
  cp "$ROOT/tests/lite-xl/plugin_test.lua" "$TMP/lx/user/plugins/zz_pascalkit_test.lua"
  ( cd "$TMP/lx" && PASCALKIT_HOME="$ROOT" SDL_VIDEODRIVER=dummy \
      LITE_USERDIR="$TMP/lx/user" PK_WORKDIR="$TMP/work" PK_TEST_RESULT="$TMP/lx/result" \
      timeout -s KILL 90 "$TMP/lx/squashfs-root/usr/bin/lite-xl" >/dev/null 2>&1 ) || true
  if [[ -s "$TMP/lx/result" ]]; then
    while read -r name verdict detail; do
      [[ "$verdict" == ok ]] && ok "plugin: $name" || bad "plugin: $name" "$detail"
    done < "$TMP/lx/result"
  else
    bad "plugin: headless Lite XL" "no results"
  fi
else
  echo "skip Lite XL plugin (no ~/bin/LiteXL*.AppImage)"
fi

if [[ "$fail" -ne 0 ]]; then exit 1; fi
echo "all pkgdb checks passed"
