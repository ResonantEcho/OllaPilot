import os, pathlib, subprocess, tempfile, unittest
P = pathlib.Path
source = P(__file__).resolve().parents[1]

class Services(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='Mac Home ')
        self.addCleanup(tmp.cleanup)
        self.home = P(tmp.name)
        self.env = dict(HOME=tmp.name, PATH='/usr/bin:/bin')
        self.script = self.home/'service.sh'
        self.script.write_text((source/'service.sh').read_text()
            .replace('/opt/homebrew/bin:/usr/local/bin', '$HOME/bin')
            .replace('/opt/homebrew/opt/ollama/bin/ollama', '$HOME/bin/ollama')
            .replace('/Applications/Ollama.app', '/FakeApps/Ollama.app'))
        self.stub('nc','exit ${TAKEN:-1}')
        self.stub('brew','echo "brew $*"; touch "$HOME/bin/ollama"; chmod +x "$HOME/bin/ollama"')
        self.stub('uv','echo "$*"; mkdir -p env/bin; touch env/bin/open-webui; chmod +x env/bin/open-webui')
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
    def test_legacy_environment_stays_in_place(self):
        directory = self.home/'Library/Application Support'
        legacy = directory/'LocalDeck'
        current = directory/'OllaPilot'
        self.stub('../Library/Application Support/LocalDeck/env/bin/open-webui', 'echo "$DATA_DIR"')
        self.assertEqual(self.call('web','start'), str(legacy/'data'))
        self.assertFalse(current.exists())
        self.stub('../Library/Application Support/OllaPilot/env/bin/open-webui', 'echo "$DATA_DIR"')
        self.assertEqual(self.call('web','start'), str(current/'data'))
        self.assertTrue((legacy/'env/bin/open-webui').exists())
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
