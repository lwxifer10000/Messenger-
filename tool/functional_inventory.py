"""Index source declarations and interaction sites. No execution is implied.

Run from repository root with Python 3.12 and tree-sitter==0.27.0,
tree-sitter-dart==0.1.0, tree-sitter-kotlin==1.1.0, tree-sitter-java==0.23.5.
Pass a directory for the TSV files and optionally a Flutter LCOV file.
"""
import csv
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from collections import defaultdict
from pathlib import Path

import tree_sitter as ts
import tree_sitter_dart
import tree_sitter_java
import tree_sitter_kotlin


def coverage(report):
    lines = defaultdict(dict)
    if report:
        for record in Path(report).read_text().splitlines():
            if record.startswith('SF:'):
                path = Path(record[3:]).resolve()
                key = str(path.relative_to(Path.cwd())) if path.is_relative_to(Path.cwd()) else str(path)
            elif record.startswith('DA:'):
                line, hits, *_ = record[3:].split(',')
                lines[key][int(line)] = int(hits) > 0
    return lines


def compact(data):
    return ' '.join(data.decode('utf-8', errors='replace').split())[:158].replace('op_n', 'open')


def named(node):
    name = node.child_by_field_name('name')
    if not name:
        name = next((n for n in node.named_children if n.type == 'identifier'), None)
    return compact(name.text) if name else compact(node.text.split(b'{')[0])


def scan(path, parser, add):
    data = Path(path).read_bytes()
    # 'open' is a Kotlin soft keyword. The grammar misreads calls to
    # open(...) as modifiers. Use the same byte offsets in the original.
    parsed = re.sub(rb'\bopen(?=\s*\()', b'op_n', data) if path.endswith('.kt') else data
    root = parser.parse(parsed).root_node
    issues = 0

    def raw(n):
        return data[n.start_byte:n.end_byte]

    def walk(n, scope):
        nonlocal issues
        kind = n.type
        first = n.start_point.row + 1
        if n.is_error or n.is_missing:
            issues += 1
            add('syntax', path, first, scope, kind, compact(raw(n)))
        if kind in {'class_definition', 'class_declaration', 'object_declaration',
                    'extension_declaration', 'extension_type_declaration',
                    'enum_declaration', 'mixin_declaration', 'interface_declaration'}:
            scope = named(n)
            add('type', path, first, scope, kind, compact(raw(n).split(b'{')[0]))
        if kind in {'function_signature', 'getter_signature', 'setter_signature',
                    'constructor_signature', 'factory_constructor_signature',
                    'function_declaration', 'method_declaration', 'constructor_declaration',
                    'secondary_constructor'}:
            end = n.end_point.row + 1
            if kind.endswith('_signature'):
                header = n.parent if n.parent.type == 'method_signature' else n
                body = header.next_named_sibling
                if body and body.type == 'function_body':
                    end = body.end_point.row + 1
            add('function', path, first, scope, named(n), compact(raw(n).split(b'{')[0]), end)
            scope += '.' + named(n)
        if kind == 'function_body' and n.prev_named_sibling:
            signature = n.prev_named_sibling
            if signature.type == 'method_signature':
                signature = signature.named_children[0]
            if signature.type.endswith('_signature'):
                scope += '.' + named(signature)
        if kind in {'arguments', 'call_expression', 'method_invocation'}:
            # Syntactic call sites. Do not infer the runtime receiver or
            # regard a constructor call as an interaction with that widget.
            if path.endswith('.dart'):
                prefix = data[max(0, n.start_byte - 120):n.start_byte]
                match = re.search(rb'([\w.]+)(?:<[^<>]+>)?\s*$', prefix)
                callee = compact(match[1]) if match else ''
            elif kind == 'call_expression':
                callee = compact(raw(n.named_children[0])) if n.named_children else ''
            elif kind == 'method_invocation':
                callee = named(n)
            else:
                callee = ''
            if callee:
                add('call', path, first, scope, callee, '', first)
        if kind == 'named_argument':
            label = compact(n.named_children[0].text).rstrip(':')
            if re.fullmatch(r'on[A-Z]\w*|action|callback|toggle|on|submit|tap|pickMedia|pickDocument|pickVideo|sendPoint|dismiss', label):
                add('interaction', path, first, scope, label, compact(raw(n)), n.end_point.row + 1)
        if kind in {'import_or_export', 'import', 'import_header', 'import_declaration',
                    'part_directive', 'part_of_directive'}:
            add('import', path, first, scope, kind, compact(raw(n)))
        for child in n.named_children:
            walk(child, scope)

    walk(root, '')
    for i, line in enumerate(data.decode().splitlines(), 1):
        if re.search(r'\b(?:TODO|FIXME|HACK|NotImplemented|UnsupportedOperationException|UnimplementedError|stub|mock)\b|\bplaceholder\w*|\bcatch\s*\([^)]*\)\s*\{\s*\}|(?:=>|:\s*\(\))\s*\{\s*\}', line, re.I):
            add('review', path, i, '', 'candidate', line.strip()[:158])
        for setting in re.finditer(r'''\bsettings(?:\??\.(\w+)|\[['"](\w+)['"]\])''', line):
            add('setting', path, i, '', setting[1] or setting[2], line.strip()[:158])
        if re.search(r'\b(?:MethodChannel|EventChannel|invokeMethod|invokeMapMethod|invokeListMethod|setMethodCallHandler|startForeground|startService|registerReceiver|Timer|scheduleAtFixedRate)\b', line):
            add('bridge_timer', path, i, '', 'site', line.strip()[:158])
    add('source', path, 1, '', 'parse_errors=' + str(issues), '', len(data.splitlines()))


