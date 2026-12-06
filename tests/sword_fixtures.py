"""Writers for tiny SWORD modules in the formats server/sword.py reads, filled with made-up text."""
import struct
import zlib


def commentary(folder, testament, layout, texts, wide=False):
    """texts: {index: text} (str, written as UTF-8, or bytes as they are); equal texts at
    consecutive indexes are written once and shared, as SWORD does for a comment on a range."""
    folder.mkdir(parents=True, exist_ok=True)
    block, entries, seen = b'', [], {}
    for i in range(len(layout)):
        text = texts.get(i)
        if text is None:
            entries.append((0, 0, 0))
            continue
        if text not in seen:
            raw = text if isinstance(text, bytes) else text.encode()
            seen[text] = (len(block), len(raw))
            block += raw
        entries.append((0, *seen[text]))
    packed = zlib.compress(block)
    (folder / f'{testament}.bzs').write_bytes(struct.pack('<III', 0, len(packed), len(block)))
    (folder / f'{testament}.bzz').write_bytes(packed)
    (folder / f'{testament}.bzv').write_bytes(b''.join(struct.pack('<III' if wide else '<IIH', *e) for e in entries))


def rawcom(folder, testament, layout, texts, wide=False):
    """An uncompressed RawCom (or, wide, RawCom4) commentary: texts as for commentary()."""
    folder.mkdir(parents=True, exist_ok=True)
    data, entries, seen = b'', [], {}
    for i in range(len(layout)):
        text = texts.get(i)
        if text is None:
            entries.append((0, 0))
            continue
        if text not in seen:
            seen[text] = (len(data), len(text.encode()))
            data += text.encode()
        entries.append(seen[text])
    (folder / testament).write_bytes(data)
    (folder / f'{testament}.vss').write_bytes(b''.join(struct.pack('<II' if wide else '<IH', *e) for e in entries))


def rawld(path, entries):
    """entries: {key: text}, each str (written as UTF-8) or bytes (written as they are)."""
    path.parent.mkdir(parents=True, exist_ok=True)
    data, index = b'', b''
    for key, text in entries.items():
        chunk = (key if isinstance(key, bytes) else key.encode()) + b'\n' + (text if isinstance(text, bytes) else text.encode())
        index += struct.pack('<IH', len(data), len(chunk))
        data += chunk
    path.with_suffix('.idx').write_bytes(index)
    path.with_suffix('.dat').write_bytes(data)


def zld(path, entries):
    path.parent.mkdir(parents=True, exist_ok=True)
    texts = [t.encode() for t in entries.values()]
    header = struct.pack('<I', len(texts))
    offset = 4 + 8 * len(texts)
    table, body = b'', b''
    for t in texts:
        table += struct.pack('<II', offset + len(body), len(t))
        body += t
    packed = zlib.compress(header + table + body)
    path.with_suffix('.zdt').write_bytes(packed)
    path.with_suffix('.zdx').write_bytes(struct.pack('<II', 0, len(packed)))
    keys, index = b'', b''
    for n, key in enumerate(entries):
        chunk = f'{key}\n'.encode() + struct.pack('<II', 0, n)
        index += struct.pack('<II', len(keys), len(chunk))
        keys += chunk
    path.with_suffix('.idx').write_bytes(index)
    path.with_suffix('.dat').write_bytes(keys)


def genbook(path, nodes):
    """A RawGenBook: nodes as [(depth, name, text)] in reading order, under a root. Each node in
    `.dat` is its parent, next sibling and first child (positions in `.idx`), its name and a zero
    byte, then 8 bytes of data: its text's offset and size in `.bdt`."""
    path.parent.mkdir(parents=True, exist_ok=True)
    tree = [(-1, '', '')] + list(nodes)
    parents, links = [], []
    for i, (depth, _, _) in enumerate(tree):
        if i == 0:
            links.append([-1, -1, -1])
            continue
        while parents and tree[parents[-1]][0] >= depth:
            parents.pop()
        parent = parents[-1] if parents else 0
        links.append([parent * 4, -1, -1])
        # This node is its parent's first child, or the next sibling of the one before it at its depth.
        siblings = [j for j in range(1, i) if links[j][0] == parent * 4]
        if siblings:
            links[siblings[-1]][1] = i * 4
        else:
            links[parent][2] = i * 4
        parents.append(i)
    data, records = b'', []
    for i, (depth, name, text) in enumerate(tree):
        raw = text.encode()
        user = struct.pack('<II', len(data), len(raw)) if i else b''
        data += raw
        records.append(struct.pack('<iii', *links[i]) + name.encode() + b'\0' + struct.pack('<H', len(user)) + user)
    offsets, dat = [], b''
    for record in records:
        offsets.append(len(dat))
        dat += record
    path.with_suffix('.dat').write_bytes(dat)
    path.with_suffix('.idx').write_bytes(b''.join(struct.pack('<I', o) for o in offsets))
    path.with_suffix('.bdt').write_bytes(data)
