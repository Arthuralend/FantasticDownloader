"""
Мост между приложением Fantastic Downloader (iOS) и встроенным yt-dlp.

Приложение вызывает run(job_id, request_json) в отдельном потоке; события
(прогресс, результат, ошибки) отправляются обратно через callback emit.

На iOS нельзя запускать внешние программы, поэтому:
  * JS-задачи YouTube решаются системным JavaScriptCore (провайдер ниже);
  * видео и звук скачиваются отдельными файлами, а склеивает их приложение
    через AVFoundation (ffmpeg не нужен).
"""
import ctypes
import json
import os
import sys
import traceback

_emit = None
_is_cancelled = None
_eval_js = None


# ---------------------------------------------------------------------------
# Инициализация

def init(emit_addr, cancelled_addr, evaljs_addr, free_addr, cache_dir):
    """Вызывается из Objective-C: адреса C-функций приложения."""
    emit_c = ctypes.CFUNCTYPE(None, ctypes.c_char_p)(emit_addr)
    cancelled_c = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_char_p)(cancelled_addr)
    eval_c = ctypes.CFUNCTYPE(ctypes.c_void_p, ctypes.c_char_p)(evaljs_addr)
    free_c = ctypes.CFUNCTYPE(None, ctypes.c_void_p)(free_addr)

    def eval_js(code):
        ptr = eval_c(code.encode('utf-8'))
        if not ptr:
            return 'ERROR:JavaScriptCore вернул пустой результат'
        try:
            return ctypes.string_at(ptr).decode('utf-8')
        finally:
            free_c(ptr)

    init_callbacks(
        emit=lambda payload: emit_c(payload.encode('utf-8')),
        is_cancelled=lambda job: bool(cancelled_c(job.encode('utf-8'))),
        eval_js=eval_js,
        cache_dir=cache_dir,
    )


def init_callbacks(emit, is_cancelled, eval_js, cache_dir):
    """Инициализация с Python-функциями (используется и в тестах на macOS)."""
    global _emit, _is_cancelled, _eval_js
    _emit, _is_cancelled, _eval_js = emit, is_cancelled, eval_js
    os.makedirs(cache_dir, exist_ok=True)
    os.environ['XDG_CACHE_HOME'] = cache_dir
    os.environ.setdefault('HOME', cache_dir)
    _register_javascriptcore()


def _register_javascriptcore():
    from yt_dlp.extractor.youtube.jsc._builtin.ejs import EJSBaseJCP
    from yt_dlp.extractor.youtube.jsc.provider import (
        JsChallengeProviderError,
        register_preference,
        register_provider,
    )
    from yt_dlp.utils._jsruntime import JsRuntimeInfo

    @register_provider
    class JavaScriptCoreJCP(EJSBaseJCP):
        PROVIDER_NAME = 'javascriptcore'
        JS_RUNTIME_NAME = 'javascriptcore'
        PROVIDER_VERSION = '1.0.0'
        BUG_REPORT_LOCATION = 'Fantastic Downloader'

        @property
        def runtime_info(self):
            return JsRuntimeInfo(name='javascriptcore', path='', version='system',
                                 version_tuple=(1,), supported=True)

        def _run_js_runtime(self, stdin, /):
            out = _eval_js(stdin)
            if out.startswith('ERROR:'):
                raise JsChallengeProviderError(out[6:])
            return out

    @register_preference(JavaScriptCoreJCP)
    def _preference(provider, requests):
        return 2000


# ---------------------------------------------------------------------------
# Вход

class Cancelled(Exception):
    pass


def run(job_id, request_json):
    try:
        req = json.loads(request_json)
        action = req.get('action')
        if action == 'analyze':
            _send(job_id, {'event': 'info', 'info': _analyze(req)})
        elif action == 'download':
            _send(job_id, {'event': 'done', 'items': _download(job_id, req)})
        else:
            raise ValueError(f'unknown action {action!r}')
    except Exception as e:
        if _is_cancelled and _is_cancelled(job_id):
            _send(job_id, {'event': 'cancelled'})
        else:
            _send(job_id, {'event': 'error', 'message': _clean_error(e),
                           'trace': traceback.format_exc()[-2000:]})


