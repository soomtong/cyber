"""Reads the backtraces of the cyber process from an exported time-profile table (record.sh).

A stack is a list of frame names, leaf first. The parse is cached next to the table as <xml>.pkl.
"""
import os, pickle, xml.etree.ElementTree as ET


def load(xml_path):
    cache = xml_path + '.pkl'
    if os.path.exists(cache) and os.path.getmtime(cache) > os.path.getmtime(xml_path):
        with open(cache, 'rb') as f:
            return pickle.load(f)
    root = ET.parse(xml_path).getroot()
    ids = {e.get('id'): e for e in root.iter() if e.get('id')}
    res = lambda e: ids[e.get('ref')] if e.get('ref') else e
    stacks = []
    for row in root.iter('row'):
        proc = row.find('process')
        bt = row.find('tagged-backtrace')
        if proc is None or bt is None:
            continue
        if 'cyber' not in (res(proc).get('fmt') or ''):
            continue
        names = [res(f).get('name') or '?' for f in res(bt).findall('frame')]
        if names:
            stacks.append(names)
    with open(cache, 'wb') as f:
        pickle.dump(stacks, f)
    return stacks
