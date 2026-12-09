"""
Сверяет решатель JS-задач YouTube на JavaScriptCore (как на iPhone) с эталоном на node:
одинаковые входы на настоящем плеере YouTube должны давать одинаковые ответы.
"""
import json
import os
import re
import subprocess
import sys
import tempfile
import urllib.request

root, jsc = sys.argv[1], sys.argv[2]
sys.path.insert(0, os.path.join(root, 'Vendor', 'app_packages'))
sys.path.insert(0, os.path.join(root, 'iOS', 'python-app'))
import fd_bridge  # noqa: E402

fd_bridge.init_callbacks(emit=lambda p: None, is_cancelled=lambda j: False,
                         eval_js=lambda c: '', cache_dir=tempfile.mkdtemp())

import yt_dlp  # noqa: E402
from yt_dlp.extractor.youtube.jsc._director import initialize_jsc_director  # noqa: E402
from yt_dlp.extractor.youtube.jsc.provider import (  # noqa: E402
    JsChallengeRequest, JsChallengeType, NChallengeInput, SigChallengeInput)

UA = {'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15'}


def fetch(url):
    return urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=30).read().decode()


api = fetch('https://www.youtube.com/iframe_api')
player_id = re.search(r'player\\?/([0-9A-Za-z_-]{8})\\?/', api).group(1)
player_url = f'https://www.youtube.com/s/player/{player_id}/player_ias.vflset/en_US/base.js'
player = fetch(player_url)
print(f'player {player_id}: {len(player)} bytes')

ydl = yt_dlp.YoutubeDL({'quiet': True, 'js_runtimes': {}})
ie = ydl.get_info_extractor('Youtube')
director = initialize_jsc_director(ie)
provider = next(p for p in director.providers.values() if p.PROVIDER_NAME == 'javascriptcore')

n_challenges = ['ZdTF5CNWdA2JNmDTEw', 'qO5KiA3Bk1xM9NcVnTw']
sig_challenge = ''.join(chr(65 + (i * 7) % 58) for i in range(108))
requests = [
    JsChallengeRequest(JsChallengeType.N, NChallengeInput(player_url, n_challenges)),
    JsChallengeRequest(JsChallengeType.SIG, SigChallengeInput(player_url, [sig_challenge])),
]
stdin = provider._construct_stdin(player, False, requests)


def run(cmd):
    r = subprocess.run(cmd, input=stdin, capture_output=True, text=True)
    if r.returncode:
        raise SystemExit(f'{cmd[0]} failed: {r.stderr[-800:]}')
    return json.loads(r.stdout)['responses']


jsc_out = run([jsc])
node_out = run(['node', '-'])
print('JavaScriptCore:', json.dumps(jsc_out)[:300])
print('node          :', json.dumps(node_out)[:300])
if jsc_out != node_out or any(r.get('type') == 'error' for r in jsc_out):
    raise SystemExit('MISMATCH between JavaScriptCore and node')
print('JS challenge solver on JavaScriptCore: OK')
