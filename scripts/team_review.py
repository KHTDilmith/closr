"""Combine redacted Closr CSV reports. No network, storage, or third-party dependencies."""
import argparse
import csv
import hashlib
import json
import sys
from pathlib import Path

FIELDS = ('direction', 'type', 'entries', 'needs_attention', 'recorded_bytes', 'failed_recipients')
LIMITS = {'max_attention_percent', 'max_recorded_bytes', 'max_failed_recipients'}


def read_report(path):
    if path.stat().st_size > 4096:
        raise ValueError('Expected an aggregate CSV, not a raw transfer log')
    with path.open('r', encoding='utf-8-sig', newline='') as source:
        rows = csv.reader(source, strict=True)
        if tuple(next(rows, ())) != FIELDS:
            raise ValueError('Invalid CSV header; copy the complete Team review report')
        groups = {}
        for row in rows:
            if len(row) != len(FIELDS) or row[0] not in ('sent', 'received') or row[1] not in ('file', 'text'):
                raise ValueError('Invalid report row')
            key = (row[0], row[1])
            if key in groups:
                raise ValueError('Repeated group in a report')
            if not all(x.isascii() and x.isdecimal() and len(x) <= 20 for x in row[2:]):
                raise ValueError('Counters must be unsigned integers')
            counts = list(map(int, row[2:]))
            if not counts[0] or counts[1] > counts[0] or (counts[3] and not counts[1]):
                raise ValueError('Inconsistent activity counts')
            groups[key] = counts
        if not groups:
            raise ValueError('Report has no activity')
        return groups


def combine(paths, policy):
    if not isinstance(policy, dict) or not set(policy) <= LIMITS:
        raise ValueError('Unknown policy key or invalid policy object')
    if any(type(v) is not int or v < 0 for v in policy.values()) or policy.get('max_attention_percent', 0) > 100:
        raise ValueError('Limits must be nonnegative integers; percentage cannot exceed 100')
    groups = {}
    seen = set()
    for path in paths:
        identity = path.stat()
        key = (identity.st_dev, identity.st_ino)
        if key in seen:
            raise ValueError('Same report file supplied twice')
        seen.add(key)
        for group, counts in read_report(path).items():
            previous = groups.setdefault(group, [0] * 4)
            groups[group] = [a + b for a, b in zip(counts, previous)]
    if not groups:
        raise ValueError('No reports provided')
    entries, flagged, size, failed = map(sum, zip(*groups.values()))
    checks = {'max_attention_percent': (flagged * 100, entries),
              'max_recorded_bytes': (size, 1), 'max_failed_recipients': (failed, 1)}
    exceeded = sorted(k for k, threshold in policy.items() if checks[k][0] > threshold * checks[k][1])
    summary = [dict(zip(FIELDS, [*group, *counts])) for group, counts in sorted(groups.items())]
    result = dict(schema=1, reports=len(seen), entries=entries, needs_attention=flagged,
                  recorded_bytes=size, failed_recipients=failed, groups=summary,
                  limits=policy, exceeded=exceeded)
    # Reproducible snapshot fingerprint, not an authenticity claim.
    result['summary_sha256'] = hashlib.sha256(json.dumps(result, sort_keys=True).encode()).hexdigest()
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('reports', nargs='+', type=Path)
    parser.add_argument('--policy', type=Path, help='JSON limits file')
    args = parser.parse_args()
    try:
        policy = json.loads(args.policy.read_text(encoding='utf-8')) if args.policy else {}
        result = combine(args.reports, policy)
    except (ValueError, OSError, csv.Error) as error:
        parser.error(str(error))
    print(json.dumps(result, indent=2, sort_keys=True))
    return 1 if result['exceeded'] else 0


if __name__ == '__main__':
    sys.exit(main())
