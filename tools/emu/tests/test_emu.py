#!/usr/bin/env python3
"""Local tests for pod/server.py, the emu log client and the workbench lookup, with fakes."""
import http.client
import os
import shutil
import socket
import stat
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
EMU = os.path.join(HERE, "..", "emu")
SERVER = os.path.join(HERE, "..", "pod", "server.py")

FAKE_ADB = """#!/bin/bash
[ "$1" = "-s" ] && shift 2
[ "$1" = get-state ] && { echo device; exit 0; }
echo "adb $*"
"""
FAKE_FORWARDER = """import time
print("I0000 ADB forwarding listening on localhost:5555", flush=True)
time.sleep(600)
"""
# Drops its stream once, like a reset gRPC stream, then stays up.
FLAKY_FORWARDER = """import os, sys, time
marker = os.path.join(os.path.dirname(sys.argv[0]), "dropped")
print("I0000 ADB forwarding listening on localhost:5555", flush=True)
if not os.path.exists(marker):
    open(marker, "w").close()
    time.sleep(1)
    sys.exit(1)
time.sleep(600)
"""
FAKE_GCLOUD = "#!/bin/bash\necho tok\n"


def write(path, body, mode=0o755):
    with open(path, "w") as f:
        f.write(body)
    os.chmod(path, mode)


class ServerCase(unittest.TestCase):
    max_age = "2"
    forwarder = FAKE_FORWARDER

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp()
        bindir = os.path.join(cls.tmp, "bin")
        os.mkdir(bindir)
        write(os.path.join(bindir, "adb"), FAKE_ADB)
        write(os.path.join(bindir, "gcloud"), FAKE_GCLOUD)
        write(os.path.join(cls.tmp, "fwd.py"), cls.forwarder, stat.S_IRUSR | stat.S_IWUSR)
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            cls.port = s.getsockname()[1]
        cls.env = dict(
            os.environ,
            PATH=bindir + os.pathsep + os.environ["PATH"],
            PORT=str(cls.port),
            JOBS_DIR=os.path.join(cls.tmp, "jobs"),
            WORKDIR=os.path.join(cls.tmp, "work"),
            LOG_MAX_AGE=cls.max_age,
            FORWARDER_CMD=f"{sys.executable} {cls.tmp}/fwd.py",
        )
        cls.proc = subprocess.Popen([sys.executable, SERVER], env=cls.env)
        deadline = time.time() + 15
        while time.time() < deadline:
            try:
                if "adb=device" in cls.get("/healthz")[1]:
                    return
            except OSError:
                pass
            time.sleep(0.2)
        raise RuntimeError("server did not become healthy")

    @classmethod
    def tearDownClass(cls):
        cls.proc.terminate()
        cls.proc.wait()

    @classmethod
    def get(cls, path):
        c = http.client.HTTPConnection("127.0.0.1", cls.port, timeout=30)
        c.request("GET", path)
        r = c.getresponse()
        out = r.status, r.read().decode()
        c.close()
        return out

    @classmethod
    def run_cmd(cls, cmd, chunked=False):
        c = http.client.HTTPConnection("127.0.0.1", cls.port, timeout=30)
        c.request("POST", "/run", body=cmd.encode(), encode_chunked=chunked,
                  headers={"Transfer-Encoding": "chunked"} if chunked else {})
        r = c.getresponse()
        out = r.status, r.read().decode().strip()
        c.close()
        return out


