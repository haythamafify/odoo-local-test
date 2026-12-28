#!/usr/bin/env bash
# odoo-test.sh — upgrade/install/test an Odoo module locally and print a SHORT summary.
# The full log goes to a file; only errors, tracebacks and test results are printed,
# so an AI agent reading the output spends very few tokens.
#
# Usage:
#   odoo-test.sh MODULE [options]
#
# Options:
#   -d, --db DB          database (remembered per module after first use)
#   -v, --version N      Odoo major version (16..20). Auto-detected from __manifest__.py
#   -m, --mode MODE      test | upgrade | install | run | stop   (default: test if tests/ exists, else upgrade)
#   -t, --tags TAGS      custom --test-tags (default: /MODULE)
#   -a, --addons DIR     extra addons dir (added to addons_path). Auto-added if module is outside addons_path
#   -p, --port PORT      http port for run mode (default: from odoo.conf)
#       --list-dbs       list databases of that Odoo version and exit
#       --lines N        max summary lines (default 60)
#       --dry-run        print the command only
#
# Environment / config (~/.config/odoo-local-test/config, sourced if present):
#   ODOO_ROOT_<N>   odoo source dir   (default: $HOME/odoo<N>)
#   ODOO_PY_<N>     python binary     (default: first of .venv1 .venv venv that exists — see config)
#   ODOO_CONF_<N>   config file       (default: $ODOO_ROOT_<N>/odoo.conf)

set -uo pipefail

CFG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/odoo-local-test"
STATE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/odoo-local-test"
mkdir -p "$STATE_DIR/logs"
DB_MEMORY="$STATE_DIR/dbs.tsv"
touch "$DB_MEMORY"
[ -f "$CFG_DIR/config" ] && . "$CFG_DIR/config"

die() { echo "ERROR: $*" >&2; exit 2; }

VER_CLI="" MODULE="" DB="" VER="" MODE="" TAGS="" EXTRA_ADDONS="" PORT="" LIST_DBS=0 MAXL=60 DRY=0
while [ $# -gt 0 ]; do
  case "$1" in
    -d|--db) DB="$2"; shift 2;;
    -v|--version) VER="$2"; VER_CLI=1; shift 2;;
    -m|--mode) MODE="$2"; shift 2;;
    -t|--tags) TAGS="$2"; shift 2;;
    -a|--addons) EXTRA_ADDONS="$2"; shift 2;;
    -p|--port) PORT="$2"; shift 2;;
    --list-dbs) LIST_DBS=1; shift;;
    --lines) MAXL="$2"; shift 2;;
    --dry-run) DRY=1; shift;;
    -h|--help) sed -n '2,24p' "$0"; exit 0;;
    -*) die "unknown option $1";;
    *) [ -z "$MODULE" ] && MODULE="$1" || die "extra argument $1"; shift;;
  esac
done

# ---------- per-version helpers ----------
root_of() { local v="ODOO_ROOT_$1"; echo "${!v:-$HOME/odoo$1}"; }
conf_of() { local v="ODOO_CONF_$1"; echo "${!v:-$(root_of "$1")/odoo.conf}"; }
py_of() {
  local v="ODOO_PY_$1"; [ -n "${!v:-}" ] && { echo "${!v}"; return; }
  local r; r=$(root_of "$1")
  for e in .venv1 .venv venv; do [ -x "$r/$e/bin/python" ] && { echo "$r/$e/bin/python"; return; }; done
  echo python3
}
# conf_or FILE KEY DEFAULT — Odoo writes unset options as "False"
conf_or() { local x; x="$(conf_get "$1" "$2")"; case "$x" in ""|False|false|None) echo "$3";; *) echo "$x";; esac; }
conf_get() { grep -E "^\s*$2\s*=" "$1" 2>/dev/null | head -1 | cut -d= -f2- | sed 's/^ *//;s/ *$//'; }
known_versions() { for v in 14 15 16 17 18 19 20 21; do [ -f "$(root_of $v)/odoo-bin" ] && echo "$v"; done; }

psql_v() { # psql_v VER SQL [DB]
  # options missing from odoo.conf are left to psql's defaults (local socket), like Odoo does
  local c x a=(); c=$(conf_of "$1")
  x="$(conf_or "$c" db_host "")"; [ -n "$x" ] && a+=(-h "$x")
  x="$(conf_or "$c" db_port "")"; [ -n "$x" ] && a+=(-p "$x")
  x="$(conf_or "$c" db_user "")"; [ -n "$x" ] && a+=(-U "$x")
  PGPASSWORD="$(conf_or "$c" db_password "")" psql -w "${a[@]}" \
    -d "${3:-postgres}" -Atqc "$2" 2>/dev/null
}

