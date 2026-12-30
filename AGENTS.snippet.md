## Testing Odoo modules locally

After changing an Odoo module, verify it with the `odoo-test` command — do not
run `odoo-bin` yourself and do not search the Odoo core source:

- `odoo-test MODULE -d DB` (first time; the DB is remembered) / `odoo-test MODULE`
- `-m upgrade` upgrade only · `-m test` tests · `-m run` start server in background · `-m stop`
- `-c TestClass` or `--method test_x` one test · `--info` detection only
- `-t /MODULE:TestClass.test_x` custom tags · `odoo-test x --list-dbs -v 19`

Project modules under `~/GlobalOdoo-Complete/<project>` are detected and tested
in place without editing `odoo.conf`. It prints `RESULT: PASS|FAIL` plus only
the errors/tracebacks. On FAIL, fix the file/line from the traceback and re-run.
Read the full log (path printed) only if the summary is not enough. Never touch
customer/production databases or create/drop databases unless the user
explicitly asks for an isolated test DB.
