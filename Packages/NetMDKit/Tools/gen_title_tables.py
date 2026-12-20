# Erzeugt Sources/NetMDKit/TitleTables.swift aus utils.ts von netmd-js.
# Aufruf: python3 Tools/gen_title_tables.py pfad/zu/netmd-js/src/utils.ts > Sources/NetMDKit/TitleTables.swift
import re, sys, unicodedata
src = open(sys.argv[1], encoding='utf-8').read()

STR = r"'((?:[^'\\]|\\.)*)'|\"((?:[^\"\\]|\\.)*)\""
def unescape(s):
    out=''; i=0
    while i < len(s):
        c=s[i]
        if c=='\\':
            n=s[i+1]
            if n=='u': out+=chr(int(s[i+2:i+6],16)); i+=6; continue
            out+={'n':'\n','t':'\t'}.get(n,n); i+=2; continue
        out+=c; i+=1
    return out

def obj(name, after=None):
    start = src.index(after) if after else 0
    m = re.compile(r'const ' + name + r': \{ \[key: string\]: (?:string|number) \} = \{(.*?)\};', re.S).search(src, start)
    assert m, name
    body = m.group(1)
    pairs=[]
    for km in re.finditer(r'(?:' + STR + r')\s*:\s*(?:' + STR + r'|(\d+))', body):
        k = unescape(km.group(1) if km.group(1) is not None else km.group(2))
        if km.group(5) is not None: v = int(km.group(5))
        else: v = unescape(km.group(3) if km.group(3) is not None else km.group(4))
        pairs.append((k,v))
    return pairs

def lit(s):
    out='"'
    for ch in s:
        cat=unicodedata.category(ch)
        if ch in '"\\': out+='\\'+ch
        elif cat[0] in 'MZC' or ch in 'ﾞﾟ': out+='\\u{%04X}'%ord(ch)
        else: out+=ch
    return out+'"'

def emit(name, pairs, valtype='String'):
    lines=[f'    static let {name}: [(String, {valtype})] = [']
    row=[]
    for k,v in pairs:
        row.append(f'({lit(k)}, {lit(v) if isinstance(v,str) else v})')
        if len(row)==6: lines.append('        '+', '.join(row)+','); row=[]
    if row: lines.append('        '+', '.join(row)+',')
    lines.append('    ]')
    return '\n'.join(lines)

hw = obj('mappings', 'export function sanitizeHalfWidthTitle'); jp = obj('mappingsJP'); ru = obj('mappingsRU'); de = obj('mappingsDE'); mb = obj('multiByteChars')
hand = re.search(r"const handakutenPossible = '([^']*)'", src).group(1)
dak = re.search(r"const dakutenPossible = '([^']*)'", src).group(1)
print('''// Zuordnungstabellen aus utils.ts (netmd-js 4.4.1, GPL-2.0), erzeugt mit
// Tools/gen_title_tables.py. Nicht von Hand ändern. Reihenfolge wie im Original; bei
// doppelten Schlüsseln gilt wie in JavaScript der letzte Eintrag.

enum TitleTables {''')
print(emit('halfWidth', hw)); print()
print(emit('fullWidthJP', jp)); print()
print(emit('fullWidthRU', ru)); print()
print(emit('fullWidthDE', de)); print()
print(emit('multiByteChars', mb, 'Int')); print()
print(f'    static let handakutenPossible = {lit(hand)}')
print(f'    static let dakutenPossible = {lit(dak)} + handakutenPossible')
print('}')
