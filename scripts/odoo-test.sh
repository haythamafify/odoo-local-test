#!/usr/bin/env bash
# odoo-test.sh — upgrade/install/test an Odoo module locally and print a SHORT summary.
# The full log goes to a dedicated file; only errors, tracebacks and test results
# are printed, so an AI agent reading the output spends very few tokens.
#
# Usage:
#   odoo-test.sh MODULE [options]
#
# Options:
#   -d, --db DB          database (remembered per project+version+module)
#   -v, --version N      Odoo major version (16..20). Auto-detected from __manifest__.py
#   -m, --mode MODE      test | upgrade | install | run | stop   (default: test if tests exist, else upgrade)
#   -t, --tags TAGS      custom --test-tags (default: /MODULE)
#   -c, --class NAME     run only one test class  (tag: /MODULE:Class)
#       --method NAME    run only one test method (implies class; auto-detected if unique)
#   -a, --addons DIR     extra addons dir (added to addons_path for this run only)
#   --project DIR        project root (default: detected from cwd under ~/GlobalOdoo-Complete)
#   -p, --port PORT      http port (run default: odoo.conf http_port; test default: 18000+VER)
#       --list-dbs       list databases of that Odoo version and exit
#       --info           print auto-detected environment/module info and exit
#       --lines N        max summary lines (default 60)
#       --dry-run        print the command only
#       --allow-version-mismatch  allow manifest version != -v (not recommended)
#
# Environment / config (~/.config/odoo-local-test/config, sourced if present):
#   ODOO_ROOT_<N>    odoo source dir   (default: $HOME/odoo<N>)
#   ODOO_PY_<N>      python binary     (default: first of .venv .venv1 venv in ODOO_ROOT_<N>)
#   ODOO_CONF_<N>    config file       (default: $ODOO_ROOT_<N>/odoo.conf)
#   ODOO_ENTERPRISE_<N> enterprise dir (default: auto-detected standard path)
#   ODOO_PROJECTS_ROOT                 (default: $HOME/GlobalOdoo-Complete)

set -uo pipefail

CFG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/odoo-local-test"
STATE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/odoo-local-test"
RUN_DIR="$STATE_DIR/run"
LOGS_DIR="$STATE_DIR/logs"
mkdir -p "$LOGS_DIR" "$RUN_DIR"
chmod 700 "$RUN_DIR" 2>/dev/null || true
DB_MEMORY="$STATE_DIR/dbs.tsv"
touch "$DB_MEMORY"
[ -f "$CFG_DIR/config" ] && . "$CFG_DIR/config"

PROJECTS_ROOT="${ODOO_PROJECTS_ROOT:-$HOME/GlobalOdoo-Complete}"

port_status() {
  "$PY" - "$1" <<'PY'
import errno, socket, sys
try:
    port = int(sys.argv[1])
    if not 1 <= port <= 65535:
        raise ValueError
    with socket.socket() as sock:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.bind(("127.0.0.1", port))
except ValueError:
    print("invalid port")
except OSError as exc:
    print("IN USE" if exc.errno == errno.EADDRINUSE else f"unavailable: {exc.strerror}")
else:
    print("free")
PY
}

TMP_CONF=""
KEEP_TMP=0
cleanup_tmp_conf() {
  if [ "$KEEP_TMP" = 0 ] && [ -n "$TMP_CONF" ]; then
    rm -f "$TMP_CONF"
  fi
}
trap cleanup_tmp_conf EXIT

die() { echo "ERROR: $*" >&2; exit 2; }
warn() { echo "WARN: $*" >&2; }

usage() {
  cat <<'EOF'
Usage: odoo-test MODULE [options]
       odoo-test --doctor [-v N] [--offline]   check installations and local PostgreSQL

Options:
  -d, --db DB          database (remembered per project+version+module)
  -v, --version N      Odoo major version (16..20); auto-detected from __manifest__.py
  -m, --mode MODE      test | upgrade | install | run | stop
  -t, --tags TAGS      custom --test-tags (default: /MODULE)
  -c, --class NAME     run only one test class  (tag: /MODULE:Class)
      --method NAME    run only one test method (class auto-detected if unique)
  -a, --addons DIR     extra addons dir for this run only
      --project DIR    project root (default: detected from cwd)
  -p, --port PORT      http port (run: odoo.conf http_port; tests: 18000+VER)
      --list-dbs       list databases of that Odoo version and exit
      --info           print auto-detected environment/module info and exit
      --lines N        max summary lines (default 60)
      --dry-run        print the command only
      --allow-version-mismatch  allow manifest version != -v
EOF
}

VER_CLI="" MODULE="" DB="" VER="" MODE="" TAGS="" EXTRA_ADDONS="" PORT=""
TEST_CLASS="" TEST_METHOD="" PROJECT_ARG="" PROJECT_DIR=""
DOCTOR=0 OFFLINE=0 LIST_DBS=0 INFO=0 MAXL=60 DRY=0 ALLOW_MISMATCH=0
while [ $# -gt 0 ]; do
  case "$1" in
    -d|--db) [ $# -ge 2 ] || die "--db needs a value"; DB="$2"; shift 2;;
    -v|--version) [ $# -ge 2 ] || die "--version needs a value"; VER="$2"; VER_CLI=1; shift 2;;
    -m|--mode) [ $# -ge 2 ] || die "--mode needs a value"; MODE="$2"; shift 2;;
    -t|--tags) [ $# -ge 2 ] || die "--tags needs a value"; TAGS="$2"; shift 2;;
    -c|--class) [ $# -ge 2 ] || die "--class needs a value"; TEST_CLASS="$2"; shift 2;;
    --method) [ $# -ge 2 ] || die "--method needs a value"; TEST_METHOD="$2"; shift 2;;
    -a|--addons) [ $# -ge 2 ] || die "--addons needs a value"; EXTRA_ADDONS="$2"; shift 2;;
    --project) [ $# -ge 2 ] || die "--project needs a value"; PROJECT_ARG="$2"; shift 2;;
    -p|--port) [ $# -ge 2 ] || die "--port needs a value"; PORT="$2"; shift 2;;
    --doctor) DOCTOR=1; shift;;
    --offline) OFFLINE=1; shift;;
    --list-dbs) LIST_DBS=1; shift;;
    --info) INFO=1; shift;;
    --lines) [ $# -ge 2 ] || die "--lines needs a value"; MAXL="$2"; shift 2;;
    --dry-run) DRY=1; shift;;
    --allow-version-mismatch) ALLOW_MISMATCH=1; shift;;
    -h|--help) usage; exit 0;;
    -*) die "unknown option $1";;
    *) [ -z "$MODULE" ] && MODULE="$1" || die "extra argument $1"; shift;;
  esac
done

if [ "$VER_CLI" = "1" ]; then
  case "$VER" in ''|0*|*[!0-9]*) die "invalid Odoo version: $VER";; esac
fi

# ---------- per-version helpers ----------
root_of() { local v="ODOO_ROOT_$1"; echo "${!v:-$HOME/odoo$1}"; }
conf_of() { local v="ODOO_CONF_$1"; echo "${!v:-$(root_of "$1")/odoo.conf}"; }
py_of() {
  local v="ODOO_PY_$1"
  if [ -n "${!v:-}" ]; then echo "${!v}"; return; fi
  local r; r="$(root_of "$1")"
  # Prefer .venv and support legacy virtualenv layouts
  for e in .venv .venv1 venv; do
    [ -x "$r/$e/bin/python" ] && { echo "$r/$e/bin/python"; return; }
  done
}
enterprise_of() {
  local v="ODOO_ENTERPRISE_$1"
  if [ -n "${!v:-}" ]; then echo "${!v}"; return; fi
  case "$1" in
    16) echo "$HOME/odoo16-enterprise";;
    17) echo "$HOME/enterprise-17.0";;
    18) echo "$HOME/enterprise-18.0";;
    19) echo "$HOME/enterprise-19.0";;
    20) echo "$HOME/enterprise20";;
    *) echo "";;
  esac
}
custom_of() {
  local v="ODOO_CUSTOM_$1"
  if [ -n "${!v:-}" ]; then echo "${!v}"; return; fi
  echo "$HOME/custom_addons/odoo$1"
}
conf_get() {
  local f="$1" k="$2" line
  line="$(grep -E "^[[:space:]]*$k[[:space:]]*=" "$f" 2>/dev/null | head -1)" || true
  [ -z "$line" ] && return 0
  printf '%s\n' "${line#*=}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//'
}
conf_or() {
  local x; x="$(conf_get "$1" "$2")"
  case "$x" in ""|False|false|None) echo "$3";; *) echo "$x";; esac
}
known_versions() {
  local v
  for v in 14 15 16 17 18 19 20 21; do [ -f "$(root_of "$v")/odoo-bin" ] && echo "$v"; done
}
addons_path_entries() { # conf -> one trimmed path per line (preserves order)
  local f="$1" line
  line="$(conf_get "$f" addons_path)"
  [ -z "$line" ] && return 0
  printf '%s\n' "$line" | tr ',' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | awk 'NF'
}

