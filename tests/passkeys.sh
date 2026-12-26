#!/bin/zsh
# Tests that pages reach the passkeys tweak in the test copy of Radian, with a stand-in for bin/safari-passkey.
# Run by make test. Don't click elsewhere while it runs: a page only gets a passkey when it's in front.
set -uo pipefail
cd "${0:A:h}/.."
scripts/test-copy || exit 1
source scripts/test-env
rm -f $RADIANPATCH_HOME/safe-mode.plist
defaults write $RADIANTWEAKS_DOMAIN passkeys -bool YES
cat >$RADIANPATCH_HOME/bin/safari-passkey <<'S'
#!/bin/sh
read -r line
# Asked to wait: only ends when it's cancelled.
case "$line" in *'"rpId":"wait"'*) cat >/dev/null; touch "$0.cancelled"; exit;; esac
echo '{"credential":{"id":"AQID_w","authenticatorAttachment":"platform","response":{"clientDataJSON":"e30","authenticatorData":"AAEC","signature":"_-8","userHandle":"CQ","attestationObject":"AAEC","publicKey":"AAEC","publicKeyAlgorithm":-7,"transports":["internal"]},"extensions":{}}}'
S
python3 -I - $RADIANPATCH_APP $test/passkeys.log $RADIANPATCH_HOME/bin/safari-passkey.cancelled <<'P'
import http.server, os, subprocess, sys, threading
page = b'''<!doctype html><title>Passkeys</title><script>
const say = (text) => fetch('/say', { method: 'POST', body: text, keepalive: true });
const step = location.hash.slice(1), there = (host, step) => { location.href = `http://${host}:${location.port}/${step}#${step}`; };
const ask = async (kind) => {
  const publicKey = kind === 'get' ? { challenge: new Uint8Array(32) } : { challenge: new Uint8Array(32), rp: { name: 'Test' },
    user: { id: new Uint8Array(8), name: 'me', displayName: 'Me' }, pubKeyCredParams: [{ type: 'public-key', alg: -7 }] };
  try {
    const passkey = await navigator.credentials[kind]({ publicKey });
    passkey.toJSON = () => 'changed';
    return passkey instanceof PublicKeyCredential && new Uint8Array(passkey.rawId).join() === '1,2,3,255' && JSON.stringify(passkey) === '"changed"' ? 'ok' : 'wrong answer';
  } catch (error) { return String(error); }
};
addEventListener('pageshow', async ({ persisted }) => {
  if (step === 'start') return setTimeout(there, 500, 'localhost', 'get');
  if (step === 'away') return setTimeout(() => history.back(), 500);
  if (persisted || sessionStorage.back) { await say('back ' + await ask('get')); return say('done'); }
  if (step === 'get') {
    // With Runtime.enable on, the browser reads an error's name once more when it's logged.
    let reads = 0;
    console.debug(Object.defineProperty(new Error(), 'name', { get() { reads++; return 'Error'; } }));
    await say('hidden ' + (reads > 1 ? 'it can' : 'ok'));
    await say('get ' + await ask('get'));
    return there('localhost', 'create');
  }
  await say('create ' + await ask('create'));
  sessionStorage.back = 1;
  navigator.credentials.get({ publicKey: { challenge: new Uint8Array(32), rpId: 'wait' } }).catch(() => {});
  setTimeout(there, 700, '127.0.0.1', 'away');
});
</script>'''
said, done = {}, threading.Event()
class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_): pass
    def answer(self, body=b''):
        self.send_response(200); self.send_header('Content-Type', 'text/html'); self.send_header('Content-Length', str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_GET(self): self.answer(page)
    def do_POST(self):
        name, _, result = self.rfile.read(int(self.headers['Content-Length'])).decode().partition(' ')
        said[name] = result; self.answer()
        if name == 'done': done.set()
server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
app = sys.argv[1]
radian = subprocess.Popen([app + '/Contents/MacOS/Radian', '--isolated-profile'], stdout=open(sys.argv[2], 'w'), stderr=subprocess.STDOUT)
print(radian.pid, file=open(sys.argv[2] + '.pid', 'w'))
done.wait(4)
subprocess.run(['open', '-a', app, f'http://127.0.0.1:{server.server_port}/start#start'])
done.wait(20)
if os.path.exists(sys.argv[3]): said['leave'] = 'ok'; os.remove(sys.argv[3])
failed = 0
for name, title in {'get': 'a page gets a passkey after coming from another site', 'create': 'a page can make a passkey', 'leave': 'leaving a page cancels its request', 'back': 'a page still gets one after going back to it',
                    'hidden': "a page can't tell that Radian listens to it"}.items():
    result = said.get(name, 'no answer')
    print(f'✓ {title}' if result == 'ok' else f'✗ {title}: {result}')
    failed |= result != 'ok'
sys.exit(failed)
P
failed=$?
close_copy $(<$test/passkeys.log.pid); rm -f $test/passkeys.log.pid
defaults delete $RADIANTWEAKS_DOMAIN passkeys
exit $failed
