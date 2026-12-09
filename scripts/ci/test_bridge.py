"""Прогон iOS-моста fd_bridge на macOS: тот же Python-код, JS решает JavaScriptCore."""
import json
import os
import subprocess
import sys
import tempfile

root, jsc = sys.argv[1], sys.argv[2]
sys.path.insert(0, os.path.join(root, 'Vendor', 'app_packages'))
sys.path.insert(0, os.path.join(root, 'iOS', 'python-app'))
import fd_bridge  # noqa: E402

js_calls = []


def eval_js(code):
    js_calls.append(len(code))
    r = subprocess.run([jsc], input=code, capture_output=True, text=True)
    return r.stdout if r.returncode == 0 else 'ERROR:' + r.stderr[-800:]


events = []
fd_bridge.init_callbacks(emit=lambda p: events.append(json.loads(p)), is_cancelled=lambda j: False,
                         eval_js=eval_js, cache_dir=tempfile.mkdtemp())

url = sys.argv[3] if len(sys.argv) > 3 else 'https://www.youtube.com/watch?v=jNQXAC9IVRw'
dest = tempfile.mkdtemp()
print('URL:', url)

fd_bridge.run('analyze', json.dumps({'action': 'analyze', 'url': url}))
event = events[-1]
if event['event'] != 'info':
    print('ANALYZE FAILED:', event.get('message'), event.get('trace', '')[-1500:])
    sys.exit(1)
formats = event['info']['formats']
print(f"title: {event['info'].get('title')!r}, formats: {len(formats)}, JavaScriptCore calls: {len(js_calls)}")
print('apple-compatible pick:', fd_bridge.pick_formats(formats, 360))

fd_bridge.run('download', json.dumps({'action': 'download', 'url': url, 'destination': dest,
                                      'mode': 'video', 'maxHeight': 360}))
event = events[-1]
if event['event'] != 'done':
    print('DOWNLOAD FAILED:', event.get('message'), event.get('trace', '')[-1500:])
    sys.exit(1)
progress = [e for e in events if e['event'] == 'progress']
print(f'progress events: {len(progress)}')
item = event['items'][0]
print(json.dumps(item, ensure_ascii=False))
with open(os.environ.get('MERGE_INPUT', 'merge-input.txt'), 'w') as f:
    if 'video' in item:
        f.write(f"{item['video']}\n{item['audio']}\n")
