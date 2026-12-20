# odoo-local-test

Agent skill (Claude Code / OpenCode) to test an Odoo module locally right after
editing it — upgrade/install, run its tests, or start the server — and get a
**short PASS/FAIL summary** instead of thousands of log lines. The agent never
needs to search the Odoo core source, so it spends far fewer tokens.

سكيل لتجربة موديول أودو لوكال بعد تعديل الكود: ترقية/تثبيت، تشغيل التستات، أو
تشغيل السيرفر — ويطلع ملخص قصير (PASS/FAIL + الأخطاء بس) بدل اللوج كله، ومن غير
ما الـ agent يدوّر في سورس أودو.

## Install

```sh
git clone git@github.com:haythamafify/odoo-local-test.git ~/odoo-local-test
ln -s ~/odoo-local-test ~/.claude/skills/odoo-local-test           # Claude Code
ln -s ~/odoo-local-test ~/.config/opencode/skills/odoo-local-test  # OpenCode (optional)
```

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
