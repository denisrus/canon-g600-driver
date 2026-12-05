#!/usr/bin/env python3
"""Length-aware Canon IVEC analysis. Treat captures as data, never execute them."""
import argparse
import hashlib
import json
from pathlib import Path
import xml.etree.ElementTree as ET

COMMON = 'http://www.canon.com/ns/cmd/2008/07/common/'
VOLATILE = {'job_description', 'datetime'}
PRIVATE = {'job_description', 'datetime', 'jobname', 'username', 'computername', 'jkey1'}

def local(tag):
    return tag.rsplit('}', 1)[-1]

def parse(data):
    """Return (XML root, raw payload) pairs, skipping binary by declared length."""
    records, position = [], 0
    while position < len(data):
        if not data.startswith(b'<?xml', position):
            raise ValueError(f'expected XML at byte {position}')
        end = data.find(b'</cmd>', position, min(len(data), position + 1024 * 1024))
        if end < 0:
            raise ValueError(f'unterminated XML at byte {position}')
        end += len(b'</cmd>')
        xml = data[position:end]
        if b'<!DOCTYPE' in xml.upper() or b'<!ENTITY' in xml.upper():
            raise ValueError('DTD/entity declarations are not supported')
        root = ET.fromstring(xml)
        if root.tag != 'cmd':
            raise ValueError('unexpected root element')
        operation = root.find(f'.//{{{COMMON}}}operation')
        if operation is None or not operation.text:
            raise ValueError('missing operation')
        sizes = root.findall(f'.//{{{COMMON}}}datasize')
        if len(sizes) > 1 or (sizes and operation.text != 'SendData'):
            raise ValueError('invalid datasize placement')
        size = int(sizes[0].text) if sizes else 0
        if size < 0 or size > len(data) - end:
            raise ValueError(f'invalid/truncated payload at byte {end}')
        records.append((root, data[end:end + size]))
        position = end + size
    if not records:
        raise ValueError('empty capture')
    return records

def fields(root):
    # Preserve qualified names: ivec and vcn elements need not be interchangeable.
    return {e.tag: e.text for e in root.iter() if len(e) == 0}

def summary(data):
    records = parse(data)
    payloads = [body for _, body in records if body]
    settings = [{local(k): v for k, v in fields(root).items() if local(k) not in PRIVATE}
                for root, _ in records if root.find(f'.//{{{COMMON}}}operation').text == 'SetConfiguration']
    return {
        'bytes': len(data), 'sha256': hashlib.sha256(data).hexdigest(),
        'commands': len(records), 'payload_chunks': len(payloads),
        'payload_bytes': sum(map(len, payloads)),
        'payload_sha256': hashlib.sha256(b''.join(payloads)).hexdigest(),
        'formats': sorted({e.text for root, _ in records
                           for e in root.iter() if local(e.tag) == 'format'}),
        'settings': settings,
    }

def compare(a, b):
    aa, bb = parse(a), parse(b)
    changes = []
    for index, ((x, _), (y, _)) in enumerate(zip(aa, bb)):
        xf, yf = fields(x), fields(y)
        for key in sorted(xf.keys() | yf.keys()):
            if local(key) not in VOLATILE and xf.get(key) != yf.get(key):
                changes.append({'command': index, 'field': key,
                                'from': '[redacted]' if local(key) in PRIVATE else xf.get(key),
                                'to': '[redacted]' if local(key) in PRIVATE else yf.get(key)})
    def normalised(root):
        copy = ET.fromstring(ET.tostring(root))
        for e in copy.iter():
            if local(e.tag) in VOLATILE or e.tag == f'{{{COMMON}}}printquality':
                e.text = '[normalised]'
        return ET.tostring(copy)
    return {'command_counts_equal': len(aa) == len(bb),
            'commands_identical_ignoring_uuid_time_quality':
                [normalised(r) for r, _ in aa] == [normalised(r) for r, _ in bb],
            'payload_chunks_identical': [p for _, p in aa if p] == [p for _, p in bb if p],
            'nonvolatile_leaf_changes': changes}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('captures', nargs='+', type=Path)
    args = parser.parse_args()
    data = [(p.name, p.read_bytes()) for p in args.captures]
    report = {'captures': {name: summary(blob) for name, blob in data},
              'comparisons_to_first': {name: compare(data[0][1], blob) for name, blob in data[1:]}}
    print(json.dumps(report, indent=2))

if __name__ == '__main__':
    main()
