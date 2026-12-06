#!/usr/bin/env python3
"""Fake wol ops transport: writes only a test-supplied state, never starts an app."""
import argparse
import json
import os
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument('command', choices=['ops'])
parser.add_argument('file')
parser.add_argument('--json', action='store_true', required=True)
parser.add_argument('--dry-run', action='store_true')
parser.add_argument('--author', choices=['the author'], required=True)
parser.add_argument('--model', choices=['local-import'], required=True)
parser.add_argument('--request', required=True)
args = parser.parse_args()
state_path = Path(os.environ['PRAYER_FAKE_WOL_STATE'])
state = json.loads(state_path.read_text()) if state_path.exists() else dict(calls=[], applied=[], stopped=False,
                                                                         records={}, imports={})
batch = json.loads(Path(args.file).read_text())
ops = batch['ops']
assumed = batch.get('assumeUIDs', [])
state['calls'].append(dict(check=args.dry_run, count=len(ops), request=args.request, ops=ops, assumeUIDs=assumed))


def evaluate(op, plan, known, checking):
    status, problem = ('would' if checking else 'did'), None
    if op['op'] == 'recordImportItem':
        accepted = plan['imports'].get(op['recordUID'])
        if not accepted or accepted['contentHash'] != op['contentHash']:
            problem = 'tracker has no accepted import'
        else:
            status = 'skip'  # Mutation already saved this provenance atomically.
    else:
        parents = [op['prayerUID']] if op.get('prayerUID') else []
        if op['op'] == 'importPrayerHand':
            parents.extend(e['prayerUID'] for e in op['entries'] if e['prayerUID'])
        if any(uid not in known for uid in parents):
            problem = 'missing prayer parent'
        accepted = plan['imports'].get(op['uid'])
        if accepted and accepted['contentHash'] != op['source']['contentHash']:
            problem = 'changed import requires review from ' + str(accepted['lastImportedRevisionUID'])
        if not problem:
            if accepted:
                status = 'skip'
            else:
                record = dict(op)
                revision = f"imported/{op['uid']}/{op['source']['contentHash']}" if op['op'] == 'importPrayer' else None
                record['revisionUID'] = revision
                if op['op'] == 'importPrayerHand':
                    record['entriesJSON'] = json.dumps(op['entries'], ensure_ascii=False)
                    record['provenanceJSON'] = json.dumps(dict(version=1, rawEntries=op['rawEntries'], blocks=op['blocks']),
                                                          ensure_ascii=False)
                # Stand in for one save of records plus PrayerImportItem.
                plan['records'][op['uid']] = record
                plan['imports'][op['uid']] = dict(op['source'], recordUID=op['uid'], lastImportedRevisionUID=revision)
            known.add(op['uid'])
    return status, problem


# Every invocation preflights the whole file in a fresh, non-persistent plan.
# Real applies ignore assumptions even in this preflight.
plan = json.loads(json.dumps(state))
known = set(plan['records']) | (set(assumed) if args.dry_run else set())
results, problems = [], []
for i, op in enumerate(ops, 1):
    status, problem = evaluate(op, plan, known, True)
    results.append(dict(index=i, op=op['op'], status='problem' if problem else status, made={}))
    if problem:
        problems.append(problem)
        break
ran = False
if not args.dry_run and not problems:
    ran, results, known = True, [], set(state['records'])
    for i, op in enumerate(ops, 1):
        if not state['stopped'] and os.environ.get('PRAYER_FAKE_STOP_AT') == str(i):
            status, problem = 'problem', 'synthetic stopped batch'
            state['stopped'] = True
        else:
            status, problem = evaluate(op, state, known, False)
        results.append(dict(index=i, op=op['op'], status='problem' if problem else status, made={}))
        if problem:
            problems.append(problem)
            break
        if op not in state['applied']:
            state['applied'].append(op)
state_path.write_text(json.dumps(state))
print(json.dumps(dict(ran=ran, dry_run=args.dry_run, results=results, problems=problems,
                      status='checked' if args.dry_run else 'stopped' if problems else 'done')))
# Deliberately exits 0 even when stopped, just like the real wol transport can.