# ---------- PostgreSQL (credentials come from odoo.conf; never printed) ----------
psql_v() { # psql_v VER SQL [DB]
  local ver="$1" sql="$2" db="${3:-postgres}" c x a=() pw
  c="$(conf_of "$ver")"
  x="$(conf_or "$c" db_host "")"; [ -n "$x" ] && a+=(-h "$x")
  x="$(conf_or "$c" db_port "")"; [ -n "$x" ] && a+=(-p "$x")
  x="$(conf_or "$c" db_user "")"; [ -n "$x" ] && a+=(-U "$x")
  pw="$(conf_or "$c" db_password "")"
  PGPASSWORD="$pw" PGCONNECT_TIMEOUT=5 psql -w -X "${a[@]}" -d "$db" -Atqc "$sql" 2>/dev/null
}
psql_error() { # psql_error VER -> first stderr line for connection diagnostics
  local ver="$1" c x a=() pw out
  c="$(conf_of "$ver")"
  x="$(conf_or "$c" db_host "")"; [ -n "$x" ] && a+=(-h "$x")
  x="$(conf_or "$c" db_port "")"; [ -n "$x" ] && a+=(-p "$x")
  x="$(conf_or "$c" db_user "")"; [ -n "$x" ] && a+=(-U "$x")
  pw="$(conf_or "$c" db_password "")"
  out="$(PGPASSWORD="$pw" PGCONNECT_TIMEOUT=5 psql -w -X "${a[@]}" -d postgres -Atqc "select 1" 2>&1 >/dev/null | head -1)" || true
  printf '%s\n' "$out"
}
pg_ping() { local ver="$1"; [ "$(psql_v "$ver" "select 1" postgres)" = "1" ]; }
list_dbs() {
  psql_v "$1" "select datname from pg_database where not datistemplate and datname<>'postgres' order by 1"
}
db_host_local() {
  local h; h="$(conf_or "$(conf_of "$1")" db_host "localhost")"
  case "$h" in
    ""|localhost|127.0.0.1|::1|/var/run/postgresql|/tmp) return 0;;
    *) return 1;;
  esac
}

release_major() { grep -m1 -oE 'version_info[[:space:]]*=[[:space:]]*\([0-9]+' "$1/odoo/release.py" 2>/dev/null | grep -oE '[0-9]+$' || true; }
# Inspect local installations without starting Odoo or changing any database.
doctor() {
  local versions="$VER" v root conf py ent custom path rel pyver port failed=0 count=0
  if [ -z "$versions" ]; then versions="$(known_versions)"; fi
  [ -n "$versions" ] || die 'no Odoo detected in ~/odooN; set ODOO_ROOT_N in the config'
  for v in $versions; do
    count=$((count+1))
    root="$(root_of "$v")"; conf="$(conf_of "$v")"; py="$(py_of "$v")"
    printf 'Odoo %s | %s\n' "$v" "$root"
    rel="$(release_major "$root")"
    if [ ! -r "$root/odoo-bin" ] || [ "$rel" != "$v" ]; then
      echo "  FAIL: missing odoo-bin or mismatched release (found ${rel:-unknown})"
      failed=1
    fi
    if [ -x "$py" ] && pyver=$("$py" -c 'import sys, psycopg2, lxml, babel, werkzeug; print(sys.version.split()[0])' 2>/dev/null); then
      echo "  Python $pyver | $py"
    else
      echo "  FAIL: check Python, psycopg2, lxml, babel and werkzeug in ${py:-$root/.venv}"
      failed=1
    fi
    if [ ! -r "$conf" ]; then echo "  FAIL: cannot read $conf"; failed=1; continue; fi
    port="$(conf_or "$conf" http_port 8069)"
    echo "  Config: $conf | HTTP $port | test $((18000+v))"
    ent="$(enterprise_of "$v")"; custom="$(custom_of "$v")"
    while IFS= read -r path; do
      [ -d "$path" ] || echo "  WARN: missing addons directory $path"
      if [ -f "$path/web_enterprise/__manifest__.py" ]; then ent="$path"; fi
    done < <(addons_path_entries "$conf")
    if [ -f "$ent/web_enterprise/__manifest__.py" ]; then
      echo "  Enterprise: $ent"
    else
      echo "  Enterprise: optional, not detected"
    fi
    if [ -d "$custom" ]; then echo "  Custom: $custom"; else echo "  Custom: optional, missing $custom"; fi
    if [ "$OFFLINE" = 1 ]; then echo '  PostgreSQL: skipped (--offline)'
    elif ! db_host_local "$v"; then echo '  PostgreSQL: skipped (non-local host)'; failed=1
    elif ! command -v psql >/dev/null; then echo '  FAIL: install the psql client'; failed=1
    elif (unset PGHOST PGHOSTADDR PGSERVICE PGSERVICEFILE; pg_ping "$v"); then echo '  PostgreSQL: SELECT 1 OK'
    else echo '  FAIL: PostgreSQL connection to maintenance DB unavailable'; failed=1; fi
  done
  echo "Checked $count installation(s). Projects: $PROJECTS_ROOT"
  return "$failed"
}

if [ "$DOCTOR" = 1 ]; then
  [ -z "$MODULE$MODE$DB" ] || die 'usage: odoo-test --doctor [-v N] [--offline]'
  doctor
  exit $?
fi
[ "$OFFLINE" = 0 ] || die '--offline requires --doctor'

# ---------- manifest + test helpers ----------
manifest_meta() { # prints version=... and depends=a,b,c from __manifest__.py (AST, no execution)
  python3 - "$1" <<'PY'
import ast, sys
p = sys.argv[1]
try:
    tree = ast.parse(open(p, encoding='utf-8').read())
except Exception:
    sys.exit(0)
for node in tree.body:
    if isinstance(node, ast.Expr) and isinstance(node.value, ast.Dict):
        try:
            d = ast.literal_eval(node.value)
        except Exception:
            continue
        if isinstance(d, dict):
            print('version=' + str(d.get('version') or ''))
            deps = d.get('depends') or []
            if isinstance(deps, (list, tuple)):
                print('depends=' + ','.join(str(x) for x in deps))
            break
PY
}
module_has_tests() {
  local d="$1"
  if [ -d "$d/tests" ] && grep -rIlE '^[[:space:]]*def test_' "$d/tests" --include='*.py' 2>/dev/null | grep -q .; then
    return 0
  fi
  if [ -f "$d/tests.py" ] && grep -qE '^[[:space:]]*def test_' "$d/tests.py" 2>/dev/null; then
    return 0
  fi
  return 1
}
find_test_class() { # find_test_class MOD_DIR METHOD -> class name or MULTI:a,b or empty
  python3 - "$1" "$2" <<'PY'
import ast, pathlib, sys
root, method = pathlib.Path(sys.argv[1]), sys.argv[2]
hits = set()
def scan(path):
    try:
        tree = ast.parse(path.read_text(encoding='utf-8'))
    except Exception:
        return
    for node in ast.walk(tree):
        if isinstance(node, ast.ClassDef):
            for b in node.body:
                if isinstance(b, (ast.FunctionDef, ast.AsyncFunctionDef)) and b.name == method:
                    hits.add(node.name)
for p in [root / 'tests.py']:
    if p.is_file():
        scan(p)
td = root / 'tests'
if td.is_dir():
    for p in td.rglob('*.py'):
        scan(p)
if len(hits) == 1:
    print(next(iter(hits)))
elif len(hits) > 1:
    print('MULTI:' + ','.join(sorted(hits)))
PY
}

