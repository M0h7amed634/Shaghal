#!/usr/bin/env bash
# Generate the Android Flutter project and prepare it for a release APK.
# Requirements: Flutter stable and Android SDK / command-line tools.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"

flutter create --platforms=android --project-name shaghal --org com.yalkhodary app
cp -R lib/. app/lib/
mkdir -p app/assets/icon
cp assets/icon/icon.png app/assets/icon/icon.png
cp flutter_launcher_icons.yaml app/

# Keep the repository's patched liquid_design package (Android-safe fallback).
mkdir -p app/packages
cp -R packages/liquid_design app/packages/liquid_design

cd app
flutter pub add flutter_riverpod media_kit media_kit_video media_kit_libs_video path_provider path file_picker:^10.0.0 audio_service audio_session audio_metadata_reader flutter_video_thumbnail_plus:^1.0.7 youtube_explode_dart:^3.1.0 webview_flutter:^4.14.0 dio:^5.11.1 app_links:^7.2.2 ffmpeg_kit_flutter_new:^5.0.0
flutter pub add 'liquid_design:{"path":"packages/liquid_design"}'
flutter pub add --dev flutter_launcher_icons

# The generated project is nested one level below the source repository.
# Use a local copy so pub can resolve the patched package in CI.
dart run flutter_launcher_icons

MANIFEST="android/app/src/main/AndroidManifest.xml"
python3 - <<'PY'
from pathlib import Path
p = Path("android/app/src/main/AndroidManifest.xml")
s = p.read_text()
s = s.replace(
    '<manifest xmlns:android="http://schemas.android.com/apk/res/android">',
    '<manifest xmlns:android="http://schemas.android.com/apk/res/android">\n'
    '    <uses-permission android:name="android.permission.INTERNET" />\n'
    '    <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />\n'
    '    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK" />\n'
    '    <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />\n'
    '    <uses-permission android:name="android.permission.WAKE_LOCK" />'
)
import re
s = re.sub(r'android:label="[^"]*"', 'android:label="Shaghal"', s, count=1)
def patch_main_activity(match):
    tag = match.group(0)
    if re.search(r'\\bandroid:launchMode=', tag):
        tag = re.sub(r'android:launchMode="[^"]*"', 'android:launchMode="singleTop"', tag, count=1)
    else:
        tag = tag[:-1] + ' android:launchMode="singleTop">'
    return tag

s, activity_count = re.subn(
    r'<activity\\b[^>]*android:name=".MainActivity"[^>]*>',
    patch_main_activity,
    s,
    count=1
)
if activity_count != 1:
    raise SystemExit("Could not locate generated MainActivity declaration")
needle = '        </activity>'
extra = '''
            <intent-filter>
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.BROWSABLE" />
                <data android:scheme="shaghal" />
            </intent-filter>
'''
s = s.replace(needle, extra + needle, 1)
# Register the background audio service required by audio_service.
service = '''
        <service
            android:name="com.ryanheise.audioservice.AudioService"
            android:foregroundServiceType="mediaPlayback"
            android:exported="true">
            <intent-filter>
                <action android:name="android.media.browse.MediaBrowserService" />
            </intent-filter>
        </service>
        <receiver
            android:name="com.ryanheise.audioservice.MediaButtonReceiver"
            android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MEDIA_BUTTON" />
            </intent-filter>
        </receiver>
'''
s = s.replace('</application>', service + '\n    </application>')
p.write_text(s)
# Fail early with the exact XML line/column if manifest edits are malformed.
import xml.etree.ElementTree as ET
try:
    ET.parse(p)
except ET.ParseError as exc:
    raise SystemExit(f'AndroidManifest.xml is invalid: {exc}')
PY

flutter pub get
# Remove Flutter's generated sample test, which still references the template MyApp.
rm -f test/widget_test.dart
flutter analyze --no-fatal-infos
flutter build apk --release