def _send(job_id, payload):
    payload['job'] = job_id
    _emit(json.dumps(payload, ensure_ascii=False, default=str))


def _clean_error(e):
    text = str(e)
    for prefix in ('ERROR: ', '\x1b[0;31mERROR:\x1b[0m '):
        if text.startswith(prefix):
            text = text[len(prefix):]
    return text.strip() or e.__class__.__name__


# ---------------------------------------------------------------------------
# yt-dlp

def _base_opts(req):
    opts = {
        'quiet': True,
        'no_warnings': True,
        'noprogress': True,
        'noplaylist': True,
        'updatetime': False,
        'socket_timeout': 30,
        'retries': 5,
        'fragment_retries': 10,
        'concurrent_fragment_downloads': 4,
        # Внешние JS-движки (deno, node) на iOS недоступны — используется JavaScriptCore.
        'js_runtimes': {},
    }
    ctx = req.get('context') or {}
    headers = {}
    if ctx.get('userAgent'):
        headers['User-Agent'] = ctx['userAgent']
    if ctx.get('pageURL'):
        headers['Referer'] = ctx['pageURL']
    if headers:
        opts['http_headers'] = headers
    if ctx.get('cookiesFile'):
        opts['cookiefile'] = ctx['cookiesFile']
    return opts


def _ydl(opts):
    import yt_dlp
    return yt_dlp.YoutubeDL(opts)


_KEEP_FORMAT_KEYS = ('format_id', 'ext', 'vcodec', 'acodec', 'height', 'width', 'fps', 'tbr', 'abr',
                     'filesize', 'filesize_approx', 'dynamic_range', 'protocol', 'format_note')


def _analyze(req):
    opts = _base_opts(req)
    opts['extract_flat'] = 'in_playlist'
    with _ydl(opts) as ydl:
        info = ydl.sanitize_info(ydl.extract_info(req['url'], download=False))
    result = {k: info.get(k) for k in ('_type', 'id', 'title', 'thumbnail', 'duration', 'webpage_url')}
    result['thumbnails'] = (info.get('thumbnails') or [])[-1:]
    result['formats'] = [{k: f.get(k) for k in _KEEP_FORMAT_KEYS} for f in info.get('formats') or []]
    entries = info.get('entries')
    if entries is not None:
        result['entries'] = [{'title': e.get('title'), 'duration': e.get('duration'),
                              'url': e.get('url') or e.get('webpage_url'), 'id': e.get('id')}
                             for e in entries if e]
    return result


# --- выбор совместимых с iOS форматов ------------------------------------

_APPLE_VIDEO = ('avc1', 'avc3', 'h264', 'hvc1', 'hev1', 'h265')


def _is_hls(f):
    return (f.get('protocol') or '').startswith('m3u8')


def _has_video(f):
    return (f.get('vcodec') or 'none') != 'none'


def _has_audio(f):
    return (f.get('acodec') or 'none') != 'none'


def _apple_video(f):
    return _has_video(f) and (f.get('vcodec') or '').lower().startswith(_APPLE_VIDEO)


def _apple_audio(f):
    return (f.get('acodec') or '').lower().startswith('mp4a') or f.get('ext') == 'm4a'


def pick_formats(formats, max_height=None, audio_only=False):
    """Возвращает (video_id, audio_id) или (combined_id, None) для iOS."""
    def ok_height(f):
        return not max_height or (f.get('height') or 0) <= max_height

    def score(f):
        return ((f.get('height') or 0), (f.get('fps') or 0), (f.get('tbr') or f.get('abr') or 0))

    audios = [f for f in formats if _has_audio(f) and not _has_video(f)]
    audio = max((f for f in audios if _apple_audio(f)), key=score, default=None) \
        or max(audios, key=score, default=None)
    if audio_only:
        if audio:
            return audio['format_id'], None
        combined = [f for f in formats if _has_audio(f)]
        best = max(combined, key=score, default=None)
        return (best['format_id'] if best else 'bestaudio/best'), None

    for allow_hls in (False, True):
        videos = [f for f in formats if _apple_video(f) and ok_height(f) and (allow_hls or not _is_hls(f))]
        separate = max((f for f in videos if not _has_audio(f)), key=score, default=None)
        combined = max((f for f in videos if _has_audio(f)), key=score, default=None)
        if separate and audio and (not combined or score(separate) > score(combined)):
            return separate['format_id'], audio['format_id']
        if combined:
            return combined['format_id'], None
    # Ничего «яблочного» — берём лучшее единое.
    return 'best', None


