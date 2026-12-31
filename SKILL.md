---
name: odoo-local-test
description: Use right after editing an Odoo custom module (any version 14–20) to verify it locally — upgrade/install it on a local database, run its tests, or start the server for manual checks. Use whenever the user says "test it", "upgrade the module", "run odoo", "جرب", "اعمل تيست", "اختبر الموديول", "شغل التست", "رقّي الموديول", "ثبت الموديول", "شغل السيرفر", "وقف السيرفر", or after you finish a code change in an Odoo addon (especially under ~/GlobalOdoo-Complete/PROJECT). Gives a short PASS/FAIL summary instead of the full Odoo log, and never searches the Odoo core source.
license: MIT
---

# Odoo Local Test

One script does the whole local check and prints **only** the verdict, test
counts, errors/tracebacks and warnings that mention the module. The full log
is saved to a unique file you read only when needed.

```sh
SCRIPT=odoo-test   # on PATH after install.sh; otherwise scripts/odoo-test.sh next to this file
```

## Customer repository isolation (all customers and versions)

- Before testing, record the customer repo's `git status --short --untracked-files=all`.
  Preserve all existing staged, unstaged and untracked work.
- Run from a private directory outside every customer repository, e.g.
  `mktemp -d /tmp/odoo-test.XXXXXXXX`. Copy the current project addons there
  without Git metadata, including relevant uncommitted task changes. Use
  `--project` with the copy and verify the effective paths with `--info`.
  Do not load customer code from the original checkout during tests.
- Use only an isolated local test DB for the intended project and version.
  Verify the target even when remembered. Follow the DB safety rules below.
- Keep test helpers, fixtures, temporary addons, caches, logs, exports and
  generated PDFs outside all customer repos. Never add test files to the
  customer repo or edit its `.gitignore` unless explicitly requested.
- If a commit or push is requested, include only the requested task changes.
  Review the staged diff and exclude unrelated work and local test artifacts.
- After testing and after any requested commit or push, check Git status again.
  Verify no test residue remains. Move only your own accidental test outputs
  outside the repo. Preserve and report unrelated changes, never reset or clean
  the user's work to obtain a clean status.

## Environment checks

On a new machine run `odoo-test --doctor --offline` for discovered paths,
or `odoo-test --doctor -v 19` to include a local PostgreSQL probe for one
version. These checks do not run module tests.

## Token rules (most important)

1. **Do not explore the Odoo core** (`~/odooNN/odoo`, `~/odooNN/addons`,
   enterprise). No `grep -r`, `find`, or reading core files to "understand" a
   test run. The script already detects paths, venv, config, addons and DB.
2. **Do not run `odoo-bin` by hand** and do not `cat` the full log. Run the
   script; its summary is enough in most cases.
3. On FAIL, read only what the summary points at: the module file/line in the
   traceback. Open the full log with `grep -n -A30 "Traceback" LOG | head -80`
   only if the trimmed summary is not enough.
4. Look into a core file **only** if the traceback's last frame is in core and
   the cause is still unclear — then read just that function (`sed -n 'A,Bp'`),
   never the whole file.
5. Fix → re-run the same command. Do not re-discover paths, DBs or versions
   between runs: the DB is remembered per project + version + module.
6. Use `--info` if you need to see the detected environment instead of manual
   checks (`--info` does not run Odoo).

## Usage

```sh
$SCRIPT MODULE -d DB            # first time for this module (DB is remembered)
$SCRIPT MODULE                  # later runs (auto-detects project/version/DB)
```

Default mode: `test` if the module has `def test_*` in `tests/*.py` or
`tests.py`, otherwise `upgrade`. It uses `-u` when the module is installed in
that DB and `-i` when it is not.

| Need | Command |
|------|---------|
| upgrade / install only (no tests) | `$SCRIPT MODULE -m upgrade` / `-m install` |
| run all module tests | `$SCRIPT MODULE -m test` |
| one test class | `$SCRIPT MODULE -c TestClass` |
| one test method (class auto-detected) | `$SCRIPT MODULE --method test_name` |
| custom tags | `$SCRIPT MODULE -m test -t /MODULE:TestClass` |
| module outside addons_path | `$SCRIPT MODULE -a /path/to/parent_dir -d DB` |
| isolated project copy | `$SCRIPT MODULE --project "$PROJECT_COPY" -d "$TEST_DB"` |
| force/choose version | `$SCRIPT MODULE -v 18` |
| inspect detection only | `$SCRIPT MODULE --info` |
| list databases | `$SCRIPT x --list-dbs -v 19` |
| start server for UI check | `$SCRIPT MODULE -m run` (background, prints URL) |
| stop that server | `$SCRIPT MODULE -m stop` |
| show the command only | `$SCRIPT MODULE --dry-run` |
| allow manifest/version mismatch | `$SCRIPT MODULE -v N --allow-version-mismatch` (avoid) |

## How it resolves things (so you don't have to)

- **Odoo roots**: `~/odoo16` … `~/odoo20` (override with `ODOO_ROOT_N`).
  Config `~/odooN/odoo.conf`; Python is the first existing of
  `~/odooN/.venv/bin/python`, `.venv1`, `venv` (`.venv` is preferred).
  Each run verifies `odoo/release.py` matches the requested release.