# ---------- locate module (only manifest lookups, never a source scan) ----------
find_module() { # prints one "VER<TAB>DIR" line per Odoo version that has it (only -v's version if given)
  local m="$1" v d p
  if [ -f "./$m/__manifest__.py" ]; then echo "?	$(cd "./$m" && pwd)"; return; fi
  if [ -f "./__manifest__.py" ] && [ "$(basename "$PWD")" = "$m" ]; then echo "?	$PWD"; return; fi
  for v in ${VER:-$(known_versions)}; do
    IFS=',' read -ra paths <<< "$(conf_get "$(conf_of $v)" addons_path)"
    for p in "${paths[@]}"; do
      p="$(echo "$p" | sed 's/^ *//;s/ *$//')"
      [ -f "$p/$m/__manifest__.py" ] && { echo "$v	$p/$m"; break; }
    done
  done
}

if [ "$LIST_DBS" = 1 ]; then
  [ -n "$VER" ] || die "--list-dbs needs -v VERSION"
  psql_v "$VER" "select datname from pg_database where not datistemplate and datname<>'postgres' order by 1" || die "cannot reach postgres"
  exit 0
fi

[ -n "$MODULE" ] || die "module name required (odoo-test.sh MODULE ...)"

kill_server() { # kill the pid in file $1, only if it is still an odoo-bin process (pids get reused)
  [ -f "$1" ] && ps -o args= -p "$(cat "$1")" 2>/dev/null | grep -q odoo-bin && kill "$(cat "$1")" 2>/dev/null
}

if [ "$MODE" = "stop" ]; then
  pidf="$STATE_DIR/run-$MODULE.pid"
  kill_server "$pidf" && rm -f "$pidf" && echo "stopped" || echo "no running server for $MODULE"
  exit 0
fi

MOD_DIR=""
if [ -n "$EXTRA_ADDONS" ] && [ -f "$EXTRA_ADDONS/$MODULE/__manifest__.py" ]; then
  MOD_DIR="$(cd "$EXTRA_ADDONS/$MODULE" && pwd)"
else
  found="$(find_module "$MODULE")"
  if [ -z "$found" ]; then  # remembered from an earlier -a run
    mem="$(awk -F'\t' -v m="$MODULE" -v v="$VER" '$1==m && $4!="" && (v=="" || $2==v) {r=$2"\t"$4} END{print r}' "$DB_MEMORY")"
    [ -n "$mem" ] && [ -f "${mem#*	}/__manifest__.py" ] && found="$mem"
  fi
  if [ "$(printf '%s\n' "$found" | wc -l)" -gt 1 ]; then
    echo "'$MODULE' exists in several Odoo versions:" >&2; printf '%s\n' "$found" | sed 's/^/  /' >&2
    die "re-run with -v N"
  fi
  [ -n "$found" ] && { fv="${found%%	*}"; MOD_DIR="${found#*	}"; [ -z "$VER" ] && [ "$fv" != "?" ] && VER="$fv"; }
fi
[ -n "$MOD_DIR" ] || die "module '$MODULE' not found in any addons_path (pass -a /path/to/parent_dir)"

# version: -v flag > manifest "version" prefix > addons_path where it was found
mver="$(grep -oE "['\"]version['\"][[:space:]]*:[[:space:]]*['\"][0-9]+\\." "$MOD_DIR/__manifest__.py" | grep -oE '[0-9]+\.$' | tr -d .)"
if [ -z "$VER_CLI" ] && [ -n "$mver" ] && [ -f "$(root_of "$mver")/odoo-bin" ]; then VER="$mver"; fi
# still unknown: the version whose addons_path lists the module's parent dir
if [ -z "$VER" ]; then
  for v in $(known_versions); do
    case ",$(conf_get "$(conf_of "$v")" addons_path | tr -d ' ')," in *",$(dirname "$MOD_DIR"),"*) VER="$v"; break;; esac
  done
fi
if [ -n "$VER_CLI" ] && [ -n "$mver" ] && [ "$mver" != "$VER" ] && [ "$mver" -ge 14 ]; then
  echo "WARN: $MOD_DIR is written for Odoo $mver but -v $VER was given" >&2