# ---------- state memory (module, version, db, module_dir, project) ----------
mem_cmd() { # mem_cmd ACTION args... -> uses project-aware TSV, compatible with old 4-column rows
  python3 - "$DB_MEMORY" "$PROJECTS_ROOT" "$@" <<'PY'
import os, sys
path, root, action, *args = sys.argv[1:]
root = os.path.realpath(root)
def norm(p):
    if not p or p == '-':
        return '-'
    return os.path.realpath(p) if os.path.exists(p) else os.path.normpath(p)
def derive_project(moddir):
    rp = norm(moddir)
    prefix = root + os.sep
    if rp.startswith(prefix):
        name = rp[len(prefix):].split(os.sep)[0]
        if name:
            return os.path.join(root, name)
    return '-'
def read_rows():
    if not os.path.exists(path):
        return []
    rows = []
    with open(path, encoding='utf-8') as f:
        for line in f:
            line = line.rstrip('\n')
            if not line.strip() or line.lstrip().startswith('#'):
                continue
            parts = line.split('\t')
            if len(parts) < 4:
                continue
            m, v, db, moddir = parts[:4]
            proj = parts[4].strip() if len(parts) > 4 else ''
            if not proj or proj == '-':
                proj = derive_project(moddir)
            rows.append([m, v, db, moddir, norm(proj)])
    return rows
def key(p):
    return norm(p) if p and p != '-' else '-'
if action == 'get_module':
    m, v, p = args
    out = {}
    for r in read_rows():
        if r[0] == m and (not v or r[1] == v) and r[4] == key(p):
            out[r[1]] = r[3]
    for ver in out:
        print(ver + '\t' + out[ver])
elif action == 'get_db':
    m, v, p = args
    val = ''
    for r in read_rows():
        if r[0] == m and r[1] == v and r[4] == key(p):
            val = r[2]
    print(val)
elif action == 'save':
    m, v, db, moddir, p = args
    rows = read_rows()
    pk = key(p)
    rows = [r for r in rows if not (r[0] == m and r[1] == v and r[4] == pk)]
    rows.append([m, v, db, norm(moddir), pk])
    tmp = path + '.tmp'
    with open(tmp, 'w', encoding='utf-8') as f:
        for r in rows:
            f.write('\t'.join(r) + '\n')
    os.replace(tmp, path)
PY
}

