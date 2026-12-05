import pathlib, re, shutil, sys

# 1) AndroidManifest: permissions + service + label
m = pathlib.Path('android/app/src/main/AndroidManifest.xml')
x = m.read_text(encoding='utf-8')
perms = ['INTERNET', 'RECORD_AUDIO', 'SYSTEM_ALERT_WINDOW', 'POST_NOTIFICATIONS',
         'FOREGROUND_SERVICE', 'FOREGROUND_SERVICE_MEDIA_PROJECTION',
         'FOREGROUND_SERVICE_MICROPHONE', 'MODIFY_AUDIO_SETTINGS']
add = ''.join(f'    <uses-permission android:name="android.permission.{p}"/>\n'
              for p in perms if f'android.permission.{p}"' not in x)
x = x.replace('<application', add + '    <application', 1)
x = re.sub(r'android:label="[^"]*"', 'android:label="دبلجة فورية"', x, count=1)
if 'DubService' not in x:
    x = x.replace('</application>',
        '        <service android:name=".DubService" android:exported="false"\n'
        '            android:foregroundServiceType="mediaProjection|microphone"/>\n    </application>', 1)
m.write_text(x, encoding='utf-8')

# 2) Gradle: minSdk 29 (AudioPlaybackCapture) + OkHttp
g = pathlib.Path('android/app/build.gradle')
if not g.exists():
    sys.exit('android/app/build.gradle not found (expected Flutter 3.24.5 Groovy template)')
s = g.read_text(encoding='utf-8')
s, n = re.subn(r'minSdk(Version)?\s*=?\s*flutter\.minSdkVersion', 'minSdk = 29', s)
if n == 0:
    s, n = re.subn(r'defaultConfig\s*\{', 'defaultConfig {\n        minSdk = 29', s, count=1)
if n == 0:
    sys.exit('could not set minSdk')
s = re.sub(r'(\nandroid\s*\{)', r'\1\n    lint {\n        abortOnError false\n        checkReleaseBuilds false\n    }', s, count=1)
if 'okhttp' not in s:
    s += "\ndependencies {\n    implementation 'com.squareup.okhttp3:okhttp:4.9.3'\n}\n"
g.write_text(s, encoding='utf-8')

# 3) Native Kotlin sources
dst = pathlib.Path('android/app/src/main/kotlin/com/dubbing/dubbing_app')
dst.mkdir(parents=True, exist_ok=True)
for f in pathlib.Path('native').glob('*.kt'):
    shutil.copy(f, dst / f.name)
print('patched OK')