class TestServer(ServerCase):
    def test_healthz(self):
        status, body = self.get("/healthz")
        self.assertEqual(status, 200)
        self.assertIn("forwarder=ready", body)
        self.assertIn("adb=device", body)

    def test_run_content_length_and_serial(self):
        status, job = self.run_cmd('echo "serial=$ANDROID_SERIAL"; adb shell id; exit 3')
        self.assertEqual(status, 200)
        _, out = self.get(f"/log?id={job}&offset=0")
        self.assertEqual(out, f"serial=localhost:5555\nadb shell id\n\nEXIT {job} 3\n")

    def test_run_chunked_body(self):
        _, job = self.run_cmd("echo chunked-ok", chunked=True)
        _, out = self.get(f"/log?id={job}&offset=0")
        self.assertEqual(out, f"chunked-ok\n\nEXIT {job} 0\n")

    def test_offset(self):
        _, job = self.run_cmd("echo abcdef")
        _, out = self.get(f"/log?id={job}&offset=3")
        self.assertEqual(out, f"def\n\nEXIT {job} 0\n")
        _, out = self.get(f"/log?id={job}&offset=7")
        self.assertEqual(out, f"\nEXIT {job} 0\n")

    def test_stream_cut_has_no_exit_then_reconnect(self):
        _, job = self.run_cmd("echo a; sleep 4; echo b")
        _, first = self.get(f"/log?id={job}&offset=0")
        self.assertEqual(first, "a\n")  # cut at max age, no EXIT
        rest = ""
        while not rest.endswith(f"\nEXIT {job} 0\n"):  # reconnect like the client
            rest += self.get(f"/log?id={job}&offset={len(first) + len(rest)}")[1]
        self.assertEqual(rest, f"b\n\nEXIT {job} 0\n")

    def test_unknown_job(self):
        self.assertEqual(self.get("/log?id=000000000000&offset=0")[0], 404)
        self.assertEqual(self.get("/log?id=../x&offset=0")[0], 404)


class TestRestart(ServerCase):
    forwarder = FLAKY_FORWARDER

    def test_forwarder_restarts_after_drop(self):
        deadline = time.time() + 20
        while time.time() < deadline:
            body = self.get("/healthz")[1]
            if "restarts=1" in body and "forwarder=ready" in body:
                return
            time.sleep(0.5)
        self.fail(f"forwarder did not come back: {body}")


class TestClient(ServerCase):
    def drive(self, script):
        env = dict(self.env, EMU_POD_BASE=f"http://127.0.0.1:{self.port}",
                   EMU_STATE_DIR=self.tmp)
        r = subprocess.run(
            ["bash", "-c", f'source "{EMU}"; set +e; {script}; echo "rc=$?"'],
            env=env, capture_output=True, text=True, timeout=60,
        )
        return r.stdout

    def test_pod_run_follows_cut_and_returns_exit_code(self):
        out = self.drive("pod_run 'echo one; sleep 4; echo two; exit 4'")
        self.assertEqual(out, "one\ntwo\nrc=4\n")

    def test_pod_run_no_trailing_newline(self):
        out = self.drive("pod_run 'printf abc'")
        self.assertEqual(out, "abcrc=0\n")


# Fake gcloud for the cluster calls: the workbench's status sequence is one
# status per line in $STATES (popped per list call, the last one repeats);
# every call is logged to $CALLS.
FAKE_CLUSTER_GCLOUD = """#!/bin/bash
echo "$*" >>"$CALLS"
case "$1 $2 $3" in
  "container clusters list")
    st="$(head -n 1 "$STATES")"
    # Not sed -i, whose syntax differs between GNU and BSD sed.
    [ "$(wc -l <"$STATES")" -le 1 ] || { tail -n +2 "$STATES" >"$STATES.next" && mv "$STATES.next" "$STATES"; }
    [ "$st" = none ] || printf '%s\\teurope-west1\\n' "$st" ;;
  "container clusters describe") echo gke-x.gke.goog ;;
  "container clusters create-auto") [ ! -e "$CREATE_FAILS" ] ;;
  *) echo tok ;;
esac
"""


