"""Network-free contract tests using simulated macOS and Docker tools."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

class Libre(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='Local Mac ')
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        (self.home/'cancel.sh').write_bytes((Path(__file__).resolve().parents[1]/'cancel.sh').read_bytes())
        self.dir = self.home/'Library/Application Support/OllaPilot/LibreChat'
        self.env = dict(HOME=tmp.name, PATH='/usr/bin:/bin')
        self.script = self.home/'libre.sh'
        src = (Path(__file__).resolve().parents[1]/'libre.sh').read_text()
        self.script.write_text(src.replace('export PATH="', 'export PATH="$HOME/bin:'))
        (self.home/'bin').mkdir()
        self.stub('nc', 'exit ${PORT:-1}')
        self.stub('curl', 'echo "${HEALTH:-OK}"')
        self.stub('docker', r'''
echo "$*" >> "$HOME/calls"
case "$1" in
context) echo unix:///var/run/docker.sock ;;
info) exit ${DOWN:-0} ;;
restart) exit ${RESTART_FAIL:-0} ;;
pull) exit ${FAIL:-0} ;;
image) printf 'test/image@sha256:%064d\n' 1 ;;
ps)
    [[ "$*" = *"label=io.ollapilot.owner=$(cat "$HOME/Library/Application Support/OllaPilot/LibreChat/owner")"* ]] || exit 1
    [[ "$*" = *"label=com.docker.compose.project=ollapilot-"* ]] || exit 1
    if [ "${RUN:-0}" = db ] && [[ "$*" = *service=mongodb ]]; then printf '%064d\n' 2; fi
    if [ "${RUN:-0}" = multiple ]; then printf '%064d\n' 1 3; fi
    if [ "${RUN:-0}" = 1 ]; then
        case "$*" in *service=api) printf '%064d\n' 1 ;; *service=mongodb) printf '%064d\n' 2 ;; *) exit 1 ;; esac
    fi ;;
esac
''')

    def stub(self, name, text):
        f=self.home/'bin'/name
        f.write_text('#!/bin/bash\n'+text+'\n')
        f.chmod(0o755)

    def call(self, action, ok=True):
        p=subprocess.run(['bash',self.script,action],capture_output=True,text=True,env=self.env)
        self.assertEqual(p.returncode==0,ok,p.stdout+p.stderr)
        return p.stdout.strip()

    def test_prerequisites(self):
        self.assertEqual(self.call('status'),'absent')
        self.env['DOWN']='1'
        self.assertIn('Required:',self.call('preflight'))
        self.call('install',False)
        self.assertFalse(self.dir.exists())
        self.env.update(DOWN='0',DOCKER_HOST='tcp://remote:2375')
        self.assertIn('Required:',self.call('preflight'))
        self.call('install',False)

    def test_cancel_docker_pull_then_retry(self):
        control = self.home/'control'
        control.mkdir(mode=0o700)
        self.env['OLLAPILOT_CONTROL'] = str(control)
        docker = self.home/'bin/docker'
        original = docker.read_text()
        docker.write_text(original.replace('pull) exit ${FAIL:-0} ;;', '''
pull)
    trap 'touch "$HOME/stopped"; exit 143' TERM
    touch "$HOME/control/cancel"
    for ((n=0; n<80; n++)); do sleep 0.05; done
    exit 7 ;;
'''))
        result = subprocess.run(['bash', self.script, 'install'], env=self.env,
                                capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 130, result.stderr)
        self.assertTrue((self.home/'stopped').exists())
        self.assertEqual((self.home/'calls').read_text().count('pull '), 1)
        self.assertFalse(self.dir.exists())
        docker.write_text(original)
        retry = self.home/'second'
        retry.mkdir(mode=0o700)
        self.env['OLLAPILOT_CONTROL'] = str(retry)
        self.call('install')
        self.assertEqual(self.call('status'), 'installed')

    def test_install_checkpoints(self):
        progress = self.home/'progress'
        progress.touch()
        self.env.update(OLLAPILOT_PROGRESS=str(progress), FAIL='1')
        self.call('install',False)
        self.assertEqual(progress.read_text().strip(), '2|4|Downloading the LibreChat image')
        self.env['FAIL']='0'
        self.call('install')
        self.assertEqual(progress.read_text().strip(), '4|4|Configuring and validating LibreChat')

    def test_install(self):
        self.call('install')
        cfg=(self.dir/'compose.yaml').read_text()
        self.assertEqual(cfg.count('@sha256:'),2)
        self.assertIn('127.0.0.1:3080:3080',cfg)
        self.assertNotIn('27017:27017',cfg)
        self.assertIn('host.docker.internal:11434/v1/',(self.dir/'librechat.yaml').read_text())
        self.assertEqual((self.dir/'credentials').stat().st_mode & 0o777,0o600)
        self.assertNotIn(' up ',(self.home/'calls').read_text())
        self.assertEqual(self.call('status'),'installed')
        self.call('start')
        self.assertIn('up -d --no-build --pull never',(self.home/'calls').read_text())
        self.env.update(RUN='db')
        self.assertEqual(self.call('status'),'partial')
        self.env.update(RUN='1',HEALTH='wait')
        self.assertEqual(self.call('status'),'starting')
        self.env['HEALTH']='OK'
        self.assertEqual(self.call('status'),'online')
        self.env['DOWN']='1'
        self.assertEqual(self.call('status'),'unavailable')

    def test_stop_only_owned(self):
        self.call('install')
        self.env['PORT']='0'
        self.assertEqual(self.call('status'),'external')
        self.call('start',False)
        self.call('stop')
        self.assertNotIn('stop --',(self.home/'calls').read_text())
        self.env['RUN']='1'
        self.call('stop')
        (self.dir/'owner').unlink()
        self.call('stop',False)
        stops=[l for l in (self.home/'calls').read_text().splitlines() if l.startswith('stop ')]
        self.assertEqual(stops,[f'stop --time 75 {n:064d}' for n in (1,2)])

    def test_restart_only_owned_api(self):
        self.call('install')
        self.env.update(PORT='0', RUN='1')
        self.call('restart')
        commands=(self.home/'calls').read_text().splitlines()
        restart=f'restart --time 75 {1:064d}'
        self.assertEqual([line for line in commands if line.startswith('restart ')], [restart])
        self.assertFalse(any(line.startswith(('stop ', 'rm ', 'volume ', 'compose -p ')) and
                             'config --quiet' not in line for line in commands))
        self.env['RESTART_FAIL']='1'
        self.call('restart',False)

    def test_restart_rejects_unverified_api(self):
        self.call('install')
        self.env['PORT']='0'
        for state in ['0','db','multiple']:
            self.env['RUN']=state
            self.call('restart',False)
        self.env.update(RUN='1',DOCKER_HOST='tcp://remote:2375')
        self.call('restart',False)
        del self.env['DOCKER_HOST']
        (self.dir/'owner').unlink()
        self.call('restart',False)
        self.assertNotIn('restart --',(self.home/'calls').read_text())

    def test_failed_pull(self):
        self.env['FAIL']='1'
        self.call('install',False)
        self.assertEqual(self.call('status'),'absent')
        self.assertFalse(self.dir.exists())

if __name__=='__main__':
    unittest.main()