- **Enterprise**: auto-detected per version (`~/enterprise-17.0` …,
  `~/odoo16-enterprise`, `~/enterprise20`) and reported as available /
  NOT AVAILABLE / not in addons_path. An empty folder is NOT AVAILABLE.
- **Custom addons**: `~/custom_addons/odooNN` when present.
- **Projects**: `~/GlobalOdoo-Complete/PROJECT` (override
  `ODOO_PROJECTS_ROOT`). When the cwd or `--project` is inside a project, the
  module is located within that project (direct folder, `addons/`, nested
  sub-addons folders), its containing addons parent(s) are **prepended to
  addons_path at runtime only** via a private temp config — `odoo.conf` is
  never modified. Duplicate copies in one project are refused; the whole
  projects root is never used as a project and versions/projects are never
  mixed.
- **Module dir**: `./MODULE`, the current dir, `-a DIR`, project folder, or an
  `addons_path` entry (from each `odoo.conf`) containing
  `MODULE/__manifest__.py`. Only manifest lookups — no source scans. If the
  module exists in several versions and no `-v` is given, it lists them and
  stops — re-run with the right `-v`.
- **Version**: `-v` > manifest `version` prefix (`19.0.x` → 19) > the config
  where the module was found. A manifest version conflict with `-v` is
  refused unless `--allow-version-mismatch` is passed.
- **Dependencies**: `depends` is read from the manifest and every dependency
  must exist in the effective addons_path (fail preflight with exit 2 if not).
- **DB**: `-d` > memory for project + Odoo version + module (existing
  4-column `dbs.tsv` rows stay compatible). If none, it prints available DBs
  and stops — ask the user; do not touch customer/production DBs. The script
  refuses DBs belonging to another Odoo major version.
- **Ports**: test/upgrade/install default to `18000 + VER` (18016–18020);
  `run` defaults to the `odoo.conf` `http_port` (8016–8020). Odoo binds
  `127.0.0.1` only. A busy port fails preflight with exit 2 and never stops
  an unrelated process; use `-p PORT` to pick another free port.
- **Odoo 19/20**: the script invokes `odoo-bin server ...`; 16–18 use
  `odoo-bin ...` directly.
- **Logs/config**: `odoo.conf` is copied to a private `chmod 600` temp config
  without `logfile`/old `addons_path`/`http_interface`, and deleted on exit
  or failure (kept only while a skill `run` server is alive, removed on stop).
  Passwords are never printed.

## Reading the result

```
odoo 19 | db=sample_project_test | module=my_module (installed→-u) | mode=test
dir: ~/GlobalOdoo-Complete/sample_project/my_module
project: ~/GlobalOdoo-Complete/sample_project
tags: /my_module
port: 18019
RESULT: PASS  (exit=0, 15s, errors=0, tracebacks=0, warnings=99 [52 from my_module], test-failures=0)
tests: 0 failed, 0 error(s) of 7 tests
duration: 15s
TESTS: PASS
log: ~/.cache/odoo-local-test/logs/my_module-v19-test-....log
```

- `PASS` = Odoo exited 0, the **same-run** captured log has no
  ERROR/CRITICAL/Traceback/test failure, and (in test mode) a verified
  `odoo.tests.result` line with at least 1 test. Report it in one line.
- Explicit `-m test` with 0 tests / nonexistent tag / nonexistent class is
  FAIL (`TESTS: FAIL`, reason `no tests ran (0 tests)`), never a false PASS.
- `-m upgrade`/`-m install` on a module without tests prints
  `UPGRADE: PASS` (or `INSTALL: PASS`) and `TESTS: NOT AVAILABLE`.
- `FAIL` = a trimmed `details` block follows with error lines and tracebacks.
  Detected failures include Traceback, ERROR/CRITICAL, module load/ignored
  module, missing dependency/import, XML/Python errors, AccessError,
  ValidationError, DB connection failure, test failures and missing test
  count. Fix the module code and re-run.
- Exit codes: `0` PASS / RUNNING / stopped, `1` test/run FAIL, `2`
  usage/preflight error.
- `~/.cache/odoo-local-test/logs/last.log` always points to the latest log;
  every run keeps its own unique log file.

## Long runs

A test run on a big DB can take several minutes. If the agent's tool has a
timeout, run the script in the background and wait for it to finish instead
of polling the log.

## Safety

- Never edit Odoo core/enterprise source, customer project business files,
  or base `odoo.conf`. All extra addons path and config changes are isolated
  in the private temp config for one run.
- Never drop, rename or restore databases and never use production/customer
  DBs. Isolated test DBs (`odoo_skill_test_16..20`) may only be created when
  missing, owned by that version's DB user, and only for isolated verification. Never reuse a project database for another project.
- `-m run` starts a server marked with `ODOO_LOCAL_TEST_MANAGED=1` and a
  per-module/version/project pid+meta file. `-m stop` verifies the pid's
  environment/cmdline and meta before sending TERM/KILL. Never use
  `killall`/`pkill`; never stop an unrelated Odoo server.
- Do not claim skill discovery in ChatGPT Desktop unless verified from inside
  a Desktop session (CLI symlinks alone do not prove in-app discovery).