class TestCluster(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        bindir = os.path.join(self.tmp, "bin")
        os.mkdir(bindir)
        write(os.path.join(bindir, "gcloud"), FAKE_CLUSTER_GCLOUD)
        # kubectl only records, and prints a cleanup claim when REAPING is set.
        write(os.path.join(bindir, "kubectl"),
              '#!/bin/bash\necho "kubectl $*" >>"$CALLS"\n[[ "$*" != *" get namespace "* ]] || printf %s "${REAPING:-}"\n')
        self.calls = os.path.join(self.tmp, "calls")
        self.env = dict(os.environ, PATH=bindir + os.pathsep + os.environ["PATH"],
                        CALLS=self.calls, STATES=os.path.join(self.tmp, "states"),
                        CREATE_FAILS=os.path.join(self.tmp, "create-fails"),
                        EMU_CLUSTER_POLL="0", EMU_STATE_DIR=self.tmp)

    def bash(self, states, script):
        write(self.env["STATES"], "\n".join(states) + "\n", 0o644)
        r = subprocess.run(["bash", "-c", f'source "{EMU}"; PROJECT=p; {script}'],
                           env=self.env, capture_output=True, text=True, timeout=30)
        calls = ""
        if os.path.exists(self.calls):
            with open(self.calls) as f:
                calls = f.read()
        return r.returncode, r.stdout, r.stderr, calls

    def test_existing_cluster_is_used(self):
        rc, out, _, calls = self.bash(["RUNNING"], 'ensure_cluster; echo "$ENDPOINT"')
        self.assertEqual((rc, out), (0, "gke-x.gke.goog\n"))
        self.assertNotIn("create-auto", calls)

    def test_missing_cluster_is_created_with_its_shape(self):
        rc, out, _, calls = self.bash(["none", "PROVISIONING", "RUNNING"], 'ensure_cluster; echo "$ENDPOINT"')
        self.assertEqual((rc, out), (0, "gke-x.gke.goog\n"))
        create = [c for c in calls.splitlines() if "create-auto" in c]
        self.assertEqual(create, ["container clusters create-auto workbench --location europe-west1 "
                                  "--network staging-runs --subnetwork staging-runs --cluster-ipv4-cidr 10.89.0.0/17 "
                                  "--release-channel regular --enable-dns-access --no-enable-ip-access --async --project p"])

    def test_waits_out_a_delete_then_creates(self):
        rc, _, _, calls = self.bash(["STOPPING", "none", "RUNNING"], "ensure_cluster")
        self.assertEqual(rc, 0)
        self.assertEqual(calls.count("create-auto"), 1)

    def test_lost_create_race_uses_the_other_cluster(self):
        open(self.env["CREATE_FAILS"], "w").close()
        rc, _, _, _ = self.bash(["none", "PROVISIONING", "RUNNING"], "ensure_cluster")
        self.assertEqual(rc, 0)

    def test_failed_create_stops(self):
        open(self.env["CREATE_FAILS"], "w").close()
        rc, _, err, _ = self.bash(["none"], "ensure_cluster")
        self.assertNotEqual(rc, 0)
        self.assertIn("workbench create failed", err)

    def down(self, states, endpoint):
        write(os.path.join(self.tmp, "session"),
              f"PROJECT=saved\nENDPOINT={endpoint}\nSESSION=\nID=x\nNAME=emu-x\n", 0o644)
        # No device session, so only the pod part of down runs.
        return self.bash(states, "SESSION=s; load_state; SESSION=s; "
                                 "dds() { :; }; gcs_rm_prefix() { :; }; cmd_down")

    def test_down_deletes_the_pod_on_the_same_cluster(self):
        rc, _, _, calls = self.down(["RUNNING"], "gke-x.gke.goog")
        self.assertEqual(rc, 0)
        self.assertIn("delete pod,service emu-x", calls)
        self.assertIn("annotate namespace emu last-used=", calls)
        gcloud = [c for c in calls.splitlines() if c.startswith("container ")]
        self.assertTrue(gcloud and all(c.endswith("--project saved") for c in gcloud), gcloud)

    def test_cleanup_claim_is_seen(self):
        self.env["REAPING"] = str(int(time.time()) - 30)
        self.assertEqual(self.bash(["RUNNING"], "reaping")[0], 0)
        for at in ("", str(int(time.time()) - 900)):
            self.env["REAPING"] = at
            self.assertNotEqual(self.bash(["RUNNING"], "reaping")[0], 0)

    def test_down_skips_a_deleted_or_recreated_cluster(self):
        for states, endpoint in ((["none"], "gke-x.gke.goog"), (["RUNNING"], "gke-old.gke.goog")):
            if os.path.exists(self.calls):
                os.remove(self.calls)
            rc, _, _, calls = self.down(states, endpoint)
            self.assertEqual(rc, 0)
            self.assertNotIn("kubectl", calls)
            self.assertFalse(os.path.exists(os.path.join(self.tmp, "session")))


if __name__ == "__main__":
    unittest.main()
