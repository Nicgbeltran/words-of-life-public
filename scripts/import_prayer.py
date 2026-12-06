#!/usr/bin/env python3
"""Review a read-only Obsidian prayer import, then generate/apply native ops."""
import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from server import prayer_import  # noqa: E402


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--vault', required=True, help='explicit source vault; never modified')
    parser.add_argument('--out', required=True, help='private output directory outside the vault')
    parser.add_argument('--names', help='filled names.json (default: <out>/names.json)')
    parser.add_argument('--dates', help='filled dates.json (default: <out>/dates.json)')
    parser.add_argument('--dry-run', action='store_true', help='write review files; with --apply, check reviewed batches only')
    parser.add_argument('--apply', action='store_true', help='check and apply batches through wol, recording confirmations')
    parser.add_argument('--review-json', action='store_true', help='emit the local native guided-review contract; never applies')
    parser.add_argument('--wol', default=str(ROOT / 'scripts/wol'), help='wol executable (a fake can be supplied in tests)')
    args = parser.parse_args(argv)
    try:
        prepared = prayer_import.prepare(args.vault, args.out, args.dry_run, args.names, args.dates)
        if args.review_json:
            if args.apply:
                raise ValueError('--review-json cannot apply records')
            print(json.dumps(prayer_import.review_model(prepared), ensure_ascii=False, indent=2))
            return 0
        summary = dict(status='review' if args.dry_run else 'generated', counts=prepared['scanned']['counts'],
                       pending=len(prepared['scanned']['pending']), batches=len(prepared['files']),
                       revisions=len(prepared['revisions']), skipped=prepared['skipped'])
        if prepared['scanned']['pending'] and (not args.dry_run or args.apply):
            summary['status'] = 'needs-review'
        elif args.apply:
            summary.update(prayer_import.apply_batches(prepared, args.wol, args.dry_run))
        print(json.dumps(summary, ensure_ascii=False, indent=2))
        return 1 if summary['status'] in ('needs-review', 'stopped') else 0
    except (OSError, ValueError, TypeError, KeyError) as error:
        print(f'Prayer import: {error}', file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
