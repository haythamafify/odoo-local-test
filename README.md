# odoo-local-test

Agent skill (Claude Code / OpenCode) to test an Odoo module locally right after
editing it — upgrade/install, run its tests, or start the server — and get a
**short PASS/FAIL summary** instead of thousands of log lines. The agent never
needs to search the Odoo core source, so it spends far fewer tokens.

سكيل لتجربة موديول أودو لوكال بعد تعديل الكود: ترقية/تثبيت، تشغيل التستات، أو
تشغيل السيرفر — ويطلع ملخص قصير (PASS/FAIL + الأخطاء بس) بدل اللوج كله، ومن غير
ما الـ agent يدوّر في سورس أودو.

## Install (all AI tools)

```sh
git clone git@github.com:haythamafify/odoo-local-test.git ~/odoo-local-test
~/odoo-local-test/install.sh
```

`install.sh` symlinks the skill into every tool it finds on the machine and
adds an `odoo-test` command to `~/.local/bin`:

| Tool | Skills dir |
|------|------------|
| shared standard (Codex, Copilot, OpenCode, …) | `~/.agents/skills` |
| Claude Code | `~/.claude/skills` |
| OpenCode | `~/.config/opencode/skills` |
| Codex CLI | `~/.codex/skills` |
| GitHub Copilot CLI | `~/.copilot/skills` |
| Gemini CLI | `~/.gemini/skills` |
| Antigravity (agy) | `~/.gemini/antigravity/skills` |
| Command Code | `~/.commandcode/skills` |
| Cursor | `~/.cursor/skills` |
| Windsurf | `~/.codeium/windsurf/skills` |
| Kimi / Qoder / Factory | `~/.kimi`, `~/.qoder`, `~/.factory` `/skills` |

It only links into tools that are installed, never overwrites a real folder,
and `./install.sh --remove` undoes it. Update everywhere with `git pull` (the
links point at this one clone). `./install.sh --dry-run` previews.

Tools without skill support (Aider, plain chat): paste the snippet from
[`AGENTS.snippet.md`](AGENTS.snippet.md) into the project's `AGENTS.md` /
`CLAUDE.md` / `.cursorrules`.

Expected layout (override in `~/.config/odoo-local-test/config`, see `config.example`):

```
~/odoo16 … ~/odoo20/
  odoo-bin
  odoo.conf          # addons_path, db_user, db_password, http_port
  .venv1 | .venv | venv
```

## Use

```sh
scripts/odoo-test.sh my_module -d my_db     # first time (DB remembered)
scripts/odoo-test.sh my_module              # next runs
scripts/odoo-test.sh my_module -m upgrade   # upgrade only
scripts/odoo-test.sh my_module -m run       # background server, prints URL
scripts/odoo-test.sh my_module -m stop
scripts/odoo-test.sh x --list-dbs -v 19
```

Example output:

```
odoo 19 | db=my_db | module=my_module (installed→-u) | mode=test
RESULT: PASS  (exit=0, 41s, errors=0, warnings=3 [0 from my_module], test-failures=0)
tests: 0 failed, 0 error(s) of 10 tests when loading database 'my_db'
log: ~/.cache/odoo-local-test/logs/my_module-test-20261220-091924.log
```

On failure the error lines and their tracebacks are printed (trimmed to 60 lines).

## License

MIT
