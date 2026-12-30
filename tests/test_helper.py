import json, os, shutil, subprocess, tempfile, unittest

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


if __name__ == "__main__":
    unittest.main()
