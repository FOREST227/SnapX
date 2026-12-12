"""Source gate. Runtime isolation and the sentinel check are separate requirements."""
import plistlib
import re
import sys
from pathlib import Path
root = Path(__file__).resolve().parents[1]
errors = []
for area in ('Sources','Tests'):
    for file in (root/area).rglob('*.swift'):
        source = file.read_text()
        rules = [r'ScreenshotHistory\s*\.\s*shared\b',r'XCTestConfigurationFilePath']
        if area == 'Tests':
            rules += [r'UserDefaults\.standard',r'NSPasteboard\.general']
        if file.parent.name == 'SnapXCore':
            rules += [r'import (AppKit|SwiftUI|ScreenCaptureKit|Vision)',r'FileManager\.default']
        if file.name in ['CaptureCoordinator.swift','ScreenCaptureBridge.swift']:
            rules += [r'DispatchSemaphore',r'\.wait\(']
        for rule in rules:
            if re.search(rule, source):
                errors.append(str(file.relative_to(root)) + ': ' + rule)
plist = plistlib.loads((root/'Packaging/SnapX-Info.plist').read_bytes())
v = plist['CFBundleShortVersionString']
major = plist['LSMinimumSystemVersion'].split('.')[0]
if '.macOS(.v'+major+')' not in (root/'Package.swift').read_text() or 'macOS '+major+' 或更新版本' not in (root/'README.md').read_text():
    errors.append('deployment target mismatch')
if not (root/'release'/('v'+v)/'RELEASE.md').is_file():
    errors.append('missing release notes for ' + v)
if errors:
    sys.exit('\n'.join(errors))
print('PASS: source boundaries, deployment target, release notes',v)