# ---------- project + module discovery ----------
resolve_project() {
  if [ -n "$PROJECT_ARG" ]; then
    [ -d "$PROJECT_ARG" ] || die "project dir not found: $PROJECT_ARG"
    PROJECT_DIR="$(cd "$PROJECT_ARG" && pwd -P)"
  else
    local p="$PWD" rest name prefix="$PROJECTS_ROOT/"
    case "$p" in
      "$PROJECTS_ROOT"/*)
        rest="${p#$prefix}"
        name="${rest%%/*}"
        if [ -n "$name" ] && [ -d "$PROJECTS_ROOT/$name" ]; then
          PROJECT_DIR="$(cd "$PROJECTS_ROOT/$name" && pwd -P)"
        fi
        ;;
    esac
  fi
  if [ -n "$PROJECT_DIR" ] && [ "$(readlink -f "$PROJECT_DIR" 2>/dev/null)" = "$(readlink -f "$PROJECTS_ROOT" 2>/dev/null)" ]; then
    die "refusing to use the whole projects root ('$PROJECTS_ROOT') as a project"
  fi
  PROJECT_KEY="${PROJECT_DIR:--}"
}
project_module_matches() {
  local m="$1" proj="$2"
  [ -d "$proj" ] || return 0
  # fast paths first
  local cand
  for cand in "$proj/$m" "$proj/addons/$m" "$proj/custom_addons/$m" "$proj/modules/$m"; do
    [ -f "$cand/__manifest__.py" ] && printf '%s\n' "$cand"
  done
  find "$proj" -maxdepth 6 \
    \( -name .git -o -name node_modules -o -name __pycache__ \) -prune -o \
    -type d -name "$m" -exec test -f '{}/__manifest__.py' \; -print 2>/dev/null
}
global_matches_for_version() { # prints "ver<TAB>dir" lines
  local m="$1" v="$2" p
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if [ -f "$p/$m/__manifest__.py" ]; then
      printf '%s\t%s\n' "$v" "$p/$m"
    fi
  done < <(addons_path_entries "$(conf_of "$v")")
}

# ---------- stop / run process management (never kill unrelated Odoo) ----------
proc_state() { awk '{print $3}' "/proc/$1/stat" 2>/dev/null || true; }
proc_env_has() { # pid KEY=VAL
  [ -r "/proc/$1/environ" ] && tr '\0' '\n' < "/proc/$1/environ" 2>/dev/null | grep -Fxq "$2"
}
proc_cmdline() { tr '\0' ' ' < "/proc/$1/cmdline" 2>/dev/null || true; }
cleanup_meta_conf() { # meta -> remove private temp config if it belongs to us
  local meta="$1" c
  [ -n "$meta" ] && [ -f "$meta" ] || return 0
  c="$(grep -m1 '^conf=' "$meta" 2>/dev/null | cut -d= -f2-)"
  case "$c" in "$STATE_DIR"/.conf.*) rm -f "$c";; esac
}
stop_one() { # stop_one PIDFILE [META] [EXPECT_MODULE] -> 0 if stopped/stale, 1 if refused/failed
  local pidf="$1" meta="${2:-}" exp_mod="${3:-$MODULE}" pid cmdline env_ok=0
  [ -f "$pidf" ] || return 0
  pid="$(cat "$pidf" 2>/dev/null | tr -d '[:space:]')"
  case "$pid" in ''|*[!0-9]*) rm -f "$pidf"; [ -n "$meta" ] && rm -f "$meta"; cleanup_meta_conf "$meta"; return 0;; esac
  if ! kill -0 "$pid" 2>/dev/null; then
    cleanup_meta_conf "$meta"; rm -f "$pidf"; [ -n "$meta" ] && rm -f "$meta"; return 0
  fi
  if [ "$(proc_state "$pid")" = "Z" ]; then
    cleanup_meta_conf "$meta"; rm -f "$pidf"; [ -n "$meta" ] && rm -f "$meta"; return 0
  fi
  cmdline="$(proc_cmdline "$pid")"
  # 1) verify marker installed by this skill when it started the process
  if proc_env_has "$pid" "ODOO_LOCAL_TEST_MANAGED=1" && proc_env_has "$pid" "ODOO_LOCAL_TEST_MODULE=$exp_mod"; then
    env_ok=1
  fi
  # 2) fall back to cmdline verification (legacy pid files created by older versions of this skill)
  if [ "$env_ok" = 0 ]; then
    if printf '%s\n' "$cmdline" | grep -q 'odoo-bin' && printf '%s\n' "$cmdline" | grep -qE "(^| )${exp_mod//./\\.}( |$)"; then
      if [ -n "$meta" ] && [ -f "$meta" ]; then
        local mp; mp="$(grep -m1 '^pid=' "$meta" 2>/dev/null | cut -d= -f2-)"
        [ "$mp" = "$pid" ] || { warn "pid $pid does not match metadata; not stopping"; return 1; }
      fi
      env_ok=2
    else
      warn "pid $pid is not a verified odoo-test server for '$exp_mod'; not stopping it"
      [ -n "$meta" ] && rm -f "$meta" 2>/dev/null || true
      rm -f "$pidf" 2>/dev/null || true
      return 1
    fi
  fi
  kill -TERM "$pid" 2>/dev/null || true
  local i st
  for i in $(seq 1 15); do
    if ! kill -0 "$pid" 2>/dev/null; then break; fi
    st="$(proc_state "$pid")"
    [ "$st" = "Z" ] && break
    sleep 1
  done
  if kill -0 "$pid" 2>/dev/null && [ "$(proc_state "$pid")" != "Z" ]; then
    # re-verify identity right before force kill
    if proc_env_has "$pid" "ODOO_LOCAL_TEST_MANAGED=1" || printf '%s\n' "$(proc_cmdline "$pid")" | grep -q 'odoo-bin'; then
      kill -KILL "$pid" 2>/dev/null || true
      sleep 1
    fi
  fi
  if kill -0 "$pid" 2>/dev/null && [ "$(proc_state "$pid")" != "Z" ]; then
    warn "could not stop pid $pid"
    return 1
  fi
  cleanup_meta_conf "$meta"
  rm -f "$pidf"
  [ -n "$meta" ] && rm -f "$meta"
  echo "stopped pid=$pid ($exp_mod)"
  return 0
}
meta_get() { [ -f "$1" ] && grep -m1 "^$2=" "$1" 2>/dev/null | cut -d= -f2- || true; }

# ---------- list DBs (no module required) ----------
if [ "$LIST_DBS" = 1 ]; then
  [ -n "$VER" ] || die "--list-dbs needs -v VERSION"
  [ -f "$(conf_of "$VER")" ] || die "no config $(conf_of "$VER") for Odoo $VER"
  pg_ping "$VER" || die "cannot reach PostgreSQL for Odoo $VER (check $(conf_of "$VER")): $(psql_error "$VER")"
  list_dbs "$VER"
  exit 0
fi

[ -n "$MODULE" ] || die "module name required (odoo-test.sh MODULE ...)"
case "$MODULE" in *[!A-Za-z0-9_]*|'') die "invalid module name: $MODULE";; esac

resolve_project

# ---------- stop mode (resolved before looking up module files) ----------
if [ "$MODE" = "stop" ]; then
  found=0
  shopt -s nullglob
  for meta in "$RUN_DIR"/*.meta; do
    mm="$(meta_get "$meta" module)"
    mv="$(meta_get "$meta" version)"
    mp="$(meta_get "$meta" project)"
    mpid="$(meta_get "$meta" pidfile)"
    [ "$mm" = "$MODULE" ] || continue
    [ -n "$VER_CLI" ] && [ "$mv" != "$VER" ] && continue
    if [ -n "$PROJECT_DIR" ] && [ "$mp" != "$PROJECT_DIR" ] && [ "$mp" != "-" ]; then continue; fi
    [ -n "$mpid" ] || mpid="$RUN_DIR/$mm-v$mv.meta.pid"
    if [ -f "$mpid" ]; then
      stop_one "$mpid" "$meta" "$MODULE" && found=1
    else
      # meta without pid file: try pid line in meta
      pidtmp="$RUN_DIR/.pid.$$"
      meta_get "$meta" pid > "$pidtmp"
      stop_one "$pidtmp" "$meta" "$MODULE" && found=1
      rm -f "$pidtmp"
    fi
  done
  # legacy run-$MODULE.pid created by older skill versions
  legacy="$STATE_DIR/run-$MODULE.pid"
  if [ -f "$legacy" ]; then
    stop_one "$legacy" "" "$MODULE" && found=1 || true
  fi
  if [ "$found" = 1 ]; then echo "stopped"; else echo "no running server for $MODULE"; fi
  exit 0
fi

# ---------- locate module ----------
MOD_DIR=""
MOD_SOURCE=""
FOUND_VER=""
if [ -n "$EXTRA_ADDONS" ]; then
  [ -d "$EXTRA_ADDONS" ] || die "addons dir not found: $EXTRA_ADDONS"
  EXTRA_ADDONS="$(cd "$EXTRA_ADDONS" && pwd -P)"
  if [ -f "$EXTRA_ADDONS/$MODULE/__manifest__.py" ]; then
    MOD_DIR="$EXTRA_ADDONS/$MODULE"; MOD_SOURCE="extra"
  elif [ "$(basename "$EXTRA_ADDONS")" = "$MODULE" ] && [ -f "$EXTRA_ADDONS/__manifest__.py" ]; then
    MOD_DIR="$EXTRA_ADDONS"; MOD_SOURCE="extra"
  fi
fi
if [ -z "$MOD_DIR" ] && [ -f "$PWD/__manifest__.py" ] && [ "$(basename "$PWD")" = "$MODULE" ]; then
  MOD_DIR="$PWD"; MOD_SOURCE="cwd"
fi
if [ -z "$MOD_DIR" ] && [ -f "$PWD/$MODULE/__manifest__.py" ]; then
  MOD_DIR="$PWD/$MODULE"; MOD_SOURCE="cwd"
fi
if [ -z "$MOD_DIR" ] && [ -n "$PROJECT_DIR" ]; then
  mapfile -t _pm < <(project_module_matches "$MODULE" "$PROJECT_DIR" | sort -u)
  if [ "${#_pm[@]}" -gt 1 ]; then
    echo "ERROR: duplicate module '$MODULE' found in project $PROJECT_DIR:" >&2
    printf '  %s\n' "${_pm[@]}" >&2
    die "remove the duplicate or pass -a <specific_addons_dir>"
  fi
  if [ "${#_pm[@]}" -eq 1 ]; then
    MOD_DIR="${_pm[0]}"; MOD_SOURCE="project"
  fi
fi
if [ -z "$MOD_DIR" ]; then
  mem_mod="$(mem_cmd get_module "$MODULE" "$VER" "$PROJECT_KEY")"
  if [ "$(printf '%s\n' "$mem_mod" | grep -c . || true)" -gt 1 ]; then
    echo "'$MODULE' has remembered paths in several Odoo versions:" >&2
    printf '%s\n' "$mem_mod" | sed 's/^/  /' >&2
    die "re-run with -v N"
  fi
  if [ -n "$mem_mod" ]; then
    mv="$(printf '%s' "$mem_mod" | cut -f1)"; mp="$(printf '%s' "$mem_mod" | cut -f2)"
    if [ -f "$mp/__manifest__.py" ]; then
      MOD_DIR="$mp"; MOD_SOURCE="remembered"
      [ -z "$VER" ] && VER="$mv"
    fi
  fi
fi
if [ -z "$MOD_DIR" ]; then
  matches=()
  if [ -n "$VER" ]; then _vers="$VER"; else _vers="$(known_versions)"; fi
  for v in $_vers; do
    while IFS= read -r line; do
      [ -n "$line" ] && matches+=("$line")
    done < <(global_matches_for_version "$MODULE" "$v")
  done
  if [ "${#matches[@]}" -eq 0 ]; then
    die "module '$MODULE' not found in project or any addons_path (pass -a /path/to/parent_dir)"
  fi
  vers_found="$(printf '%s\n' "${matches[@]}" | cut -f1 | sort -u)"
  if [ "$(printf '%s\n' "$vers_found" | grep -c .)" -gt 1 ]; then
    echo "'$MODULE' exists in several Odoo versions:" >&2
    printf '%s\n' "${matches[@]}" | sed 's/^/  /' >&2
    die "re-run with -v N"
  fi
  FOUND_VER="$(printf '%s\n' "$vers_found" | head -1)"
  if [ "${#matches[@]}" -gt 1 ]; then
    warn "duplicate module '$MODULE' in several addons_path entries:"
    printf '  %s\n' "${matches[@]}" >&2
    warn "using first match: $(printf '%s\n' "${matches[0]}" | cut -f2)"
  fi
  MOD_DIR="$(printf '%s\n' "${matches[0]}" | cut -f2)"
  MOD_SOURCE="addons_path"
fi
MOD_DIR="$(cd "$MOD_DIR" && pwd -P)" || die "cannot access module dir"
[ -f "$MOD_DIR/__manifest__.py" ] || die "no __manifest__.py in $MOD_DIR"

# infer project from a module path under the projects root (for remembered/-a runs)
if [ -z "$PROJECT_DIR" ]; then
  case "$MOD_DIR" in
    "$PROJECTS_ROOT"/*)
      rest="${MOD_DIR#"$PROJECTS_ROOT"/}"
      name="${rest%%/*}"
      if [ -n "$name" ] && [ "$name" != "$rest" ] && [ -d "$PROJECTS_ROOT/$name" ]; then
        PROJECT_DIR="$(cd "$PROJECTS_ROOT/$name" && pwd -P)"
        PROJECT_KEY="$PROJECT_DIR"
      fi
      ;;
  esac
fi

# ---------- version detection + verification ----------
MANIFEST_OUT="$(manifest_meta "$MOD_DIR/__manifest__.py")"
MVER_FULL="$(printf '%s\n' "$MANIFEST_OUT" | sed -n 's/^version=//p' | head -1)"
DEPS_CSV="$(printf '%s\n' "$MANIFEST_OUT" | sed -n 's/^depends=//p' | head -1)"
MVER=""
if printf '%s' "$MVER_FULL" | grep -qE '^[0-9]+\.'; then
  _mv="$(printf '%s' "$MVER_FULL" | sed -nE 's/^([0-9]+)\..*/\1/p')"
  [ -n "$_mv" ] && [ "$_mv" -ge 14 ] && MVER="$_mv"
fi
if [ -z "$VER" ]; then
  if [ -n "$MVER" ]; then
    [ -f "$(root_of "$MVER")/odoo-bin" ] || die "module declares Odoo $MVER (manifest version $MVER_FULL) but no Odoo $MVER installation at $(root_of "$MVER")"
    VER="$MVER"
  elif [ -n "$FOUND_VER" ]; then
    VER="$FOUND_VER"
  fi
fi
if [ -n "$VER" ] && [ -n "$MVER" ] && [ "$MVER" != "$VER" ]; then
  if [ "$ALLOW_MISMATCH" = 1 ]; then
    warn "$MOD_DIR manifest says Odoo $MVER ($MVER_FULL) but -v $VER was given (allowed by --allow-version-mismatch)"
  else
    die "version mismatch: $MOD_DIR manifest is for Odoo $MVER ($MVER_FULL) but Odoo $VER was requested; refusing to run on the wrong version (use -v $MVER or --allow-version-mismatch)"
  fi
fi
if [ -n "$FOUND_VER" ] && [ -n "$VER" ] && [ "$FOUND_VER" != "$VER" ] && [ "$MODE" != "stop" ]; then
  if [ "$ALLOW_MISMATCH" = 1 ]; then
    warn "module found in Odoo $FOUND_VER addons_path but version $VER was requested"
  else
    die "version mismatch: module found under Odoo $FOUND_VER addons_path but Odoo $VER was requested"
  fi
fi
[ -n "$VER" ] || die "cannot detect Odoo version for '$MODULE' (manifest has no 19.0.x version; pass -v N)"

ROOT="$(root_of "$VER")"; CONF="$(conf_of "$VER")"; PY="$(py_of "$VER")"
[ -f "$ROOT/odoo-bin" ] || die "no odoo-bin in $ROOT (Odoo $VER)"
[ -f "$CONF" ] || die "no config $CONF (Odoo $VER)"
[ -n "$PY" ] && [ -x "$PY" ] || die "no Python virtualenv found for Odoo $VER (checked $ROOT/.venv, .venv1, venv); set ODOO_PY_$VER in $CFG_DIR/config"
PY_VER="$( "$PY" --version 2>&1 | head -1 )" || die "cannot run Python $PY"
ACTUAL_REL="$(release_major "$ROOT")"
[ -n "$ACTUAL_REL" ] || die "cannot verify Odoo release in $ROOT/odoo/release.py"
[ "$ACTUAL_REL" = "$VER" ] || die "Odoo root $ROOT is release $ACTUAL_REL, not $VER"

# ---------- addons path (original preserved; project path added for this run only) ----------
CONF_ADDONS_RAW="$(conf_get "$CONF" addons_path)"
EFFECTIVE=()
_eff_real=()
add_root_unique() {
  local p="$1" rp
  [ -n "$p" ] && [ -d "$p" ] || return 0
  p="${p%/}"
  rp="$(readlink -f "$p" 2>/dev/null || echo "$p")"
  local x
  for x in "${_eff_real[@]:-}"; do [ "$x" = "$rp" ] && return 0; done
  EFFECTIVE+=("$p"); _eff_real+=("$rp")
}
PROJECT_ADDONS=()
PROJECT_DIR_REAL="$( [ -n "$PROJECT_DIR" ] && readlink -f "$PROJECT_DIR" 2>/dev/null || true )"
MOD_PARENT="$(dirname "$MOD_DIR")"
add_root_unique "$MOD_PARENT"
if [ -n "$PROJECT_DIR" ] && [ "$PROJECT_DIR_REAL" != "/" ]; then
  case "$MOD_DIR" in
    "$PROJECT_DIR_REAL"/*)
      shopt -s nullglob
      direct=("$PROJECT_DIR_REAL"/*/__manifest__.py)
      if [ "${#direct[@]}" -gt 0 ]; then
        add_root_unique "$PROJECT_DIR_REAL"
        PROJECT_ADDONS+=("$PROJECT_DIR_REAL")
      fi
      for d in "$PROJECT_DIR_REAL"/*; do
        [ -d "$d" ] || continue
        b="$(basename "$d")"
        case "$b" in .*|__pycache__|node_modules|.git) continue;; esac
        [ -f "$d/__manifest__.py" ] && continue
        if find "$d" -maxdepth 3 \( -name .git -o -name node_modules -o -name __pycache__ \) -prune -o -name __manifest__.py -print -quit 2>/dev/null | grep -q .; then
          add_root_unique "$d"
          PROJECT_ADDONS+=("$d")
        fi
      done
      shopt -u nullglob
      ;;
  esac
fi
if [ -n "$EXTRA_ADDONS" ]; then add_root_unique "$EXTRA_ADDONS"; fi

add_root_keep() { # preserve original conf entries even if a path is currently missing
  local p="$1" rp
  [ -n "$p" ] || return 0
  p="${p%/}"
  rp="$(readlink -f "$p" 2>/dev/null || echo "$p")"
  local x
  for x in "${_eff_real[@]:-}"; do [ "$x" = "$rp" ] && return 0; done
  EFFECTIVE+=("$p"); _eff_real+=("$rp")
}
ORIG_ADDONS=()
while IFS= read -r p; do
  [ -n "$p" ] || continue
  ORIG_ADDONS+=("$p")
  if [ ! -d "$p" ]; then warn "addons_path entry does not exist: $p"; fi
  add_root_keep "$p"
done < <(printf '%s\n' "$CONF_ADDONS_RAW" | tr ',' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | awk 'NF')

NEW_ADDONS="$(IFS=,; echo "${EFFECTIVE[*]}")"
if [ -z "$NEW_ADDONS" ]; then NEW_ADDONS="$CONF_ADDONS_RAW"; fi

# duplicate module detection across effective roots
_DUP=()
for root in "${EFFECTIVE[@]}"; do
  p="$root/$MODULE"
  [ -f "$p/__manifest__.py" ] || continue
  rp="$(readlink -f "$p")"
  seen=0
  for x in "${_DUP[@]:-}"; do [ "$x" = "$rp" ] && seen=1; done
  [ "$seen" = 0 ] && _DUP+=("$rp")
done
if [ "${#_DUP[@]}" -gt 1 ]; then
  warn "duplicate module '$MODULE' found in multiple paths:"
  printf '  %s\n' "${_DUP[@]}" >&2
  warn "using $MOD_DIR (project path is prepended for this run)"
fi

# enterprise detection (informational; only reported/used if present in conf path)
ENT_DIR="$(enterprise_of "$VER")"
ENT_STATUS="NOT AVAILABLE"
if [ -n "$ENT_DIR" ] && [ -d "$ENT_DIR" ]; then
  if [ -n "$(ls -A "$ENT_DIR" 2>/dev/null | head -1)" ] && find "$ENT_DIR" -maxdepth 2 -name __manifest__.py -print -quit 2>/dev/null | grep -q .; then
    if printf '%s\n' "${_eff_real[@]:-}" | grep -Fxq "$(readlink -f "$ENT_DIR")"; then
      ENT_STATUS="available (in addons_path)"
    else
      ENT_STATUS="available (NOT in addons_path: $ENT_DIR)"
    fi
  elif [ -z "$(ls -A "$ENT_DIR" 2>/dev/null | head -1)" ]; then
    ENT_STATUS="NOT AVAILABLE (empty dir: $ENT_DIR)"
  else
    ENT_STATUS="NOT AVAILABLE (no module manifests: $ENT_DIR)"
  fi
else
  ENT_STATUS="NOT AVAILABLE (missing: ${ENT_DIR:-no path for Odoo $VER})"
fi

# ---------- dependency validation ----------
MISSING_DEPS=()
if [ -n "$DEPS_CSV" ]; then
  IFS=',' read -ra _deps <<< "$DEPS_CSV"
  for dep in "${_deps[@]}"; do
    dep="$(printf '%s' "$dep" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    [ -n "$dep" ] || continue
    found=0
    for root in "${EFFECTIVE[@]}"; do
      if [ -f "$root/$dep/__manifest__.py" ]; then found=1; break; fi
    done
    [ "$found" = 0 ] && MISSING_DEPS+=("$dep")
  done
fi
if [ "${#MISSING_DEPS[@]}" -gt 0 ] && [ "$INFO" != 1 ]; then
  die "missing module dependencies for '$MODULE': ${MISSING_DEPS[*]} (not found in effective addons_path; add path with -a or install the dependency)"
fi

# ---------- info mode ----------
if [ "$INFO" = 1 ]; then
  echo "module: $MODULE"
  echo "manifest_version: ${MVER_FULL:-unknown}"
  echo "odoo_version: $VER (release $ACTUAL_REL)"
  echo "python: $PY ($PY_VER)"
  echo "odoo_bin: $ROOT/odoo-bin"
  echo "odoo_conf: $CONF"
  echo "community_addons: $ROOT/addons,$ROOT/odoo/addons"
  echo "enterprise_addons: $ENT_STATUS"
  echo "custom_addons: $(custom_of "$VER")$( [ -d "$(custom_of "$VER")" ] && echo '' || echo ' (missing)')"
  if [ -n "$PROJECT_DIR" ]; then
    echo "project: $PROJECT_DIR"
    echo "project_addons: ${PROJECT_ADDONS[*]:-$(dirname "$MOD_DIR")}"
  else
    echo "project: (none)"
    echo "project_addons: (none)"
  fi
  echo "addons_path_conf: $CONF_ADDONS_RAW"
  echo "addons_path_effective: $NEW_ADDONS"
  if pg_ping "$VER"; then
    echo "postgresql: $(conf_or "$CONF" db_host localhost):$(conf_or "$CONF" db_port 5432) user=$(conf_or "$CONF" db_user "") local=$(db_host_local "$VER" && echo yes || echo no) reachable=yes"
  else
    echo "postgresql: $(conf_or "$CONF" db_host localhost):$(conf_or "$CONF" db_port 5432) user=$(conf_or "$CONF" db_user "") local=$(db_host_local "$VER" && echo yes || echo no) reachable=no ($(psql_error "$VER"))"
  fi
  _db="$DB"
  if [ -z "$_db" ]; then _db="$(mem_cmd get_db "$MODULE" "$VER" "$PROJECT_KEY")"; fi
  if [ -n "$_db" ]; then
    _st=""
    if pg_ping "$VER"; then _st="$(psql_v "$VER" "select state from ir_module_module where name='$MODULE' limit 1" "$_db" 2>/dev/null || true)"; fi
    echo "database: $_db${_st:+ (state=$_st)}"
  else
    echo "database: (none remembered; pass -d DB)"
  fi
  if [ "${#MISSING_DEPS[@]}" -gt 0 ]; then
    echo "dependencies: ${DEPS_CSV:-none} (MISSING: ${MISSING_DEPS[*]})"
  else
    echo "dependencies: ${DEPS_CSV:-none}"
  fi
  if [ -n "$TAGS" ]; then _tags="$TAGS"; elif [ -n "$TEST_METHOD" ]; then _tags="/$MODULE:${TEST_CLASS:-<class>}.$TEST_METHOD"; else _tags="/$MODULE"; fi
  echo "test_tags: $_tags"
  _rport="$(conf_or "$CONF" http_port 8069)"
  _tport=$((18000 + VER))
  _rp="$(port_status "$_rport")"
  _tp="$(port_status "$_tport")"
  echo "running_port: $_rport ($_rp)"
  echo "testing_port: $_tport ($_tp)"
  if module_has_tests "$MOD_DIR"; then echo "tests: available"; else echo "tests: NOT AVAILABLE"; fi
  exit 0
fi

# ---------- DB resolution ----------
if [ -z "$DB" ]; then
  DB="$(mem_cmd get_db "$MODULE" "$VER" "$PROJECT_KEY")"
fi
if [ -z "$DB" ]; then
  echo "No database given for $MODULE (Odoo $VER). Available databases:" >&2
  if pg_ping "$VER"; then list_dbs "$VER" | sed 's/^/  /' >&2; fi
  die "re-run with -d DB"
fi
case "$DB" in *[!A-Za-z0-9_-]*|'') die "invalid database name: $DB";; esac

pg_ping "$VER" || die "cannot connect to PostgreSQL for Odoo $VER (user $(conf_or "$CONF" db_user "")): $(psql_error "$VER")"
if ! db_host_local "$VER"; then
  warn "PostgreSQL host '$(conf_or "$CONF" db_host "")' is not localhost — make sure this is a test database"
fi
[ "$(psql_v "$VER" "select 1 from pg_database where datname='$DB'" postgres)" = "1" ] || \
  die "database '$DB' does not exist (or no access) — use --list-dbs -v $VER"
[ "$(psql_v "$VER" "select 1" "$DB")" = "1" ] || die "cannot connect to database '$DB'"
DB_ODOO_VER="$(psql_v "$VER" "select split_part(latest_version,'.',1) from ir_module_module where name='base' limit 1" "$DB" 2>/dev/null || true)"
if printf '%s' "$DB_ODOO_VER" | grep -qE '^[0-9]+$'; then
  [ "$DB_ODOO_VER" = "$VER" ] || die "database '$DB' is initialized with Odoo $DB_ODOO_VER, not Odoo $VER; refusing to mix versions"
fi

STATE="$(psql_v "$VER" "select state from ir_module_module where name='$MODULE' limit 1" "$DB" 2>/dev/null || true)"

HAS_TESTS=0
module_has_tests "$MOD_DIR" && HAS_TESTS=1

# ---------- mode / tag resolution ----------
if [ -z "$MODE" ]; then
  if [ "$HAS_TESTS" = 1 ]; then MODE=test; else MODE=upgrade; fi
fi
case "$MODE" in test|upgrade|install|run|stop) ;; *) die "bad mode $MODE (use test|upgrade|install|run|stop)";; esac

if [ "$MODE" = "test" ] && [ "$HAS_TESTS" = 0 ]; then
  echo "odoo $VER | db=$DB | module=$MODULE (${STATE:-new}) | mode=$MODE"
  echo "dir: $MOD_DIR"
  echo "RESULT: FAIL  (module has no tests)"
  echo "UPGRADE: NOT RUN"
  echo "TESTS: NOT AVAILABLE"
  echo "reason: no test files found in $MOD_DIR (run -m upgrade to install/upgrade it)"
  exit 1
fi

if [ -z "$TAGS" ]; then
  if [ -n "$TEST_METHOD" ]; then
    if [ -z "$TEST_CLASS" ]; then
      _tc="$(find_test_class "$MOD_DIR" "$TEST_METHOD")"
      case "$_tc" in
        '') die "test method '$TEST_METHOD' not found in $MOD_DIR/tests (pass --class NAME)";;
        MULTI:*) die "test method '$TEST_METHOD' exists in several classes (${_tc#MULTI:}); pass --class NAME";;
        *) TEST_CLASS="$_tc";;
      esac
    fi
    TAGS="/$MODULE:$TEST_CLASS.$TEST_METHOD"
  elif [ -n "$TEST_CLASS" ]; then
    TAGS="/$MODULE:$TEST_CLASS"
  else
    TAGS="/$MODULE"
  fi
fi

INSTALL_FLAG="-u"
if [ "$STATE" != "installed" ] && [ "$STATE" != "to upgrade" ]; then INSTALL_FLAG="-i"; fi
[ "$MODE" = "install" ] && INSTALL_FLAG="-i"

# ---------- ports ----------
RUN_PORT="$(conf_or "$CONF" http_port 8069)"
TEST_PORT=$((18000 + VER))
if [ -z "$PORT" ]; then
  if [ "$MODE" = "run" ]; then PORT="$RUN_PORT"; else PORT="$TEST_PORT"; fi
fi
case "$PORT" in ''|*[!0-9]*) die "invalid port: $PORT";; esac
[ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ] || die "invalid port: $PORT"

# ---------- temporary config (private, logfile removed so this run's log is captured) ----------
make_run_conf() {
  RUN_CONF="$(mktemp "$STATE_DIR/.conf.XXXXXX")" || die "cannot create temporary config in $STATE_DIR"
  chmod 600 "$RUN_CONF"
  TMP_CONF="$RUN_CONF"
  sed -e '/^[[:space:]]*logfile[[:space:]]*=/d' \
      -e '/^[[:space:]]*addons_path[[:space:]]*=/d' \
      -e '/^[[:space:]]*http_interface[[:space:]]*=/d' \
      "$CONF" > "$RUN_CONF"
  printf '\naddons_path = %s\nhttp_interface = 127.0.0.1\n' "$NEW_ADDONS" >> "$RUN_CONF"
}

# build command (Odoo 19/20 have explicit server subcommand)
build_cmd() {
  CMD=("$PY" "$ROOT/odoo-bin")
  if [ "$VER" -ge 19 ]; then CMD+=(server); fi
  CMD+=(-c "$RUN_CONF" -d "$DB")
  if [ "$NEW_ADDONS" != "$CONF_ADDONS_RAW" ]; then CMD+=("--addons-path=$NEW_ADDONS"); fi
  case "$MODE" in
    test)
      CMD+=("$INSTALL_FLAG" "$MODULE" --test-enable --test-tags "$TAGS" --stop-after-init \
            --http-port "$PORT" --http-interface=127.0.0.1 --log-level=info);;
    upgrade|install)
      CMD+=("$INSTALL_FLAG" "$MODULE" --stop-after-init \
            --http-port "$PORT" --http-interface=127.0.0.1 --log-level=info);;
    run)
      CMD+=("$INSTALL_FLAG" "$MODULE" \
            --http-port "$PORT" --http-interface=127.0.0.1 --log-level=info);;
  esac
}

TS="$(date +%Y%m%d-%H%M%S)"
LOG="$LOGS_DIR/$MODULE-v$VER-$MODE-$TS.log"
[ -e "$LOG" ] && LOG="${LOG%.log}-$RANDOM.log"
if [ -n "$PROJECT_KEY" ] && [ "$PROJECT_KEY" != "-" ]; then
  PSHORT="$(basename "$PROJECT_KEY")"
else
  PSHORT=""
fi

# ---------- dry run ----------
if [ "$DRY" = 1 ]; then
  make_run_conf
  build_cmd
  echo "odoo $VER | db=$DB | module=$MODULE (${STATE:-new}→$INSTALL_FLAG) | mode=$MODE"
  echo "dir: $MOD_DIR"
  [ -n "$PROJECT_DIR" ] && echo "project: $PROJECT_DIR"
  [ "$MODE" = test ] && echo "tags: $TAGS"
  echo "port: $PORT"
  echo "addons_path: $NEW_ADDONS"
  echo "enterprise: $ENT_STATUS"
  printf '%q ' "${CMD[@]}"; echo
  exit 0
fi

# ---------- port conflict preflight (never stop an unrelated server) ----------
if [ "$MODE" = "run" ]; then
  KEY_SUFFIX="$(printf '%s' "$PROJECT_KEY" | md5sum | cut -c1-10)"
  META="$RUN_DIR/$MODULE-v$VER-$KEY_SUFFIX.meta"
  PIDF="$RUN_DIR/$MODULE-v$VER-$KEY_SUFFIX.pid"
  # restart only a server previously started by this skill for this project/module/version
  if [ -f "$PIDF" ]; then
    stop_one "$PIDF" "$META" "$MODULE" || true
    sleep 1
  fi
fi
status="$(port_status "$PORT")"
case "$status" in
  free) ;;
  "IN USE") die "port $PORT is already in use — pass -p PORT to choose a free port";;
  *) die "cannot check port $PORT ($status)";;
esac

# ---------- save DB mapping (project+version+module -> db) ----------
mem_cmd save "$MODULE" "$VER" "$DB" "$MOD_DIR" "$PROJECT_KEY"

make_run_conf
build_cmd

echo "odoo $VER | db=$DB | module=$MODULE (${STATE:-new}→$INSTALL_FLAG) | mode=$MODE"
echo "dir: $MOD_DIR"
[ -n "$PROJECT_DIR" ] && echo "project: $PROJECT_DIR"
[ "$MODE" = test ] && echo "tags: $TAGS"
echo "port: $PORT"
[ "$NEW_ADDONS" != "$CONF_ADDONS_RAW" ] && echo "addons_path: $NEW_ADDONS"

ln -sfn "$LOG" "$LOGS_DIR/last.log"

# ---------- log parsing helpers ----------
show_details() { # show_details LOG — errors/tracebacks, plus at most 5 module warnings
  awk -v mod="$MODULE" -v max="$MAXL" '
    function out(s){ if (n<max) { print substr(s,1,300); n++ } }
    / (ERROR|CRITICAL) / || /^(FAIL|ERROR): / || / (FAIL|ERROR): / { out($0); tb=1; next }
    / WARNING / { r=$0; sub(/^.* WARNING [^ ]+ /,"",r); tb=0
                  if (index(r,mod) && r !~ /Missing `(author|license)` key/) {
                    w++
                    if (w<=5) out($0)
                  }
                  next }
    /^[0-9]{4}-[0-9]{2}-[0-9]{2} / { tb=0; next }
    tb { out($0) }
    END {
      if (w>5) print "... (" w-5 " more warnings from " mod ", see full log)"
      if (n>=max) print "... (truncated, see full log)"
    }
  ' "$1"
}

# ---------- RUN mode ----------
if [ "$MODE" = "run" ]; then
  cd "$ROOT" || die "cd $ROOT"
  nohup env ODOO_LOCAL_TEST_MANAGED=1 \
       ODOO_LOCAL_TEST_MODULE="$MODULE" \
       ODOO_LOCAL_TEST_VERSION="$VER" \
       ODOO_LOCAL_TEST_PROJECT="$PROJECT_KEY" \
       "${CMD[@]}" > "$LOG" 2>&1 &
  PID=$!
  echo "$PID" > "$PIDF"
  {
    echo "pid=$PID"
    echo "pidfile=$PIDF"
    echo "managed=1"
    echo "module=$MODULE"
    echo "version=$VER"
    echo "db=$DB"
    echo "project=$PROJECT_KEY"
    echo "port=$PORT"
    echo "log=$LOG"
    echo "conf=$RUN_CONF"
    echo "root=$ROOT"
  } > "$META"
  chmod 600 "$PIDF" "$META"
  KEEP_TMP=1

  READY=0
  for _ in $(seq 1 90); do
    if ! kill -0 "$PID" 2>/dev/null || [ "$(proc_state "$PID")" = "Z" ]; then break; fi
    if grep -qE 'Modules loaded\.|Registry loaded|Starting post tests' "$LOG" 2>/dev/null; then
      code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://127.0.0.1:$PORT/" 2>/dev/null || true)"
      case "$code" in 2??|3??|4??) READY=1; break;; esac
    fi
    sleep 1
  done

  if [ "$READY" = 1 ]; then
    sleep 2
    if ! kill -0 "$PID" 2>/dev/null || [ "$(proc_state "$PID")" = "Z" ]; then
      READY=0
    fi
  fi
  RUN_ERRS="$(grep -cE ' (ERROR|CRITICAL) ' "$LOG" 2>/dev/null || true)"
  RUN_TB="$(grep -c 'Traceback (most recent call last)' "$LOG" 2>/dev/null || true)"
  if [ "$READY" = 1 ] && [ "$RUN_ERRS" -eq 0 ] && [ "$RUN_TB" -eq 0 ]; then
    echo "RESULT: RUNNING  http://localhost:$PORT  pid=$PID"
    echo "SERVER: RUNNING (HTTP OK)"
    echo "log: $LOG   (stop: odoo-test.sh $MODULE -m stop)"
    exit 0
  fi

  echo "RESULT: FAIL (server did not start cleanly on port $PORT; pid=$PID)"
  if [ "$RUN_TB" -gt 0 ]; then
    echo "reason: $RUN_TB traceback(s) in log"
  elif [ "$RUN_ERRS" -gt 0 ]; then
    echo "reason: $RUN_ERRS error/critical line(s) in log"
  else
    echo "reason: server did not become HTTP-ready within 90s"
  fi
  stop_one "$PIDF" "$META" "$MODULE" >/dev/null 2>&1 || true
  KEEP_TMP=0
  echo "---- details (trimmed) ----"
  show_details "$LOG"
  echo "log: $LOG"
  exit 1
fi

# ---------- one-shot test / upgrade / install ----------
cd "$ROOT" || die "cd $ROOT"
START="$(date +%s)"
"${CMD[@]}" > "$LOG" 2>&1
RC=$?
DUR=$(( $(date +%s) - START ))

ERRS="$(grep -cE ' (ERROR|CRITICAL) ' "$LOG" 2>/dev/null || true)"
WARNS="$(grep -cE ' WARNING ' "$LOG" 2>/dev/null || true)"
TB="$(grep -c 'Traceback (most recent call last)' "$LOG" 2>/dev/null || true)"
MOD_WARNS="$(awk -v mod="$MODULE" '/ WARNING / { r=$0; sub(/^.* WARNING [^ ]+ /,"",r); if (index(r,mod) && r !~ /Missing `(author|license)` key/) c++ } END{print c+0}' "$LOG")"
FAILS="$(grep -cE '^(FAIL|ERROR): | (FAIL|ERROR): |odoo\.tests\.[A-Za-z0-9_.]+: (FAIL|ERROR):' "$LOG" 2>/dev/null || true)"

RESULT_LINE="$(grep -E 'odoo\.tests\.result: [0-9]+ failed, [0-9]+ error\(s\) of [0-9]+ tests' "$LOG" 2>/dev/null | tail -1)"
T_FAILED="" T_ERRORS="" T_TOTAL=""
if [ -n "$RESULT_LINE" ]; then
  read -r T_FAILED T_ERRORS T_TOTAL < <(printf '%s\n' "$RESULT_LINE" | \
    sed -nE 's/.*odoo\.tests\.result: ([0-9]+) failed, ([0-9]+) error\(s\) of ([0-9]+) tests.*/\1 \2 \3/p')
