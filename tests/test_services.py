import os, pathlib, subprocess, tempfile, unittest
P = pathlib.Path
source = P(__file__).resolve().parents[1]

class Services(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='Mac Home ')
        self.addCleanup(tmp.cleanup)
        self.home = P(tmp.name)
        (self.home/'cancel.sh').write_bytes((source/'cancel.sh').read_bytes())
        self.env = dict(HOME=tmp.name, PATH='/usr/bin:/bin')
        self.script = self.home/'service.sh'
        self.script.write_text((source/'service.sh').read_text()
            .replace('/opt/homebrew/bin:/usr/local/bin', '$HOME/bin')
            .replace('/opt/homebrew/bin/brew', '"$HOME/bin/brew"')
            .replace('$HOME/.local/bin', '$HOME/test-local/bin')
            .replace('/opt/homebrew/opt/ollama/bin/ollama', '$HOME/bin/ollama')
            .replace('/Applications/Ollama.app', '/FakeApps/Ollama.app'))
        self.stub('nc','exit ${TAKEN:-1}')
        self.stub('brew','if [ "$1" = --version ]; then exit 0; fi; echo "brew $*"; touch "$HOME/bin/ollama"; chmod +x "$HOME/bin/ollama"')
        self.stub('uv','if [ "$1" = --version ]; then exit 0; fi; if [ "$1" = python ]; then exit 1; fi; echo "$*"; mkdir -p env/bin; cp "$HOME/bin/fake-python" env/bin/python; touch env/bin/open-webui; chmod +x env/bin/open-webui')
        self.stub('fake-python','echo 0.9.1')
        self.stub('curl','echo "$*"')
    def stub(self,name,body):
        f=self.home/'bin'/name
        f.parent.mkdir(parents=True,exist_ok=True)
        f.write_text('#!/bin/bash\n'+body+'\n')
        f.chmod(0o755)
    def call(self,id,action,ok=True):
        p=subprocess.run(['bash',self.script,id,action],env=self.env, capture_output=True,text=True)
        self.assertEqual(p.returncode==0,ok,p.stderr+p.stdout)
        return p.stdout.strip()
    def check_build(self, ok):
        for name in ('OllaPilot.png','Install.command','service.sh','cancel.sh','Info.plist','OllaPilot.swift','InstallControl.swift','Engines.swift','Studio.swift','engines.sh','ChatInterfaces.swift','Guides.swift','Models.swift','Glossary.swift','desktop.sh','libre.sh'):
            (self.home/name).write_bytes((source/name).read_bytes())
        env = dict(self.env,PATH=str(self.home/'bin')+':/usr/bin:/bin')
        p=subprocess.run(['bash',self.home/'Install.command','--check'],env=env,capture_output=True,text=True)
        self.assertEqual(p.returncode==0,ok,p.stdout+p.stderr)
        self.assertFalse((self.home/'Applications').exists())
        return p.stdout
    def test_build_checks(self):
        self.stub('uname','if [ "$1" = -s ]; then echo Darwin; else echo arm64; fi')
        self.stub('sw_vers','echo 14.0')
        self.stub('xcode-select','exit 0')
        self.stub('xcrun','exit 0')
        self.stub('codesign','exit 0')
        self.assertIn('requirements passed',self.check_build(True))
        self.stub('xcrun','exit 1')
        self.assertIn('macOS SDK unavailable',self.check_build(False))
        self.stub('sw_vers','echo 13.0')
        self.stub('xcode-select','exit 1')
        result=self.check_build(False)
        self.assertIn('macOS 14',result)
        self.assertIn('xcode-select --install',result)
    def test_homebrew_install_checks(self):
        # Run a copy with an isolated tool directory. Never request real authorization.
        progress = self.home/'progress'
        progress.touch()
        self.env['OLLAPILOT_PROGRESS'] = str(progress)
        brew = self.home/'bin/brew'
        self.assertEqual(self.call('homebrew','install'),'')
        brew.unlink()
        path = 'export PATH=/usr/bin:/bin:/usr/sbin:/sbin'
        self.assertIn(path, self.script.read_text())
        self.script.write_text(self.script.read_text().replace(path,'export PATH="$HOME/bin:/usr/bin:/bin"'))
        self.stub('curl','exit 0')
        self.stub('plutil','if [[ "$2" = *.digest ]]; then echo "sha256:$HASH"; else echo "$URL"; fi')
        self.stub('shasum','echo "$ACTUAL file"')
        self.stub('pkgutil','exit 0')
        self.stub('spctl','exit "$GATE"')
        self.stub('osascript','cat >/dev/null; touch "$HOME/asked"; exit 1')
        self.env.update(HASH='a'*64,ACTUAL='a'*64,GATE='0',URL='https://example.org/file.pkg')
        self.call('homebrew','install',False)
        self.env['URL']='https://github.com/Homebrew/brew/releases/download/5.0.1/Homebrew-5.0.1.pkg'
        self.env['ACTUAL']='b'*64
        self.call('homebrew','install',False)
        self.env.update(ACTUAL='a'*64,GATE='1')
        self.call('homebrew','install',False)
        self.assertFalse((self.home/'asked').exists())
        self.assertTrue(progress.read_text().startswith('3|5|Verifying'))
        self.env.update(GATE='0')
        self.call('homebrew','install',False)
        self.assertTrue((self.home/'asked').exists())
        self.stub('osascript','cat >/dev/null; cp "$HOME/bin/fake-python" "$HOME/bin/brew"')
        self.assertIn('Homebrew installed',self.call('homebrew','install'))
        self.assertEqual(progress.read_text().strip(), '5|5|Checking Homebrew')
    def test_cancel_before_service_install(self):
        control = self.home/'control'
        control.mkdir(mode=0o700)
        (control/'cancel').touch()
        self.env['OLLAPILOT_CONTROL'] = str(control)
        for service, action in [('ollama', 'install'), ('web', 'install'), ('both', 'setup')]:
            result = subprocess.run(['bash', self.script, service, action], env=self.env,
                                    capture_output=True, text=True, timeout=8)
            self.assertEqual(result.returncode, 130, result.stderr)
        self.assertFalse((self.home/'bin/ollama').exists())
        self.assertFalse((self.home/'Library/Application Support/OllaPilot/env').exists())

    def test_reject_public_control_directory(self):
        control = self.home/'control'
        control.mkdir()
        control.chmod(0o755)
        self.env['OLLAPILOT_CONTROL'] = str(control)
        self.call('ollama', 'install', False)
        self.assertFalse((self.home/'bin/ollama').exists())

    def test_cancel_web_after_environment_creation(self):
        control = self.home/'control'
        control.mkdir(mode=0o700)
        self.env['OLLAPILOT_CONTROL'] = str(control)
        self.stub('uv', '''
case "$1" in
    --version) exit 0 ;;
    python) exit 1 ;;
    venv) mkdir -p env/bin; cp "$HOME/bin/fake-python" env/bin/python; touch "$HOME/control/cancel" ;;
    pip) echo "pip install"; touch env/bin/open-webui; chmod +x env/bin/open-webui ;;
esac
''')
        result = subprocess.run(['bash', self.script, 'web', 'install'], env=self.env,
                                capture_output=True, text=True, timeout=8)
        self.assertEqual(result.returncode, 130, result.stderr)
        self.assertNotIn('pip install', result.stdout)
        self.assertTrue((self.home/'Library/Application Support/OllaPilot/env/bin/python').exists())
        retry = self.home/'retry'
        retry.mkdir(mode=0o700)
        self.env['OLLAPILOT_CONTROL'] = str(retry)
        self.assertIn('pip install', self.call('web', 'install'))

    def test_cancel_pair_preserves_completed_package_and_retry(self):
        control = self.home/'control'
        control.mkdir(mode=0o700)
        self.env['OLLAPILOT_CONTROL'] = str(control)
        root = self.home/'Library/Application Support/OllaPilot'
        (root/'data').mkdir(parents=True)
        history = root/'data/history'
        history.write_text('existing chat')
        self.stub('brew', '''
if [ "$1" = --version ]; then exit 0; fi
[ -f "$HOME/control/protected" ] || exit 9
touch "$HOME/control/cancel"
echo installed >> "$HOME/installs"
cp "$HOME/bin/fake-python" "$HOME/bin/ollama"
''')
        result = subprocess.run(['bash', self.script, 'both', 'setup'], env=self.env,
                                capture_output=True, text=True, timeout=8)
        self.assertEqual(result.returncode, 130, result.stderr)
        self.assertTrue((self.home/'bin/ollama').exists())
        self.assertFalse((root/'env').exists())
        retry = self.home/'fresh control'
        retry.mkdir(mode=0o700)
        self.env['OLLAPILOT_CONTROL'] = str(retry)
        self.assertIn('pip install', self.call('both', 'setup'))
        self.assertEqual((self.home/'installs').read_text().splitlines(), ['installed'])
        self.assertEqual(history.read_text(), 'existing chat')

    def test_cancel_homebrew_transfer_removes_staging(self):
        control = self.home/'control'
        control.mkdir(mode=0o700)
        self.env.update(OLLAPILOT_CONTROL=str(control), TMPDIR=str(self.home))
        (self.home/'bin/brew').unlink()
        path = 'export PATH=/usr/bin:/bin:/usr/sbin:/sbin'
        self.assertIn(path, self.script.read_text())
        self.script.write_text(self.script.read_text().replace(path, 'export PATH="$HOME/bin:/usr/bin:/bin"'))
        self.stub('osascript','touch "$HOME/asked"; exit 1')
        self.stub('curl', '''
trap 'touch "$HOME/stopped"; exit 143' TERM
touch "$HOME/control/cancel"
for ((n=0; n<80; n++)); do sleep 0.05; done
exit 7
''')
        result = subprocess.run(['bash', self.script, 'homebrew', 'install'], env=self.env,
                                capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 130, result.stderr)
        self.assertTrue((self.home/'stopped').exists())
        self.assertFalse((self.home/'asked').exists())
        self.assertFalse(list(self.home.glob('ollapilot.*')))

    def test_combined_checkpoints(self):
        progress = self.home/'progress'
        progress.touch()
        self.env['OLLAPILOT_PROGRESS'] = str(progress)
        self.call("both", "preflight")
        self.assertEqual(progress.read_text(), '')
        self.stub('brew', 'test -z "$OLLAPILOT_PROGRESS" || exit 1; if [ "$1" = install ]; then cat "$HOME/progress" > "$HOME/first"; touch "$HOME/bin/ollama"; chmod +x "$HOME/bin/ollama"; fi')
        self.call("both", "setup")
        self.assertEqual((self.home/'first').read_text().strip(), '1|2|Installing Ollama')
        self.assertEqual(progress.read_text().strip(), '2|2|Installing Open WebUI')
    def test_single_checkpoints(self):
        progress = self.home/'progress'
        progress.touch()
        self.env['OLLAPILOT_PROGRESS'] = str(progress)
        self.call('ollama','install')
        self.assertEqual(progress.read_text().strip(), '2|2|Checking the Ollama executable')
        self.call('web','install')
        self.assertEqual(progress.read_text().strip(), '4|4|Checking the Open WebUI installation')
    def test_checkpoint_refuses_symlink(self):
        target = self.home/'other'
        target.write_text('untouched')
        progress = self.home/'progress'
        progress.symlink_to(target)
        self.env['OLLAPILOT_PROGRESS'] = str(progress)
        self.call('ollama','install')
        self.assertEqual(target.read_text(), 'untouched')
    def test_brew_optional_with_uv(self):
        (self.home/'bin/brew').unlink()
        self.assertIn("https://brew.sh", self.call("ollama","preflight"))
        self.call("ollama","install",False)
        self.assertNotIn("Required:", self.call("web","preflight"))
        self.assertIn("pip install", self.call("web","install"))
    def test_missing_uv(self):
        (self.home/'bin/uv').unlink()
        plan = self.call("web","preflight")
        self.assertIn("Install missing uv", plan)
        self.assertIn("Python 3.12", plan)
        self.assertFalse((self.home/'Library').exists())
        (self.home/'bin/brew').unlink()
        self.assertIn("Required:",self.call("web","preflight"))
        self.call("web","install",False)
    def test_broken_env(self):
        env = self.home/'Library/Application Support/OllaPilot/env'
        env.mkdir(parents=True)
        self.assertIn("damaged",self.call("web","preflight"))
        self.call("web","install",False)
        self.assertTrue(env.exists())
    def test_stale_web_launcher(self):
        self.stub('../Library/Application Support/OllaPilot/env/bin/open-webui','exit 0')
        self.assertIn("incomplete",self.call("web","preflight"))
        self.call("web","start",False)
        self.stub('../Library/Application Support/OllaPilot/env/bin/python','exit 1')
        self.call("web","version",False)
        self.assertIn("Keep the data folder",self.call("web","preflight"))
    def test_invalid_edition_rejected(self):
        result=subprocess.run(['bash',source/'Install.command','--verify-build'],
                              env=dict(self.env,OLLAPILOT_EDITION='Other'), capture_output=True,text=True)
        self.assertEqual(result.returncode,64)
        self.assertIn('Lite or Full',result.stdout)
    def test_bundle_check_never_installs(self):
        self.stub('uname','if [ "$1" = -s ]; then echo Darwin; else echo arm64; fi')
        self.stub('sw_vers','echo 14.0')
        self.stub('xcode-select','exit 0')
        self.stub('xcrun','if [ "$1" = lipo ]; then [ -x "$2" ] && [ "$3" = -verify_arch ] && [ "$4" = arm64 ]; exit $?; fi; if [ "$2" = -swift-version ]; then out="${!#}"; touch "$out"; chmod +x "$out"; fi')
        self.stub('codesign','exit 0')
        self.stub('sips','cp "$4" "$6"')
        self.stub('iconutil','test "$(find "$3" -name "*.png" | wc -l)" -eq 10 && echo icon > "$5"')
        self.stub('open','exit 1')
        env = dict(self.env,PATH=str(self.home/'bin')+':/usr/bin:/bin',TMPDIR=str(self.home))
        result=subprocess.run(['bash',source/'Install.command','--verify-build'],env=env,capture_output=True,text=True)
        self.assertEqual(result.returncode,0,result.stderr)
        self.assertIn('Verified signed',result.stdout)
        self.assertIn('OllaPilot Lite',result.stdout)
        self.stub('plutil','exit 0')
        full=subprocess.run(['bash',source/'Install.command','--verify-build'],
                            env=dict(env,OLLAPILOT_EDITION='Full'),capture_output=True,text=True)
        self.assertEqual(full.returncode,0,full.stderr)
        self.assertIn('OllaPilot Full',full.stdout)
        self.stub('uname','if [ "$1" = -s ]; then echo Darwin; else echo x86_64; fi')
        self.assertIn('Apple Silicon',self.check_build(False))
        cross=subprocess.run(['bash',source/'Install.command','--verify-build'],env=env,capture_output=True,text=True)
        self.assertEqual(cross.returncode,0,cross.stderr)
        self.assertIn('Cross-compiling',cross.stdout)
        self.stub('xcrun','if [ "$1" = lipo ]; then exit 1; fi; exit 0')
        bad=subprocess.run(['bash',source/'Install.command','--verify-build'],env=env,capture_output=True,text=True)
        self.assertNotEqual(bad.returncode,0)
        self.assertFalse((self.home/'Applications').exists())
        self.assertFalse(list(self.home.glob('.OllaPilot.*')))
    def test_setup_order_and_retry(self):
        self.assertNotIn("Required:", self.call("both","preflight"))
        self.assertFalse((self.home/'Library').exists())
        self.assertFalse((self.home/'bin/ollama').exists())
        output = self.call("both","setup")
        self.assertLess(output.index("brew install ollama"), output.index("pip install"))
        (self.home/'bin/brew').unlink()
        (self.home/'bin/uv').unlink()
        self.assertEqual(self.call("both","setup").count("already installed"),2)
        self.call("both","start",False)
    def test_setup_blocker_prevents_first_install(self):
        self.stub('../Library/Application Support/OllaPilot/env/bin/open-webui','exit 0')
        self.assertIn("Required: Open WebUI is incomplete", self.call("both","preflight"))
        self.call("both","setup",False)
        self.assertFalse((self.home/'bin/ollama').exists())
    def test_setup_external_endpoint(self):
        self.stub('nc','[ "${!#}" = 11434 ]')
        self.stub('plutil',"""if [ "$(cat)" = '{"version":"1.0"}' ]; then echo 1.0; else exit 1; fi""")
        self.assertIn("Required: Port 11434",self.call("both","setup",False))
        self.assertFalse((self.home/'Library').exists())
        self.stub('curl',"""echo '{"version":"1.0"}' """)
        output=self.call("both","setup")
        self.assertIn('Ollama is already running',output)
        self.assertIn('pip install',output)
        self.assertFalse((self.home/'bin/ollama').exists())
    def test_setup_stops_on_first_failure(self):
        self.stub('brew','[ "$1" = --version ]')
        self.assertIn("installation failed", self.call("both","setup",False))
        self.assertFalse((self.home/'Library/Application Support/OllaPilot/env').exists())
    def test_recheck(self):
        self.assertNotIn("Required:",self.call("ollama","preflight"))
        self.env["TAKEN"]="0"
        self.assertIn("occupied",self.call("ollama","preflight"))
        self.call("ollama","install",False)
    def test_ollama(self):
        self.assertEqual(self.call('ollama','install'),'brew install ollama')
        self.call('ollama','install',False)
        self.stub('ollama','echo "$OLLAMA_HOST $*"')
        self.assertEqual(self.call('ollama','start'),'127.0.0.1:11434 serve')
    def test_web(self):
        result=self.call('web','install')
        self.assertIn('venv --python 3.12 env',result)
        self.assertIn('pip install --python env/bin/python open-webui',result)
        self.stub('../Library/Application Support/OllaPilot/env/bin/open-webui','echo "$DATA_DIR $OLLAMA_BASE_URL $*"')
        self.assertEqual(self.call('web','start'),str(self.home)+'/Library/Application Support/OllaPilot/data http://127.0.0.1:11434 serve --host 127.0.0.1 --port 8080')
    def test_alternate_web_profiles(self):
        self.stub('../Library/Application Support/OllaPilot/env/bin/open-webui',
                  'echo "$DATA_DIR|$ENABLE_OLLAMA_API|$OPENAI_API_BASE_URLS|$OPENAI_API_KEYS"')
        self.stub('../Library/Application Support/OllaPilot/env/bin/python','echo 1.0')
        for engine, port in [('studio',1234),('omlx',8011),('llama',8012),('mlx',8013)]:
            result = subprocess.run(['bash',self.script,'web','start',engine],env=self.env,
                                    capture_output=True,text=True,check=True)
            self.assertEqual(result.stdout.strip(), str(self.home/'Library/Application Support/OllaPilot/profiles'/engine)
                             + f'|False|http://127.0.0.1:{port}/v1|local')
        result=subprocess.run(['bash',self.script,'web','start','../other'],env=self.env)
        self.assertEqual(result.returncode,64)

    def test_icon_and_release(self):
        import plistlib, struct
        info = plistlib.loads((source/'Info.plist').read_bytes())
        self.assertEqual(info['CFBundleIconFile'], 'OllaPilot.icns')
        self.assertEqual(info['CFBundleShortVersionString'], '0.7.0')
        with (source/'OllaPilot.png').open('rb') as f:
            header = f.read(24)
        self.assertEqual(header[:8], bytes.fromhex('89504e470d0a1a0a'))
        width, height = struct.unpack('>II', header[16:])
        self.assertEqual(width, height)
        self.assertGreaterEqual(width, 1024)
    def test_app_identity(self):
        import plistlib
        info = plistlib.loads((source/'Info.plist').read_bytes())
        self.assertEqual(info['CFBundleIdentifier'], 'io.ollapilot.manager')
        for key in ('CFBundleName', 'CFBundleExecutable'):
            self.assertEqual(info[key], 'OllaPilot')
        self.assertTrue((source/'OllaPilot.swift').is_file())
        self.assertIn('OllaPilot.swift', (source/'Install.command').read_text())
        self.assertIn('bash Install.command --verify-build', (source/'.github/workflows/mac.yml').read_text())
    def test_collisions(self):
        self.env['TAKEN']='0'
        for id in ('ollama','web'):
            for action in ('start','install'):
                self.assertIn('occupied',self.call_error(id,action))
    def call_error(self,id,action):
        p=subprocess.run(['bash',self.script,id,action],env=self.env,capture_output=True,text=True)
        self.assertNotEqual(p.returncode,0)
        return p.stderr
    def test_read_only_checks(self):
        for id,port,host in [('ollama',11434,'formulae.brew.sh'),('web',8080,'pypi.org')]:
            self.assertIn(f'127.0.0.1:{port}/api/version',self.call(id,'probe'))
            self.assertIn(host,self.call(id,'latest'))
        self.assertFalse((self.home/'bin/ollama').exists())
    def test_reject_unknown(self):
        self.call('unknown','install',False)
        self.call('web','delete',False)
    def test_existing_app(self):
        (self.home/'FakeApps/Ollama.app').mkdir(parents=True)
        self.call('ollama','install',False)
if __name__=='__main__': unittest.main()
