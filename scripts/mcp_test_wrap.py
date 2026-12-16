"""Turn a pgTAP test file into one batch for the Supabase MCP `execute_sql` tool,
which returns only the last result set. Each assertion's TAP line is captured in a
temp table and returned at the end; the batch still ends in ROLLBACK.
Usage: python3 -I scripts/mcp_test_wrap.py supabase/tests/<file>.sql > /tmp/run.sql"""
import re, sys
s = open(sys.argv[1]).read()
s = s.replace("create temp table _ctx", "create temp table _tap (n serial, line text);\ngrant all on _tap, _tap_n_seq to authenticated, anon;\ncreate temp table _ctx", 1)
s = re.sub(r"^select (is|ok|lives_ok|throws_ok|results_eq|isnt|is_empty)\(", r"insert into _tap(line) select \1(", s, flags=re.M)
s = s.replace("select * from finish();", "insert into _tap(line) select * from finish();\nselect n, line from _tap order by n;")
s = "\n".join(l for l in s.splitlines() if not l.startswith("--"))
print(s)