fi

IGNORED=0
if grep -qE 'invalid module names?, ignored' "$LOG" 2>/dev/null; then
  if grep -E 'invalid module names?, ignored' "$LOG" | grep -qw -- "$MODULE"; then IGNORED=1; fi
fi
DB_FAIL="$(grep -m1 -E 'could not connect to server|Connection refused|FATAL:.*(database|role|password)|database .* does not exist|psycopg2\.OperationalError|connection to server' "$LOG" 2>/dev/null || true)"
LOAD_FAIL="$(grep -m1 -E 'Failed to load module|failed to load module|Some modules .* not loaded|not installable|Error while load|Unable to load' "$LOG" 2>/dev/null || true)"
MISSING_DEP="$(grep -m1 -E 'missing dependency|depends on .* which is not installed|Module .* not found|module not found|No module named' "$LOG" 2>/dev/null || true)"

VERDICT=PASS
REASON=""
fail_reason() {
  VERDICT=FAIL
  [ -z "$REASON" ] && REASON="$1"
}
if [ ! -s "$LOG" ]; then fail_reason "empty log (no Odoo output captured)"; fi
if [ -n "$DB_FAIL" ]; then fail_reason "database connection failure: $(printf '%s' "$DB_FAIL" | cut -c1-200)"; fi
if [ "$IGNORED" = 1 ]; then fail_reason "module ignored (invalid module name '$MODULE')"; fi
if [ -n "$LOAD_FAIL" ]; then fail_reason "module load failure: $(printf '%s' "$LOAD_FAIL" | cut -c1-200)"; fi
if [ -n "$MISSING_DEP" ]; then fail_reason "missing dependency/import: $(printf '%s' "$MISSING_DEP" | cut -c1-200)"; fi
if [ -n "$T_TOTAL" ] && { [ "$T_FAILED" -ne 0 ] || [ "$T_ERRORS" -ne 0 ]; }; then
  fail_reason "$T_FAILED failed, $T_ERRORS error(s) of $T_TOTAL tests"
