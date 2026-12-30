import importlib.machinery, importlib.util, json, os, shutil, subprocess, sys, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
HELPER = os.path.join(HERE, "..", "bin", "shepherdr")


class Helper(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.dir)
        os.mkdir(self.dir + "/bin")
        for name in ("herdr", "tailscale"):
            shutil.copy(f"{HERE}/fake-{name}", f"{self.dir}/bin/{name}")
        self.write("machines", [{"id": i, "label": i, "target": f"me@{i}", "session": "default", "enabled": i != "c"} for i in "abc"])
        self.write("remote", {"local": {"version": "0.9.5"}, "a": {"version": "0.9.1", "agents": ["working", "idle", "odd"]}})
        self.write("tailscale", {"BackendState": "Running", "Self": {"Online": True}, "Peer": {
            "k": {"DNSName": "Lap.tail.ts.net.", "HostName": "Lap", "OS": "linux", "Online": False, "TailscaleIPs": ["100.1.1.1"]}}})

    def write(self, name, value):
        with open(f"{self.dir}/{name}.json", "w") as f:
            json.dump(value, f)

    def run_helper(self, *args, stdin=""):
        env = dict(os.environ, FAKE=self.dir, PATH=self.dir + "/bin:" + os.environ["PATH"])
        return subprocess.run([HELPER, *args], env=env, input=stdin, capture_output=True, text=True, timeout=30)

    def saved(self):
        with open(self.dir + "/machines.json") as f:
            return {m["id"]: m for m in json.load(f)}

    def log(self):
        with open(self.dir + "/log") as f:
            return f.read().splitlines()

    def test_list(self):
        got = json.loads(self.run_helper("list").stdout)
        self.assertEqual([m["enabled"] for m in got["machines"]], [True, True, False])
        self.assertEqual(got["tailscale"][0]["name"], "lap")
        self.assertIs(got["tailscale"][0]["online"], False)
        self.assertEqual(self.log(), ["machine list --json"])

    def test_tailscale_is_unknown_while_this_machine_is_off_it(self):
        self.write("tailscale", {"BackendState": "Running", "Self": {"Online": False}, "Peer": {}})
        self.assertIsNone(json.loads(self.run_helper("list").stdout)["tailscale"])
        os.remove(self.dir + "/tailscale.json")
        self.assertIsNone(json.loads(self.run_helper("list").stdout)["tailscale"])

    def test_probe(self):
        got = {r["id"]: r for r in map(json.loads, self.run_helper("probe", "local", "a", "b").stdout.splitlines())}
        self.assertEqual(got["a"]["version"], "0.9.1")
        self.assertEqual((got["a"]["agents"]["working"], got["a"]["agents"]["unknown"]), (1, 1))
        self.assertTrue(got["local"]["ok"])
        self.assertFalse(got["b"]["ok"])

    def test_set(self):
        self.assertEqual(self.run_helper("set", "--on", "c", "--off", "a", "b").returncode, 0)
        self.assertEqual({k: m["enabled"] for k, m in self.saved().items()}, {"a": False, "b": False, "c": True})
        self.assertEqual(self.run_helper("set", "--on", "gone", "--off").returncode, 1)

    def test_rename_and_remove(self):
        self.run_helper("rename", "a", "--label")
        self.assertEqual(self.saved()["a"]["label"], "--label")
        self.run_helper("remove", "a")
        self.assertNotIn("a", self.saved())

    def test_add(self):
        self.assertEqual(self.run_helper("add", "me@new", "new/me", stdin="\n").returncode, 0)
        self.assertEqual(self.saved()["new"]["label"], "new/me")

    def test_never_hands_ssh_an_option_or_a_command(self):
        for bad in ("-oProxyCommand=x", "a b", "a;b", "$(x)", ""):
            self.assertEqual(self.run_helper("add", bad, "x", stdin="\n").returncode, 2, bad)
            self.assertEqual(self.run_helper("update", bad, "default", "1.0", stdin="\n").returncode, 2, bad)
        self.assertEqual(self.run_helper("update", "local", "default", "1;x", stdin="\n").returncode, 2)


def update_script():
    sys.dont_write_bytecode = True
    loader = importlib.machinery.SourceFileLoader("shepherdr", HELPER)
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader("shepherdr", loader))
    loader.exec_module(module)
    return module.UPDATE


@unittest.skipIf(os.geteuid() == 0, "root can write anywhere")
class SharedUpdate(unittest.TestCase):
    """The update of a copy the user can't write to. sudo only records what it was
    asked to run, and stat answers for a made-up owner and mode."""

    def setUp(self):
        self.dir = os.path.realpath(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.dir)
        for name in ("shared", "other"):
            os.mkdir(f"{self.dir}/{name}")
            self.addCleanup(os.chmod, f"{self.dir}/{name}", 0o755)
        with open(self.dir + "/shared/herdr", "w") as f:
            f.write('#!/bin/sh\ncase "$*" in --version) echo herdr 0.9.1 ;; *status*) echo "version: 0.9.1" ;; esac\n')
        os.chmod(self.dir + "/shared/herdr", 0o555)

    def update(self, odd="", facts="", path="shared"):
        """Everything is root's and 755, but for the path `odd`, which is `facts`."""
        for name in ("shared", "other"):
            os.chmod(f"{self.dir}/{name}", 0o555)
        fakes = f"""
stat() {{ for last; do :; done; if [ "$last" = "{odd}" ]; then echo "{facts}"; else echo "0 755"; fi; }}
sudo() {{ echo "SUDO $*"; }}
pacman() {{ return 1; }}
"""
        env = dict(os.environ, PATH=f"{self.dir}/{path}:/usr/bin:/bin")
        return subprocess.run(["bash", "-c", fakes + update_script(), "shepherdr", "default", "0.9.5"],
                              env=env, input="y\n", capture_output=True, text=True, timeout=30).stdout

    def test_root_owned_copy_is_updated(self):
        self.assertIn(f"SUDO {self.dir}/shared/herdr update", self.update())

    def test_anything_someone_else_could_change_is_refused(self):
        herdr, folder = self.dir + "/shared/herdr", self.dir + "/shared"
        for odd, facts in ((herdr, "1001 755"), (herdr, "0 775"), (herdr, "0 757"), (folder, "1001 755"),
                           (folder, "0 2775"), (self.dir, "0 1777"), ("/", "1001 755"), (herdr, "")):
            out = self.update(odd, facts)
            self.assertNotIn("SUDO", out, (odd, facts))
            self.assertIn("Not updating it", out, (odd, facts))

    def test_a_link_is_judged_by_where_it_leads(self):
        os.symlink(self.dir + "/shared/herdr", self.dir + "/other/herdr")
        self.assertIn(f"SUDO {self.dir}/shared/herdr update", self.update(path="other"))
        self.assertNotIn("SUDO", self.update(self.dir + "/shared", "1001 755", path="other"))


if __name__ == "__main__":
    unittest.main()
