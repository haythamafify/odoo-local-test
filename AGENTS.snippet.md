## Testing Odoo modules locally

After changing an Odoo module, verify it with the `odoo-test` command — do not
run `odoo-bin` yourself and do not search the Odoo core source:

- `odoo-test MODULE -d DB` (first time; the DB is remembered) / `odoo-test MODULE`
- `-m upgrade` upgrade only · `-m run` start server in background · `-m stop`
- `-t /MODULE:TestClass.test_x` one test · `odoo-test x --list-dbs -v 19`

It prints `RESULT: PASS|FAIL` plus only the errors/tracebacks. On FAIL, fix the
file/line from the traceback and re-run. Read the full log (path printed) only
if the summary is not enough. Never create or drop databases.
