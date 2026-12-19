#!/usr/bin/env python3
"""Live view for the AI Gateway lab. Standard library only.

    python3 client/app.py            then open http://localhost:8000

It sends requests to your gateway with a team key and shows what came back: status, latency,
which region answered, tokens, the budget that is left, and the Retry-After of a limit.
The keys stay on this machine: the page talks to this little server, this server talks to the gateway.

Configuration: client/config.json (written by deploy.sh / deploy.ps1; AIGW_CONFIG names another file) or environment variables
AIGW_GATEWAY, AIGW_KEY_RED, AIGW_KEY_BLUE, AIGW_MODEL, AIGW_CHAT_PATH.
"""
import datetime
import email.utils
import http.server
import json
import os
import random
import shutil
import socketserver
import ssl
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
PORT = int(os.environ.get('PORT', '8000'))

TOPICS = ('volcanoes tea jazz chess glaciers rice violins tornadoes saffron submarines origami deserts penguins cathedrals marathons '
          'coral opera honey bridges lighthouses comets tulips blacksmiths monsoons kimchi telescopes sailing cheese pyramids kayaking '
          'vaccines mosaics rainforests cinnamon harbors espresso fossils windmills sushi aurora typewriters falcons glass moss canals '
          'bagpipes mangoes satellites tango lanterns quartz pretzels waterfalls sculpture pandas carpets thunder ballet olives clocks '
          'icebergs saxophones kites granite tortoises poetry lava chocolate compasses bamboo tractors swans cactus harps volleyball '
          'nutmeg fireflies ceramics yoga sandstone otters marble trains cameras ferns bicycles pearls libraries wolves caravans potatoes '
          'cellos horizons anchors pastry meteors owls beaches spices rockets flutes dolphins orchards canoes mirrors paprika tundra '
          'zeppelins algae accordions maps kelp porcelain geysers umbrellas yeast lagoons skateboards basil mammoths pottery '
          'thermometers cranes hammocks wasabi sundials violets quilts engines nectarines').split()


def load_config():
    cfg = {'gateway': '', 'model': 'chat', 'chatPath': '/ai/openai/v1/chat/completions', 'mcpPath': '/orders-mcp/mcp',
           'teams': {'red': {'key': ''}, 'blue': {'key': ''}}}
    path = os.environ.get('AIGW_CONFIG') or os.path.join(HERE, 'config.json')
    if os.path.exists(path):
        with open(path, encoding='utf-8') as f:
            cfg.update(json.load(f))
    cfg['gateway'] = os.environ.get('AIGW_GATEWAY', cfg['gateway']).rstrip('/')
    cfg['model'] = os.environ.get('AIGW_MODEL', cfg['model'])
    cfg['chatPath'] = os.environ.get('AIGW_CHAT_PATH', cfg['chatPath'])
    for team in ('red', 'blue'):
        cfg['teams'].setdefault(team, {})['key'] = os.environ.get('AIGW_KEY_' + team.upper(), cfg['teams'][team].get('key', ''))
    return cfg


CONFIG = load_config()


def curl_post(url, headers, body, timeout):
    """Fallback for Python installs without certificates (common on macOS): let curl make the call."""
    cmd = ['curl', '-s', '-i', '-m', str(timeout), '-X', 'POST', url, '--data-binary', '@-']
    for k, v in headers.items():
        cmd += ['-H', '%s: %s' % (k, v)]
    out = subprocess.run(cmd, input=body.encode(), capture_output=True).stdout.decode('utf-8', 'replace')
    head, _, rest = out.partition('\r\n\r\n')
    while head.startswith('HTTP/') and ' 100 ' in head.split('\r\n')[0]:  # skip an interim 100 Continue
        head, _, rest = rest.partition('\r\n\r\n')
    lines = head.split('\r\n')
    status = int(lines[0].split()[1]) if lines and lines[0].startswith('HTTP/') else 0
    hdrs = {l.split(':', 1)[0].strip().lower(): l.split(':', 1)[1].strip() for l in lines[1:] if ':' in l}
    return status, hdrs, rest


def post(url, headers, body, timeout=60):
    """POST and return (status, lower-case headers, body text, seconds). HTTP errors are results, not exceptions."""
    t0 = time.time()
    req = urllib.request.Request(url, data=body.encode(), headers=headers, method='POST')
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, {k.lower(): v for k, v in r.getheaders()}, r.read().decode('utf-8', 'replace'), time.time() - t0
    except urllib.error.HTTPError as e:
        return e.code, {k.lower(): v for k, v in e.headers.items()}, e.read().decode('utf-8', 'replace'), time.time() - t0
    except (ssl.SSLError, urllib.error.URLError) as e:
        if 'CERTIFICATE_VERIFY_FAILED' in str(e) and shutil.which('curl'):
            status, hdrs, text = curl_post(url, headers, body, timeout)
            return status, hdrs, text, time.time() - t0
        return 0, {}, 'could not reach the gateway: %s' % e, time.time() - t0