fi
if [ "$TB" -ne 0 ]; then fail_reason "$TB traceback(s) in log"; fi
if [ "$ERRS" -ne 0 ]; then fail_reason "$ERRS error/critical line(s)"; fi
if [ "$FAILS" -ne 0 ]; then fail_reason "$FAILS test failure line(s)"; fi
if [ "$RC" -ne 0 ]; then fail_reason "Odoo exited $RC"; fi
if [ "$MODE" = "test" ]; then
  if [ -z "$T_TOTAL" ]; then
    fail_reason "no tests verified (missing odoo.tests.result line)"
  elif [ "$T_TOTAL" -lt 1 ]; then
    fail_reason "no tests ran (0 tests)"
  fi
fi

echo "RESULT: $VERDICT  (exit=$RC, ${DUR}s, errors=$ERRS, tracebacks=$TB, warnings=$WARNS [$MOD_WARNS from $MODULE], test-failures=$FAILS)"
if [ -n "$T_TOTAL" ]; then
  echo "tests: $T_FAILED failed, $T_ERRORS error(s) of $T_TOTAL tests"
  echo "duration: ${DUR}s"
else
  if [ "$MODE" = "test" ]; then
    echo "tests: not verified (no odoo.tests.result line)"
  else
    echo "tests: not run"
  fi
  echo "duration: ${DUR}s"
