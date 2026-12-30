#!/usr/bin/env bash
# Isolated discovery tests. Never connects to a real database.
set -euo pipefail
base="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/another developer"
export XDG_CACHE_HOME="$tmp/cache" XDG_CONFIG_HOME="$tmp/config"
mkdir -p "$HOME/.codex" "$tmp/bin" "$XDG_CONFIG_HOME/odoo-local-test"
export PATH="$tmp/bin:$PATH"
if "$base/scripts/odoo-test.sh" --doctor --offline >/dev/null 2>&1; then exit 1; fi
root="$HOME/odoo19"
mkdir -p "$root/odoo" "$root/.venv1/bin"
touch "$root/odoo-bin"
echo 'version_info = (19, 0)' > "$root/odoo/release.py"
echo 'db_password = FAKE_SECRET' > "$root/odoo.conf"
printf '#!/bin/sh\necho 3.12\n' > "$root/.venv1/bin/python"
cat > "$tmp/bin/psql" <<'MOCK'
#!/bin/bash
touch "$HOME/probed"
[[ "$*" == *'select 1'* ]] && echo 1
MOCK
chmod +x "$tmp/bin/psql" "$root/.venv1/bin/python"
bash "$base/install.sh" > "$tmp/output"
grep -Fq "$root/.venv1/bin/python" "$tmp/output"
test -L "$HOME/.codex/skills/odoo-local-test"
test ! -e "$HOME/probed"
cmd="$HOME/.local/bin/odoo-test"
"$cmd" --doctor -v 19 > "$tmp/output"
grep -q 'SELECT 1 OK' "$tmp/output"
! grep -q FAKE_SECRET "$tmp/output"
test -f "$HOME/probed"
mv "$root" "$HOME/custom layout"
echo 'ODOO_ROOT_19="$HOME/custom layout"' > "$XDG_CONFIG_HOME/odoo-local-test/config"
"$cmd" --doctor --offline > "$tmp/output"
grep -Fq "$HOME/custom layout" "$tmp/output"
echo 'db_host = example.invalid' >> "$HOME/custom layout/odoo.conf"
rm "$HOME/probed"
if "$cmd" --doctor > "$tmp/output"; then exit 1; fi
test ! -e "$HOME/probed"
bash "$base/install.sh" --remove >/dev/null
test ! -L "$cmd"
echo 'doctor and installer tests passed'