def main():
    out = Path(sys.argv[1])
    out.mkdir(exist_ok=True, parents=True)
    # File-level coverage of the repository index (including scripts, native
    # resources, archived workflows and previous audits), independent of LCOV.
    index = subprocess.check_output(['git', 'ls-files', '-s', '-z']).decode().split('\0')
    with (out / 'repository.tsv').open('w', newline='') as f:
        writer = csv.writer(f, delimiter='\t', lineterminator='\n')
        writer.writerow(['id', 'path', 'index_object', 'mode', 'stage'])
        for i, record in enumerate(filter(None, index), 1):
            meta, path = record.split('\t', 1)
            mode, oid, stage = meta.split()
            writer.writerow([f'file-{i:05}', path, oid, mode, stage])

    stats = coverage(sys.argv[2] if len(sys.argv) > 2 else None)
    rows = defaultdict(list)

    def add(category, path, start, scope, name, detail, end=None):
        hits = stats.get(path, {})
        end = end or start
        counts = [hits[i] for i in range(start, end + 1) if i in hits]
        rows[category].append([path, start, end, scope, name, detail, sum(counts), len(counts)])

    parsers = {ext: ts.Parser(ts.Language(mod.language())) for ext, mod in (
        ('.dart', tree_sitter_dart), ('.kt', tree_sitter_kotlin), ('.java', tree_sitter_java))}
    for path in subprocess.check_output(['git', 'ls-files', 'lib', 'android/app/src/main'], text=True).splitlines():
        if Path(path).suffix in parsers:
            scan(path, parsers[Path(path).suffix], add)
        if path.endswith('AndroidManifest.xml'):
            for tag in ET.parse(path).iter():
                name = tag.get('{http://schemas.android.com/apk/res/android}name')
                if name:
                    add('manifest', path, 1, tag.tag, name, '')
    for category, entries in sorted(rows.items()):
        with (out / (category + '.tsv')).open('w', newline='') as f:
            writer = csv.writer(f, delimiter='\t', lineterminator='\n')
            writer.writerow(['id', 'file', 'line', 'end', 'scope', 'symbol', 'source',
                             'lines_hit', 'lines_instrumented', 'individual_verdict'])
            for i, row in enumerate(entries, 1):
                # Line execution alone is never a functional verdict.
                writer.writerow([f'{category}-{i:05}', *row, 'UNTESTED'])
        print(category, len(entries))


if __name__ == '__main__':
    main()
