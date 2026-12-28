from pathlib import Path
import subprocess
import tempfile
import unittest

CLIENTS = {
    "anything": ("anythingllm", "AnythingLLM"),
    "chatbox": ("chatbox", "Chatbox"),
    "cherry": ("cherry-studio", "Cherry Studio"),
    "lobe": ("lobehub", "LobeHub"),
}

class Desktop(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="Olla Home ")
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        (self.home/'cancel.sh').write_bytes((Path(__file__).resolve().parents[1]/'cancel.sh').read_bytes())
        self.system = self.home / "System Apps"
        self.system.mkdir()
        self.bin = self.home / "bin"
        self.bin.mkdir()
        self.log = self.home / "calls"
        self.script = self.home / "desktop.sh"
        self.script.write_text((Path(__file__).resolve().parents[1] / "desktop.sh").read_text()
            .replace('PATH="/usr/bin:', 'PATH="$HOME/bin:/usr/bin:')
            .replace('brew=/opt/homebrew/bin/brew','brew="$HOME/bin/brew"')
            .replace('system=/Applications','system="$HOME/System Apps"'))
        self.stub("brew", """
if [ "$1" = list ]; then echo "${INSTALLED:-}"; exit "${LIST_ERROR:-0}"; fi
echo "$*" >> "$HOME/calls"
[ "$1" = install ] && [ "$2" = --quiet ] && [ "$3" = --cask ] || exit 7
[ "$5" = "homebrew/cask/$CASK" ] || exit 8
app="${4#--appdir=}/$APP.app/Contents"
mkdir -p "$app"
touch "$app/Info.plist"
""")
        self.stub("spctl",'[ "$3" = execute ] && [ -d "$4" ] && exit "${DENIED:-0}"; exit 1')
        self.stub("curl",'''[ "${!#}" = "https://formulae.brew.sh/api/cask/$CASK.json" ] || exit 2
echo '{"version":"1.2.3"}' ''')
        self.stub("plutil", """grep -F '"version":"1.2.3"' >/dev/null && echo 1.2.3""")

    def stub(self, name, body):
        path = self.bin / name
        path.write_text("#!/bin/bash\n" + body + "\n")
        path.chmod(0o755)

    def call(self, key, action, ok=True, **extra):
        cask, app = CLIENTS.get(key, ("", ""))
        result = subprocess.run(["bash",self.script,key,action],capture_output=True,text=True,
            env=dict(HOME=str(self.home),PATH="/usr/bin:/bin",CASK=cask,APP=app,**extra))
        self.assertEqual(result.returncode == 0, ok, result.stderr+result.stdout)
        return result.stdout.strip()

    def test_clients(self):
        for key, (_, name) in CLIENTS.items():
            with self.subTest(client=key):
                self.assertEqual(self.call(key,"path",False),"")
                self.assertEqual(self.call(key,"latest"),"1.2.3")
                self.assertNotIn("Required:",self.call(key,"preflight"))
                self.call(key,"install")
                self.assertEqual(self.call(key,"path"),str(self.system / (name+".app")))
                self.call(key,"install",False)
        self.assertEqual(len(self.log.read_text().splitlines()),4)

    def test_cancel_before_cask_install(self):
        control = self.home/'control'
        control.mkdir(mode=0o700)
        (control/'cancel').touch()
        result = subprocess.run(['bash', self.script, 'cherry', 'install'],
            env=dict(HOME=str(self.home), PATH='/usr/bin:/bin', OLLAPILOT_CONTROL=str(control)),
            capture_output=True, text=True, timeout=8)
        self.assertEqual(result.returncode, 130, result.stderr)
        self.assertFalse(self.log.exists())

    def test_late_cancel_still_verifies_desktop(self):
        control = self.home/'control'
        control.mkdir(mode=0o700)
        with (self.bin/'brew').open('a') as script:
            script.write('[ -f "$HOME/control/protected" ] || exit 9\ntouch "$HOME/control/cancel"\n')
        self.stub('spctl', '[ -f "$HOME/control/protected" ] && touch "$HOME/verified"')
        self.call('cherry', 'install', OLLAPILOT_CONTROL=str(control))
        self.assertTrue((control/'cancel').exists())
        self.assertTrue((self.home/'verified').exists())
        self.assertTrue((self.system/'Cherry Studio.app/Contents/Info.plist').exists())

    def test_install_checkpoint(self):
        progress = self.home/'progress'
        progress.touch()
        self.call('cherry','install',OLLAPILOT_PROGRESS=str(progress))
        self.assertEqual(progress.read_text().strip(), '3|3|Verifying Cherry Studio with macOS')

    def test_missing_brew(self):
        (self.bin / "brew").unlink()
        report=self.call("anything","preflight")
        self.assertIn("Required: Homebrew is missing",report)
        self.assertIn("https://brew.sh",report)
        self.call("anything","install",False)
        self.assertFalse(self.log.exists())

    def test_conflicts(self):
        self.call("lobe","install",False,INSTALLED="lobehub")
        self.call("lobe","install",False,LIST_ERROR="1")
        (self.system / "LobeHub.app").symlink_to("missing")
        self.call("lobe","install",False)
        self.assertFalse(self.log.exists())

    def test_personal_fallback(self):
        self.system.rmdir()
        self.call("cherry","install")
        self.assertEqual(self.call("cherry","path"),str(self.home / "Applications/Cherry Studio.app"))
        self.call("cherry","install",False)

    def test_gatekeeper_rejection(self):
        self.call("anything","install",False,DENIED="1")
        self.call("anything","verify",False,DENIED="1")
        self.assertEqual(self.call("anything","verify"),"ok")

    def test_reject_unknown(self):
        self.call("untrusted","install",False)
        self.call("chatbox","delete",False)
        self.assertFalse(self.log.exists())

if __name__ == "__main__":
    unittest.main()