def retry_after(value):
    """Retry-After is a number of seconds (a token limit) or an HTTP date (a circuit breaker): show both as seconds."""
    value = (value or '').strip()
    if not value or value.isdigit():
        return value + ' s' if value else ''
    try:
        when = email.utils.parsedate_to_datetime(value)
        return '%d s' % max(0, round((when - datetime.datetime.now(datetime.timezone.utc)).total_seconds()))
    except (TypeError, ValueError):
        return value[:12]


def ask(payload):
    team = CONFIG['teams'].get(payload.get('team', 'red'), {})
    key = team.get('key', '')
    body = json.dumps({'model': CONFIG['model'], 'messages': [{'role': 'user', 'content': payload.get('prompt', '')}],
                       'max_completion_tokens': int(payload.get('maxTokens', 120))})
    # Both header names: the lab API reads api-key, an API made by the portal wizard reads Ocp-Apim-Subscription-Key.
    headers = {'Content-Type': 'application/json', 'api-key': key, 'Ocp-Apim-Subscription-Key': key}
    status, h, text, seconds = post(CONFIG['gateway'] + CONFIG['chatPath'], headers, body)
    result = {'status': status, 'ms': int(seconds * 1000), 'region': h.get('x-ms-region', ''), 'cache': h.get('x-cache', ''),
              'remainingTokens': h.get('x-remaining-tokens', ''), 'remainingQuota': h.get('x-remaining-quota-tokens', ''),
              'retryAfter': retry_after(h.get('retry-after', '')), 'answer': '', 'usage': {}, 'headers': {}, 'body': text[:2000]}
    for name in ('x-ms-region', 'x-cache', 'x-remaining-tokens', 'x-remaining-quota-tokens', 'retry-after', 'x-ratelimit-remaining-requests',
                 'x-ratelimit-remaining-tokens', 'apim-request-id', 'content-type'):
        if name in h:
            result['headers'][name] = h[name]
    try:
        data = json.loads(text)
        if 'choices' in data and data['choices']:
            result['answer'] = (data['choices'][0].get('message', {}).get('content') or '').strip()
            u = data.get('usage', {})
            result['usage'] = {'prompt': u.get('prompt_tokens'), 'completion': u.get('completion_tokens'), 'total': u.get('total_tokens')}
        elif 'message' in data:
            result['answer'] = data['message']
        elif 'error' in data:
            result['answer'] = (data['error'] or {}).get('message', '')
    except ValueError:
        result['answer'] = text[:200] if text else '(no body)'
    return result


def mcp(payload):
    key = CONFIG['teams'].get(payload.get('team', 'red'), {}).get('key', '')
    body = json.dumps({'jsonrpc': '2.0', 'id': 1, 'method': payload.get('method', 'tools/list'), 'params': payload.get('params', {})})
    headers = {'Content-Type': 'application/json', 'Accept': 'application/json, text/event-stream', 'Ocp-Apim-Subscription-Key': key}
    status, h, text, seconds = post(CONFIG['gateway'] + CONFIG['mcpPath'], headers, body)
    try:
        parsed = json.loads(text)
    except ValueError:
        parsed = text
    return {'status': status, 'ms': int(seconds * 1000), 'response': parsed}


# The page does not send the load itself: a browser keeps only about six connections open to one address, which would
# slow a run down to a third of what it says. This server sends the requests and keeps the results; the page polls.
LOCK = threading.Lock()
STATE = {'epoch': 1, 'n': 0, 'rows': [], 'inflight': 0, 'jobs': 0, 'stop': 0, 'topic': random.randrange(len(TOPICS))}


def clamp(value, low, high):
    return max(low, min(high, int(value)))


def expand(prompt):
    """Every {topic} in a prompt becomes the next subject, so repeated requests are different questions to the cache."""
    with LOCK:
        topic = TOPICS[STATE['topic'] % len(TOPICS)]
        STATE['topic'] += 1
    return prompt.replace('{topic}', topic)


def send_and_record(team, prompt, max_tokens):
    with LOCK:
        epoch = STATE['epoch']
        STATE['inflight'] += 1
    try:
        result = ask({'team': team, 'prompt': prompt, 'maxTokens': max_tokens})
    finally:
        with LOCK:
            STATE['inflight'] -= 1
    with LOCK:
        if epoch == STATE['epoch']:  # not cleared while the request was on its way
            STATE['n'] += 1
            result.update(n=STATE['n'], team=team, time=time.strftime('%H:%M:%S'))
            STATE['rows'].append(result)
            del STATE['rows'][:-600]
    return result


