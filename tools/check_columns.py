#!/usr/bin/env python3
"""
Static column check for the ETL framework.

Catches the class of bug that grate reports as "Invalid column name" - a view
or procedure referencing a column that does not exist on its source object.

Worth having because CREATE PROCEDURE uses deferred name resolution: a bad
column reference inside a proc deploys cleanly and only fails at runtime,
possibly weeks later. This finds those at commit time.

Usage:  python3 tools/check_columns.py [db_directory]
Exit code 1 if any problem is found, so it can gate a pipeline.
"""
import re, sys, pathlib, collections

db = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else 'db')
cols = collections.defaultdict(set)

TYPES = r'UNIQUEIDENTIFIER|BIGINT|INT|SMALLINT|TINYINT|NVARCHAR|VARCHAR|DATETIME2|DATE|BIT|DECIMAL|NUMERIC|FLOAT|ROWVERSION'

for f in sorted((db / 'up').glob('*.sql')):
    for m in re.finditer(r'CREATE TABLE (\w+)\.(\w+)\s*\((.*?)\n\);', f.read_text(), re.S):
        obj = f'{m.group(1).lower()}.{m.group(2).lower()}'
        for line in m.group(3).split('\n'):
            cm = re.match(rf'(\w+)\s+({TYPES})', line.strip(), re.I)
            if cm:
                cols[obj].add(cm.group(1).lower())

def outer_select_columns(body):
    out = set()
    blocks = list(re.finditer(r'\nSELECT\b(.*?)\nFROM\b', body, re.S | re.I))
    if not blocks:
        return out
    for line in blocks[-1].group(1).split('\n'):
        line = line.strip().rstrip(',')
        if not line or line.startswith(('/*', '*', '--')):
            continue
        a = re.search(r'\bAS\s+(\w+)\s*$', line, re.I)
        if a:
            out.add(a.group(1).lower())
            continue
        p = re.match(r'^(?:\w+\.)?(\w+)$', line)
        if p:
            out.add(p.group(1).lower())
    return out

problems = []

def check(f, body):
    alias = {m.group(3).lower(): f'{m.group(1).lower()}.{m.group(2).lower()}'
             for m in re.finditer(r'\b(?:FROM|JOIN|UPDATE)\s+(\w+)\.(\w+)\s+AS\s+(\w+)', body, re.I)}
    derived = {d.lower() for d in re.findall(r'\)\s*AS\s+(\w+)', body)}

    for m in re.finditer(r'\b(\w+)\.(\w+)\b', body):
        a, c = m.group(1).lower(), m.group(2).lower()
        if a in derived or a not in alias:
            continue
        known = cols.get(alias[a])
        if known and c not in known:
            problems.append(f'{f.name}: {a}.{m.group(2)} -> {alias[a]} has no column of that name')

    for m in re.finditer(r'INSERT\s+INTO\s+(\w+)\.(\w+)\s*\(([^;]*?)\)\s*(?:VALUES|SELECT)', body, re.I | re.S):
        tgt = f'{m.group(1).lower()}.{m.group(2).lower()}'
        known = cols.get(tgt)
        if not known:
            continue
        for c in re.findall(r'\w+', m.group(3)):
            if c.lower() not in known:
                problems.append(f'{f.name}: INSERT INTO {tgt} references unknown column {c}')

# Views first, in deployment order, so view-on-view references resolve.
for f in sorted((db / 'views').glob('*.sql')):
    body = f.read_text()
    check(f, body)
    vm = re.search(r'CREATE OR ALTER VIEW (\w+)\.(\w+)', body, re.I)
    if vm:
        cols[f'{vm.group(1).lower()}.{vm.group(2).lower()}'] = outer_select_columns(body)

for f in sorted((db / 'sprocs').glob('*.sql')):
    check(f, f.read_text())

seen = []
for p in problems:
    if p not in seen:
        seen.append(p)

for p in seen:
    print(p)

print(f'{len(seen)} problem(s) found.' if seen else 'No column problems found.')
sys.exit(1 if seen else 0)
