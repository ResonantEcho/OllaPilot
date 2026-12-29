"""Network-free alternate engine tests. Never install or start real servers."""
import subprocess
import tempfile
import unittest
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[1]


class Engines(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="Engine Test ")
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.script = self.home / "engines.sh"
        self.script.write_text((SOURCE / "engines.sh").read_text()
                               .replace("/opt/homebrew", "$HOME/brew")
                               .replace("brew=$HOME/brew/bin/brew", 'brew="$HOME/brew/bin/brew"'))
        (self.home / "cancel.sh").write_bytes((SOURCE / "cancel.sh").read_bytes())
        self.env = dict(HOME=temp.name, TMPDIR=temp.name, PATH="/usr/bin:/bin")
        self.stub("bin/nc", "exit ${TAKEN:-1}")
        self.stub("bin/sw_vers", "echo ${OS:-15.0}")
        self.stub("bin/brew", """
echo "$*" >> "$HOME/calls"
case "$*" in
    --version) exit 0 ;;
    'tap jundot/omlx https://github.com/jundot/omlx') exit 0 ;;
    'install jundot/omlx/omlx') out=opt/omlx/bin/omlx ;;
    'install llama.cpp') out=opt/llama.cpp/bin/llama-server ;;
    'install uv') out=bin/uv; cp "$HOME/brew/uvstub" "$HOME/brew/$out"; exit $? ;;
    *) exit 1 ;;
esac
mkdir -p "$HOME/brew/$(dirname "$out")"
cp "$HOME/brew/run" "$HOME/brew/$out"
""")
        self.stub("uvstub", """
case "$1" in
    venv) mkdir -p "$4/bin"; cp "$HOME/brew/run" "$4/bin/python" ;;
    pip) [ "$5" = mlx-lm ] && cp "$HOME/brew/run" "${4%/*}/mlx_lm.server" ;;
    *) exit 1 ;;
esac
""")
        self.stub("run", 'printf "%s\\n" "$@"')
        self.stub("bin/curl", """
echo "$*" > "$HOME/request"
while [ "$1" != -o ]; do shift; done
echo "${BODY:-valid}" > "$2"
echo "${CODE:-200}"
exit "${FAIL:-0}"
""")
        self.stub("bin/plutil", '[ "$*" = "-type data -expect array ${!#}" ] && grep -qx valid "${!#}"')

    def stub(self, name, body):
        path = self.home / "brew" / name
        path.parent.mkdir(exist_ok=True, parents=True)
        path.write_text("#!/bin/bash\nset -eu\n" + body + "\n")
        path.chmod(0o755)

    def invoke(self, *args, code=0):
        p = subprocess.run(["bash", self.script, *args], capture_output=True, text=True,
                           env=self.env, timeout=8)
        self.assertEqual(p.returncode, code, p.stdout + p.stderr)
        return p.stdout.strip()

    def test_engine_paths_and_bindings(self):
        models = self.home / "Models & Files"
        models.mkdir()
        (models / "config.json").write_text("{}")
        gguf = models / "test $name.gguf"
        gguf.touch()
        progress = self.home / "progress"
        progress.touch()
        self.env.update(OLLAPILOT_PROGRESS=str(progress))
        for name, path, args, port in [
                ("omlx", models, ["serve", "--model-dir"], "8011"),
                ("llama", gguf, ["-m"], "8012"),
                ("mlx", models, ["--model"], "8013")]:
            self.assertEqual(self.invoke(name, "status"), "missing")
            self.assertNotIn("Required:", self.invoke(name, "preflight"))
            self.invoke(name, "install")
            self.assertIn("Installing", progress.read_text())
            self.assertEqual(self.invoke(name, "status"), "installed")
            self.invoke(name, "install", code=1)
            self.assertEqual(self.invoke(name, "start", path).splitlines(),
                             args + [str(path), "--host", "127.0.0.1", "--port", port])
            self.invoke(name, "start", "remote/repo", code=1)
            self.invoke(name, "start", models / "config.json", code=1)
            self.env["TAKEN"] = "0"
            self.invoke(name, "start", path, code=1)
            del self.env["TAKEN"]
        self.assertIn("tap jundot/omlx https://github.com/jundot/omlx", (self.home / "calls").read_text())

    def test_preflight_and_allowlist(self):
        self.invoke("bad", "install", code=64)
        self.invoke("mlx", "remove", code=64)
        self.env["OS"] = "14.6"
        self.assertIn("Required: oMLX", self.invoke("omlx", "preflight"))
        self.invoke("omlx", "install", code=1)
        (self.home / "brew/bin/brew").unlink()
        self.assertIn("Homebrew is missing", self.invoke("llama", "preflight"))
        self.assertFalse((self.home / "calls").exists())

    def test_cancel_before_install(self):
        control = self.home / "control"
        control.mkdir(mode=0o700)
        (control / "cancel").touch()
        self.env["OLLAPILOT_CONTROL"] = str(control)
        for name in ["omlx", "llama", "mlx"]:
            self.invoke(name, "install", code=130)
        self.assertFalse((self.home / "calls").exists())

    def test_probe(self):
        for name, port in [("omlx", 8011), ("llama", 8012), ("mlx", 8013)]:
            self.assertEqual(self.invoke(name, "probe"), "online")
            request = (self.home / "request").read_text()
            self.assertIn(f"http://127.0.0.1:{port}/v1/models", request)
            self.assertIn("--noproxy *", request)
            self.assertNotIn("-L", request)
        for change, expected in [(dict(CODE="401"), "auth"), (dict(CODE="302"), "occupied"),
                                 (dict(CODE="200", BODY="bad"), "occupied"),
                                 (dict(FAIL="1"), "offline"), (dict(TAKEN="0"), "occupied")]:
            self.env.update(change)
            self.assertEqual(self.invoke("mlx", "probe"), expected)
        self.assertFalse(list(self.home.glob("ollapilot-probe.*")))
