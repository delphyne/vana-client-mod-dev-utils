#!/usr/bin/env bash
# The globals the mod's Lua files read or write must be vana-client's API or Lua's standard library. Anything else is a slip:
# usually a local used above the line that declares it, which Lua then reads as an undefined global (nil).
#
#   tools/check-globals.sh [luac]
set -euo pipefail
LUAC="${1:-luac}"
cd "$(dirname "$0")/.."
ALLOWED=" hud math settings game storage pcall ipairs pairs chat clock ui tonumber tostring string input events binds
 type table res packets os commands client select error print next require timer mods log audio json fs
 actions sleep sleep_frames wait_until "
ALLOWED=" $(echo $ALLOWED) " # one space between names, the line breaks included
bad=0
for file in init.lua cutscenes.lua audiotest.lua spritetest.lua; do
  for name in $("$LUAC" -l -l -p "$file" | grep -E '(GET|SET)TABUP.*_ENV "' | grep -o '_ENV "[A-Za-z_][A-Za-z_0-9]*"' \
                | sed 's/_ENV "\(.*\)"/\1/' | sort -u); do
    case "$ALLOWED" in
      *" $name "*) ;;
      *) echo "$file: global '$name' is not vana-client's API or Lua's: a local used before it is declared?" >&2; bad=1 ;;
    esac
  done
done
[ "$bad" = 0 ] && echo "init.lua, cutscenes.lua, audiotest.lua, spritetest.lua: globals ok"
exit "$bad"
