# odoo-local-test

Agent skill (Claude Code / OpenCode / Codex / …) to test an Odoo module locally
right after editing it — upgrade/install, run its tests, or start the server —
and get a **short PASS/FAIL summary** instead of thousands of log lines. The
agent never needs to search the Odoo core source, so it spends far fewer tokens.

سكيل لتجربة موديول أودو لوكال بعد تعديل الكود: ترقية/تثبيت، تشغيل التستات، أو
تشغيل السيرفر — ويطلع ملخص قصير (PASS/FAIL + الأخطاء بس) بدل اللوج كله، ومن غير
ما الـ agent يدوّر في سورس أودو. يدعم Odoo 16–20، مشاريع `~/GlobalOdoo-Complete`،
قواعد بيانات معزولة، اكتشاف الإصدار/venv/conf/addons تلقائيًا، وفحص المنافذ
والاعتماديات قبل التشغيل.

## Install (v2.0.0)

Use Bash on Linux with Python 3 and an existing Odoo checkout per version.
Install the PostgreSQL client for database checks. Installation links the tools
and runs offline discovery only. It does not install Odoo or create databases.

```sh
git clone https://github.com/haythamafify/odoo-local-test.git ~/odoo-local-test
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

## Check a new machine

```bash
odoo-test --doctor --offline   # paths, release, Python and common imports
odoo-test --doctor -v 19       # also run SELECT 1 on local postgres
odoo-test --doctor             # all detected installations
```

Detection uses `$HOME/odooN` and the installation paths in the local
config. For other layouts copy `config.example` to
`~/.config/odoo-local-test/config` and set the relevant overrides.
This file is sourced by Bash. Keep it trusted and outside Git.
Enterprise and custom directories are optional. Their presence alone does
not add them to addons_path. A failed local database probe or a remote
host skipped by the online check returns a nonzero exit code.

بعد التثبيت بيتم فحص المسارات تلقائيًا بدون الاتصال بقاعدة البيانات.
استخدم `odoo-test --doctor` لفحص الاتصال المحلي أيضًا.

It only links into tools that are installed, never overwrites a real folder,
and `./install.sh --remove` undoes it. Update everywhere with `git pull` (the
links point at this one clone). `./install.sh --dry-run` previews.

Tools without skill support (Aider, plain chat): paste the snippet from
[`AGENTS.snippet.md`](AGENTS.snippet.md) into the project's `AGENTS.md` /
`CLAUDE.md` / `.cursorrules`. ChatGPT Desktop skill discovery is not verified
by `install.sh`; check from inside a Desktop session before claiming it.

Expected layout (override in `~/.config/odoo-local-test/config`, see `config.example`):

```
~/odoo16 … ~/odoo20/
  odoo-bin
  odoo.conf          # addons_path, db_user, db_password, http_port
  .venv/bin/python   # preferred (.venv1 / venv kept as fallbacks)
~/enterprise-17.0 … ~/enterprise-19.0, ~/enterprise20, ~/odoo16-enterprise (optional)
~/custom_addons/odoo16 … odoo20 (optional)
~/GlobalOdoo-Complete/<project>/… (tested in place, conf is never edited)
```

Ports: dev servers use `http_port` from `odoo.conf` (8016–8020); isolated
install/upgrade/test runs default to `18000 + VER` (18016–18020) and bind
`127.0.0.1` only. Ports are checked before launch.

## Use

```sh
odoo-test my_module -d my_db                 # first time (DB remembered per project+version+module)
odoo-test my_module                          # next runs (project/version/DB auto-detected)
odoo-test my_module -m upgrade               # upgrade/install only
odoo-test my_module -m test                  # all module tests
odoo-test my_module -c TestClass             # one test class
odoo-test my_module --method test_name       # one test method (class auto-detected)
odoo-test my_module --info                   # show detected environment/module/tags
odoo-test my_module --project ~/GlobalOdoo-Complete/sample_project
odoo-test my_module -m run                   # background server, prints URL
odoo-test my_module -m stop
odoo-test x --list-dbs -v 19
```

Project modules are tested **in place**: the script prepends the project /
sub-addons parent folder to `addons_path` only at runtime through a private
temp config, detects duplicate module copies, and refuses to mix versions or
the whole projects root. Isolated test DBs `odoo_skill_test_16..20` are used
for smoke verification only; never touch customer/production DBs.

Example output:

```
odoo 19 | db=my_db | module=my_module (installed→-u) | mode=test
RESULT: PASS  (exit=0, 41s, errors=0, warnings=3 [0 from my_module], test-failures=0)
tests: 0 failed, 0 error(s) of 10 tests
duration: 41s
TESTS: PASS
log: ~/.cache/odoo-local-test/logs/my_module-v19-test-20261220-091924.log
```

On failure the error lines and their tracebacks are printed (trimmed to 60
lines). A test run with 0 tests or a nonexistent test tag is FAIL. A module
without tests upgraded via `-m upgrade` prints `UPGRADE: PASS` and
`TESTS: NOT AVAILABLE`. Exit codes: 0 PASS/RUNNING/stopped, 1 FAIL, 2
usage/preflight error.

## License

MIT
