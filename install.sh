#!/usr/bin/env bash
# install.sh — link this skill into every AI coding tool found on this machine,
# and put an `odoo-test` command on PATH so any agent (or you) can call it.
#
#   ./install.sh            install / refresh links
#   ./install.sh --dry-run  show what would be done
#   ./install.sh --remove   remove the links this script created
set -euo pipefail

NAME=odoo-local-test
SRC="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
DRY=0 REMOVE=0
case "${1:-}" in --dry-run) DRY=1;; --remove) REMOVE=1;; "") ;; *) echo "usage: $0 [--dry-run|--remove]"; exit 2;; esac

# "tool-home|skills-dir" — the skills dir is used only if the tool's home exists.
TARGETS=(
  "$HOME/.agents|$HOME/.agents/skills"                         # shared standard (Codex, Copilot, OpenCode, Amp…)
  "$HOME/.claude|$HOME/.claude/skills"                         # Claude Code
  "$HOME/.config/opencode|$HOME/.config/opencode/skills"       # OpenCode
  "$HOME/.opencode|$HOME/.config/opencode/skills"
  "$HOME/.codex|$HOME/.codex/skills"                           # OpenAI Codex CLI
  "$HOME/.copilot|$HOME/.copilot/skills"                       # GitHub Copilot CLI
  "$HOME/.gemini|$HOME/.gemini/skills"                         # Gemini CLI
  "$HOME/.gemini/antigravity|$HOME/.gemini/antigravity/skills" # Google Antigravity (agy)
  "$HOME/.commandcode|$HOME/.commandcode/skills"               # Command Code
  "$HOME/.cursor|$HOME/.cursor/skills"                         # Cursor
  "$HOME/.codeium/windsurf|$HOME/.codeium/windsurf/skills"     # Windsurf
  "$HOME/.kimi|$HOME/.kimi/skills"                             # Kimi CLI
  "$HOME/.qoder|$HOME/.qoder/skills"                           # Qoder
  "$HOME/.factory|$HOME/.factory/skills"                       # Factory Droid
)

run() { if [ "$DRY" = 1 ]; then echo "  would: $*"; else "$@"; fi; }

link() { # link SRC DEST — never overwrite something that isn't our own link
  local dest="$2"
  if [ -L "$dest" ]; then
    [ "$(readlink -f "$dest")" = "$(readlink -f "$1")" ] && { echo "  ok     $dest"; return; }
    run ln -sfn "$1" "$dest"; echo "  relink $dest"
  elif [ -e "$dest" ]; then
    echo "  SKIP   $dest (exists and is not a link — remove it yourself)"
  else
    run mkdir -p "$(dirname "$dest")"; run ln -s "$1" "$dest"; echo "  link   $dest"
  fi
}

unlink_ours() {
  [ -L "$1" ] && [ "$(readlink -f "$1")" = "$(readlink -f "$2")" ] && { run rm "$1"; echo "  removed $1"; }
  return 0
}

if [ "$REMOVE" = 0 ] && [ ! -x "$SRC/scripts/odoo-test.sh" ]; then run chmod +x "$SRC/scripts/odoo-test.sh"; fi
done_dirs=" "
echo "skill: $SRC"
for t in "${TARGETS[@]}"; do
  home="${t%%|*}" dir="${t#*|}"
  [ -d "$home" ] || continue
  case "$done_dirs" in *" $dir "*) continue;; esac
  done_dirs="$done_dirs$dir "
  if [ "$REMOVE" = 1 ]; then unlink_ours "$dir/$NAME" "$SRC"; else link "$SRC" "$dir/$NAME"; fi
done

BIN="$HOME/.local/bin/odoo-test"
if [ "$REMOVE" = 1 ]; then unlink_ours "$BIN" "$SRC/scripts/odoo-test.sh"
else
  link "$SRC/scripts/odoo-test.sh" "$BIN"
  case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) echo "  note: add ~/.local/bin to PATH to use 'odoo-test' directly";; esac
fi
if [ "$DRY" = 0 ] && [ "$REMOVE" = 0 ]; then
  echo "Local Odoo discovery (offline):"
  "$SRC/scripts/odoo-test.sh" --doctor --offline ||
    echo "Check the installation paths in config.example, then run odoo-test --doctor." >&2
fi
echo "done."
