#!/usr/bin/env python3
"""Registers a Swift source file in a Flutter runner's Xcode project.

Usage: tool/add_swift_file.py <path/to/project.pbxproj> <FileName.swift> <AnchorFile.swift>
The new file is added next to <AnchorFile.swift> (same group, same target).
Idempotent: does nothing if the file is already referenced.
"""
import hashlib, re, sys

pbx, name, anchor = sys.argv[1:4]
s = open(pbx).read()
if f'/* {name} */' in s:
    print(f'{name} already in project'); sys.exit(0)

def uid(seed):
    return hashlib.sha1(f'{pbx}:{name}:{seed}'.encode()).hexdigest()[:24].upper()
ref, build = uid('ref'), uid('build')

m = re.search(r'(\w{24}) /\* ' + re.escape(anchor) + r' in Sources \*/ = \{isa = PBXBuildFile; fileRef = (\w{24})', s)
if not m: sys.exit(f'anchor {anchor} not found')
anchor_build, anchor_ref = m.group(1), m.group(2)

s = s.replace('/* Begin PBXBuildFile section */',
  f'/* Begin PBXBuildFile section */\n\t\t{build} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {ref} /* {name} */; }};', 1)
s = s.replace('/* Begin PBXFileReference section */',
  f'/* Begin PBXFileReference section */\n\t\t{ref} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {name}; sourceTree = "<group>"; }};', 1)
# group membership: after the anchor's file reference line inside a children list
s = re.sub(r'(\n(\t+)' + anchor_ref + r' /\* ' + re.escape(anchor) + r' \*/,)',
           lambda mm: mm.group(1) + f'\n{mm.group(2)}{ref} /* {name} */,', s, count=1)
# sources phase membership
s = re.sub(r'(\n(\t+)' + anchor_build + r' /\* ' + re.escape(anchor) + r' in Sources \*/,)',
           lambda mm: mm.group(1) + f'\n{mm.group(2)}{build} /* {name} in Sources */,', s, count=1)
open(pbx, 'w').write(s)
print(f'added {name}')