# --- загрузка --------------------------------------------------------------

def _download(job_id, req):
    """
    Скачивает выбранный вариант. Возвращает список элементов:
      {"file": path, "title": ...}  или  {"video": path, "audio": path, "title": ...} (склеит приложение).
    """
    dest = req['destination']
    targets = []   # (url, video_fmt, audio_fmt)
    option = req.get('option') or {}
    url = option.get('mediaURL') or req['url']
    audio_only = req.get('mode') == 'audio'
    max_height = req.get('maxHeight')

    if option.get('allItems') or option.get('playlistItem'):
        info = _analyze({**req, 'url': url})
        entries = info.get('entries') or []
        if option.get('playlistItem'):
            idx = int(option['playlistItem']) - 1
            entries = entries[idx:idx + 1]
        for e in entries:
            targets.append((e['url'], None, None))
    else:
        targets.append((url, option.get('videoFormat'), option.get('audioFormat')))

    results = []
    total = len(targets)
    for index, (target_url, vfmt, afmt) in enumerate(targets):
        _check(job_id)
        results.append(_download_one(job_id, req, target_url, vfmt, afmt, audio_only, max_height,
                                     dest, index, total))
    return results


def _check(job_id):
    if _is_cancelled(job_id):
        raise Cancelled()


def _download_one(job_id, req, url, vfmt, afmt, audio_only, max_height, dest, index, total):
    opts = _base_opts(req)
    if not vfmt:
        with _ydl(opts) as ydl:
            info = ydl.sanitize_info(ydl.extract_info(url, download=False))
        vfmt, afmt = pick_formats(info.get('formats') or [], max_height, audio_only)
        title = info.get('title')
        thumb = info.get('thumbnail')
    else:
        title = thumb = None

    steps = [('video', vfmt)] + ([('audio', afmt)] if afmt else [])
    weights = {'video': 0.85 if afmt else 1.0, 'audio': 0.15}
    done_weight = 0.0
    files = {}
    for kind, fmt in steps:
        _check(job_id)
        state = {'base': done_weight, 'weight': weights[kind]}

        def hook(d, state=state):
            _check(job_id)
            if d.get('status') == 'downloading':
                written = d.get('downloaded_bytes') or 0
                total_bytes = d.get('total_bytes') or d.get('total_bytes_estimate')
                part = (written / total_bytes) if total_bytes else None
                frac = None if part is None else (index + state['base'] + state['weight'] * min(part, 1)) / total
                _send(job_id, {'event': 'progress', 'fraction': frac, 'written': written, 'total': total_bytes})

        o = dict(opts)
        o.update({
            'format': fmt,
            'paths': {'home': dest},
            'outtmpl': {'default': f'%(title).150B [%(id)s].{kind}.%(ext)s' if afmt else '%(title).150B [%(id)s].%(ext)s'},
            'progress_hooks': [hook],
        })
        with _ydl(o) as ydl:
            info = ydl.extract_info(url, download=True)
            info = ydl.sanitize_info(info)
        if title is None:
            title = info.get('title')
            thumb = info.get('thumbnail')
            _send(job_id, {'event': 'meta', 'title': title, 'thumbnail': thumb})
        path = (info.get('requested_downloads') or [{}])[0].get('filepath') or info.get('filepath')
        if not path or not os.path.exists(path):
            raise RuntimeError('Файл не был скачан')
        files[kind] = path
        done_weight += weights[kind]

    if 'audio' in files:
        return {'video': files['video'], 'audio': files['audio'], 'title': title, 'thumbnail': thumb}
    return {'file': files['video'], 'title': title, 'thumbnail': thumb}