def start_job(target, *args):
    with LOCK:
        STATE['jobs'] += 1
        generation = STATE['stop']

    def run():
        try:
            target(generation, *args)
        finally:
            with LOCK:
                STATE['jobs'] -= 1
    threading.Thread(target=run, daemon=True).start()


def stopped(generation):
    return STATE['stop'] != generation


def burst_job(generation, team, prompt, count, at_a_time, max_tokens):
    """count requests with at_a_time of them in flight together: the next one starts when an answer comes back."""
    remaining = iter(range(count))
    pick = threading.Lock()

    def worker():
        while True:
            with pick:
                i = next(remaining, None)
            if i is None or stopped(generation):
                return
            send_and_record(team, expand(prompt), max_tokens)
    workers = [threading.Thread(target=worker, daemon=True) for _ in range(min(at_a_time, count))]
    for w in workers:
        w.start()
    for w in workers:
        w.join()


def run_job(generation, team, count, rate):
    """count different questions, rate of them started every second, without waiting for the answers."""
    threads, start = [], time.time()
    for i in range(count):
        if stopped(generation):
            break
        time.sleep(max(0.0, start + i / float(rate) - time.time()))
        prompt = 'Explain what ' + TOPICS[i % len(TOPICS)] + ' are in one short sentence.'
        t = threading.Thread(target=send_and_record, args=(team, prompt, 40), daemon=True)
        t.start()
        threads.append(t)
    for t in threads:
        t.join()


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):  # quiet
        pass

    def send(self, code, payload, content_type='application/json'):
        data = payload if isinstance(payload, bytes) else json.dumps(payload).encode()
        self.send_response(code)
        self.send_header('Content-Type', content_type)
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path in ('/', '/index.html'):
            with open(os.path.join(HERE, 'index.html'), 'rb') as f:
                return self.send(200, f.read(), 'text/html; charset=utf-8')
        if self.path == '/api/config':
            host = CONFIG['gateway'].replace('https://', '').replace('http://', '')
            return self.send(200, {'gateway': host, 'model': CONFIG['model'], 'configured': bool(CONFIG['gateway']),
                                   'teams': {t: bool(v.get('key')) for t, v in CONFIG['teams'].items()}})
        if self.path.startswith('/api/results'):
            query = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            epoch, since = int(query.get('epoch', ['0'])[0]), int(query.get('since', ['0'])[0])
            with LOCK:
                if epoch != STATE['epoch']:
                    since = 0
                reply = {'epoch': STATE['epoch'], 'n': STATE['n'], 'rows': [r for r in STATE['rows'] if r['n'] > since],
                         'inflight': STATE['inflight'], 'jobs': STATE['jobs']}
            return self.send(200, reply)
        self.send(404, {'error': 'not found'})

    def do_POST(self):
        length = int(self.headers.get('Content-Length', 0))
        payload = json.loads(self.rfile.read(length) or b'{}')
        team = payload.get('team', 'red')
        if self.path == '/api/ask':  # one request: the answer is returned here and also shows up in the page
            return self.send(200, send_and_record(team, expand(payload.get('prompt', '')), clamp(payload.get('maxTokens', 120), 10, 600)))
        if self.path == '/api/burst':
            start_job(burst_job, team, payload.get('prompt', ''), clamp(payload.get('count', 20), 1, 300),
                      clamp(payload.get('atATime', 5), 1, 50), clamp(payload.get('maxTokens', 120), 10, 600))
            return self.send(200, {'started': True})
        if self.path == '/api/run':
            start_job(run_job, team, clamp(payload.get('count', 130), 10, 400), clamp(payload.get('rate', 8), 1, 20))
            return self.send(200, {'started': True})
        if self.path == '/api/stop':
            with LOCK:
                STATE['stop'] += 1
            return self.send(200, {'stopped': True})
        if self.path == '/api/clear':
            with LOCK:
                STATE.update(epoch=STATE['epoch'] + 1, n=0, rows=[], stop=STATE['stop'] + 1)
            return self.send(200, {'cleared': True})
        if self.path == '/api/mcp':
            return self.send(200, mcp(payload))
        self.send(404, {'error': 'not found'})


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    request_queue_size = 128


if __name__ == '__main__':
    if not CONFIG['gateway']:
        sys.exit('No gateway configured. Run deploy.sh (or deploy.ps1) first, or set AIGW_GATEWAY and the team keys.')
    print('AI Gateway lab live view: http://localhost:%d   (gateway %s)' % (PORT, CONFIG['gateway']))
    Server(('127.0.0.1', PORT), Handler).serve_forever()