fi
[ -n "$VER" ] || die "cannot detect Odoo version — pass -v N"

ROOT="$(root_of "$VER")"; CONF="$(conf_of "$VER")"; PY="$(py_of "$VER")"
[ -f "$ROOT/odoo-bin" ] || die "no odoo-bin in $ROOT"
[ -f "$CONF" ] || die "no config $CONF"

# addons path: add the module's parent dir if odoo.conf doesn't already include it
PARENT="$(dirname "$MOD_DIR")"
CONF_ADDONS="$(conf_get "$CONF" addons_path | tr -d ' ')"
ADDONS_ARG=()
NEW_ADDONS="$CONF_ADDONS"
case ",$CONF_ADDONS," in *",$PARENT,"*) ;; *) NEW_ADDONS="$PARENT,$NEW_ADDONS";; esac
if [ -n "$EXTRA_ADDONS" ]; then
  EA="$(cd "$EXTRA_ADDONS" && pwd)"
  case ",$NEW_ADDONS," in *",$EA,"*) ;; *) NEW_ADDONS="$NEW_ADDONS,$EA";; esac
fi
[ "$NEW_ADDONS" != "$CONF_ADDONS" ] && ADDONS_ARG=(--addons-path="$NEW_ADDONS")

# database: explicit > remembered > fail with list
if [ -z "$DB" ]; then
  DB="$(awk -F'\t' -v m="$MODULE" -v v="$VER" '$1==m && $2==v {d=$3} END{print d}' "$DB_MEMORY")"
fi
if [ -z "$DB" ]; then
  echo "No database given for $MODULE (Odoo $VER). Available databases:" >&2
  psql_v "$VER" "select datname from pg_database where not datistemplate and datname<>'postgres' order by 1" | sed 's/^/  /' >&2
  die "re-run with -d DB"
fi
if [ "$(psql_v "$VER" "select 1" "$DB")" != 1 ]; then
  if [ -n "$(psql_v "$VER" "select 1")" ]; then
    die "database '$DB' does not exist (or no access) — use --list-dbs -v $VER"
  fi
  echo "WARN: postgres not reachable with odoo.conf credentials — cannot verify '$DB'" >&2
fi
if [ "$DRY" = 0 ]; then
awk -F'\t' -v m="$MODULE" -v v="$VER" '!($1==m && $2==v)' "$DB_MEMORY" > "$DB_MEMORY.tmp"
printf '%s\t%s\t%s\t%s\n' "$MODULE" "$VER" "$DB" "$MOD_DIR" >> "$DB_MEMORY.tmp"; mv "$DB_MEMORY.tmp" "$DB_MEMORY"
fi

STATE="$(psql_v "$VER" "select state from ir_module_module where name='$MODULE'" "$DB")"
[ -z "$MODE" ] && { [ -d "$MOD_DIR/tests" ] && MODE=test || MODE=upgrade; }
INSTALL_FLAG="-u"; [ "$STATE" != "installed" ] && [ "$STATE" != "to upgrade" ] && INSTALL_FLAG="-i"
[ "$MODE" = install ] && INSTALL_FLAG="-i"

CMD=("$PY" "$ROOT/odoo-bin" -c "$CONF" -d "$DB" "${ADDONS_ARG[@]}")
case "$MODE" in
  test)    CMD+=("$INSTALL_FLAG" "$MODULE" --test-enable --test-tags "${TAGS:-/$MODULE}" --stop-after-init --http-port "${PORT:-$((18000 + VER))}");;
  upgrade|install) CMD+=("$INSTALL_FLAG" "$MODULE" --stop-after-init --http-port "${PORT:-$((18000 + VER))}");;
  run)     CMD+=("$INSTALL_FLAG" "$MODULE"); [ -n "$PORT" ] && CMD+=(--http-port "$PORT");;
  *) die "bad mode $MODE";;
esac

TS="$(date +%Y%m%d-%H%M%S)"
LOG="$STATE_DIR/logs/$MODULE-$MODE-$TS.log"

echo "odoo $VER | db=$DB | module=$MODULE ($STATE→$INSTALL_FLAG) | mode=$MODE"
echo "dir: $MOD_DIR"
if [ "$DRY" = 1 ]; then printf '%q ' "${CMD[@]}"; echo; exit 0; fi