fi
echo "warnings: $WARNS total, $MOD_WARNS from $MODULE"
[ -n "$REASON" ] && echo "reason: $REASON"

if [ "$MODE" = "upgrade" ] || [ "$MODE" = "install" ]; then
  if [ "$INSTALL_FLAG" = "-i" ]; then
    [ "$VERDICT" = PASS ] && echo "INSTALL: PASS" || echo "INSTALL: FAIL"
  else
    [ "$VERDICT" = PASS ] && echo "UPGRADE: PASS" || echo "UPGRADE: FAIL"
  fi
  if [ "$HAS_TESTS" = 0 ]; then
    echo "TESTS: NOT AVAILABLE"
  else
    echo "TESTS: NOT RUN (use -m test)"
  fi
elif [ "$MODE" = "test" ]; then
  if [ "$VERDICT" = PASS ]; then
    echo "TESTS: PASS"
  else
    echo "TESTS: FAIL"
  fi
fi

if [ "$MODE" = "test" ]; then
  if [ -z "$T_TOTAL" ]; then
    echo "WARN: test result line not found in captured log"
  elif [ "${T_TOTAL:-0}" -lt 1 ]; then
    echo "WARN: no tests ran (check tests/__init__.py imports and --test-tags)"
  fi
fi

if [ "$VERDICT" = FAIL ] || [ "$MOD_WARNS" -gt 0 ]; then
  echo "---- details (trimmed) ----"
  show_details "$LOG"
fi
echo "log: $LOG"
[ "$VERDICT" = PASS ] && exit 0 || exit 1
