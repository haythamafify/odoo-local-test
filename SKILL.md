---
name: odoo-local-test
description: Use right after editing an Odoo custom module (any version 14–20) to verify it locally — upgrade/install it on a local database, run its tests, or start the server for manual checks. Use whenever the user says "test it", "upgrade the module", "run odoo", "جرب", "اعمل تيست", "رقّي الموديول", or after you finish a code change in an Odoo addon. Gives a short PASS/FAIL summary instead of the full Odoo log, and never searches the Odoo core source.
license: MIT
---

# Odoo Local Test

One script does the whole local check and prints **only** the verdict, test
counts, errors/tracebacks and warnings that mention the module. The full log
is saved to a file you read only when needed.

```sh
SCRIPT=odoo-test   # on PATH after install.sh; otherwise use scripts/odoo-test.sh next to this file
```

## Token rules (most important)

1. **Do not explore the Odoo core** (`~/odooNN/odoo`, `~/odooNN/addons`,
   enterprise). No `grep -r`, `find`, or reading core files to "understand" a
   test run. The script already knows the paths, venv, config and DB.
2. **Do not run `odoo-bin` by hand** and do not `cat` the full log. Run the
   script; its summary is enough in most cases.
3. On FAIL, read only what the summary points at: the module file/line in the
   traceback. Open the full log with `grep -n -A30 "Traceback" LOG | head -80`
   only if the trimmed summary is not enough.
4. Look into a core file **only** if the traceback's last frame is in core and
   the cause is still unclear — then read just that function (`sed -n 'A,Bp'`),
   never the whole file.
5. Fix → re-run the same command. Do not re-discover paths, DBs or versions
   between runs: the DB is remembered per module.

## Usage

```sh
$SCRIPT MODULE -d DB            # first time for this module (DB is remembered)
$SCRIPT MODULE                  # later runs
```

Default mode: `test` if the module has a `tests/` folder, otherwise `upgrade`.
It uses `-u` when the module is installed in that DB and `-i` when it is not.

| Need | Command |
|------|---------|
| upgrade only (no tests) | `$SCRIPT MODULE -m upgrade` |
| run the tests | `$SCRIPT MODULE -m test` |
| one test class / method | `$SCRIPT MODULE -t /MODULE:TestClass.test_method` |
| module outside addons_path | `$SCRIPT MODULE -a /path/to/parent_dir -d DB` |
| force a version | `$SCRIPT MODULE -v 18` |
| list databases | `$SCRIPT x --list-dbs -v 19` |
| start server for UI check | `$SCRIPT MODULE -m run` (runs in background, prints URL) |
| stop that server | `$SCRIPT MODULE -m stop` |
| show the command only | `$SCRIPT MODULE --dry-run` |

## How it resolves things (so you don't have to)

- **Module dir**: `./MODULE`, the current dir, `-a DIR`, or the first
  `addons_path` entry (from each `~/odooNN/odoo.conf`) that contains
  `MODULE/__manifest__.py`. Only manifest lookups — no source scans.
  With `-v N` only that version's `addons_path` is searched. If the module
  exists in several versions and no `-v` is given, the script lists them and
  stops — re-run with the right `-v`.
- **Version**: `-v` > manifest `version` prefix (`19.0.x` → 19) > the config
  where the module was found.
- **Python**: `~/odooNN/.venv1`, `.venv`, then `venv` (first that exists);
  override in `~/.config/odoo-local-test/config` with `ODOO_PY_16=...`.
- **addons_path**: the module's parent dir (and `-a`) are added automatically
  if `odoo.conf` doesn't include them.
- **DB**: `-d` > last DB used for this module+version. If none, it prints the
  available DBs and stops — ask the user which one; never create a database.
- **Port**: test/upgrade runs use port `18000+N` so they don't clash with a
  dev server already running on the normal port.

## Reading the result

```
RESULT: PASS  (exit=0, 41s, errors=0, warnings=3 [0 from my_module], test-failures=0)
tests: 0 failed, 0 error(s) of 10 tests when loading database 'my_db'
log: ~/.cache/odoo-local-test/logs/my_module-test-....log
```

- `PASS` = Odoo exited 0 and logged no ERROR/CRITICAL. Report it in one line.
- `FAIL` = a trimmed `details` block follows with the error lines and their
  tracebacks. Fix the module code and re-run.
- `WARN: no tests ran` = the upgrade worked but nothing was tested. Do not
  report it as "tests pass"; check `tests/__init__.py` and the tags.
- `~/.cache/odoo-local-test/logs/last.log` always points to the latest log.

## Long runs

A test run on a big DB can take several minutes. If the agent's tool has a
timeout, run the script in the background and wait for it to finish instead
of polling the log.

## Safety

- Never drop, create or restore databases; never run on a DB the user didn't
  name or that wasn't remembered for this module.
- `-m run` kills only the server this script started for that module.