cd "$ROOT" || die "cd $ROOT"
ln -sfn "$LOG" "$STATE_DIR/logs/last.log"

if [ "$MODE" = run ]; then
  pidf="$STATE_DIR/run-$MODULE.pid"
  kill_server "$pidf" && sleep 2
  nohup "${CMD[@]}" > "$LOG" 2>&1 &
  echo $! > "$pidf"
  for _ in $(seq 1 90); do
    grep -qE "HTTP service .* running|Modules loaded|Traceback|CRITICAL" "$LOG" && break
    kill -0 "$(cat "$pidf")" 2>/dev/null || break; sleep 1
  done
  RC=0
  if ! kill -0 "$(cat "$pidf")" 2>/dev/null; then
    RC=1; rm -f "$pidf"; echo "RESULT: FAIL (server exited)"; tail -5 "$LOG" | cut -c1-300
  elif grep -qE "Traceback|CRITICAL|ERROR" "$LOG"; then
    RC=1; echo "RESULT: FAIL (server started with errors)"; grep -nE "ERROR|CRITICAL" "$LOG" | head -20
  else
    echo "RESULT: RUNNING  http://localhost:${PORT:-$(conf_or "$CONF" http_port 8069)}  pid=$(cat "$pidf")"
  fi
  echo "log: $LOG   (stop: odoo-test.sh $MODULE -m stop)"
  exit $RC
fi

START=$(date +%s)
"${CMD[@]}" > "$LOG" 2>&1
RC=$?
DUR=$(( $(date +%s) - START ))

# ---------- short summary ----------
ERRS=$(grep -cE " (ERROR|CRITICAL) " "$LOG")
WARNS=$(grep -cE " WARNING " "$LOG")
# module warnings: match the module name AFTER the "LEVEL dbname" prefix (db names often contain it)
modwarn() { awk -v mod="$MODULE" '/ WARNING / { r=$0; sub(/^.* WARNING [^ ]+ /,"",r); if (index(r,mod) && r !~ /Missing `(author|license)` key/) print }' "$LOG"; }
MOD_WARNS=$(modwarn | wc -l)
FAILS=$(grep -cE "^(FAIL|ERROR): |odoo\.tests\.[a-z_.]*: (FAIL|ERROR):" "$LOG")
TESTLINE=$(grep -E "Ran [0-9]+ tests?|[0-9]+ failed, [0-9]+ error\(s\) of [0-9]+ tests|tests? when loading database" "$LOG" | tail -2)

# Odoo exits 0 when it cannot find the module — that is not a pass
IGNORED=$(grep "invalid module names, ignored" "$LOG" | grep -cw -- "$MODULE")
if [ $RC -eq 0 ] && [ "$ERRS" -eq 0 ] && [ "$IGNORED" -eq 0 ]; then VERDICT=PASS; else VERDICT=FAIL; fi
echo "RESULT: $VERDICT  (exit=$RC, ${DUR}s, errors=$ERRS, warnings=$WARNS [$MOD_WARNS from $MODULE], test-failures=$FAILS)"
[ -n "$TESTLINE" ] && echo "$TESTLINE" | sed 's/^.*odoo[^:]*: /tests: /'

if [ "$MODE" = test ] && ! grep -qE "Ran [1-9][0-9]* tests?|of [1-9][0-9]* tests" "$LOG"; then
  echo "WARN: no tests ran (check tests/__init__.py imports and --tags)"
fi

if [ "$VERDICT" = FAIL ] || [ "$MOD_WARNS" -gt 0 ]; then
  echo "---- details (trimmed) ----"
  # error/critical lines + the traceback blocks that follow them, + module warnings
  awk -v mod="$MODULE" -v max="$MAXL" '
    function out(s){ if (n<max) { print substr(s,1,300); n++ } }
    / (ERROR|CRITICAL) /          { out($0); tb=1; next }
    / WARNING / { r=$0; sub(/^.* WARNING [^ ]+ /,"",r); tb=0
                  if (index(r,mod) && r !~ /Missing `(author|license)` key/) out($0); next }
    /^[0-9]{4}-[0-9]{2}-[0-9]{2} / { tb=0; next }
    tb                            { out($0) }
    END { if (n>=max) print "... (truncated, see full log)" }
  ' "$LOG"
fi
echo "log: $LOG"
[ "$VERDICT" = PASS ] && exit 0 || exit 1
