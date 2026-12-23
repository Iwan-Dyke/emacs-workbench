"""Optional compatibility test with jira-cli and a synthetic loopback HTTP server."""

from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import re
import runpy
import shutil
import subprocess
import tempfile
import threading
import unittest
from urllib.parse import parse_qs, urlsplit


ROOT = Path(__file__).resolve().parents[1]
FIXTURES = ROOT / "test" / "fixtures"


class JiraFixture(BaseHTTPRequestHandler):
    """Return just the responses required by this scenario. No JQL evaluator."""

    def log_message(self, *args):
        pass

    def search(self, jql):
        issues = self.server.issues
        if "resolved >=" in jql:
            return [i for i in issues if i["fields"].get("resolutiondate")]
        if "due >=" in jql:
            return [i for i in issues if i["fields"].get("duedate")]
        if 'issuetype = "Task"' in jql:
            return [i for i in issues if i["fields"]["issuetype"]["name"] == "Task"]
        if "parent in" in jql:
            parents = re.search(r"parent in \(([^)]+)\)", jql).group(1).split(",")
            return [i for i in issues if i["key"] in parents or
                    i["fields"].get("parent", {}).get("key") in parents]
        batch = re.search(r"key in \(([^)]*)\)", jql)
        if batch:
            return [i for i in issues if i["key"] in batch.group(1).split(",")]
        if "statusCategory" in jql:
            return [i for i in issues if i["fields"]["status"]["name"] == "To Do"]
        if "assignee" in jql:
            return [issues[0]]
        return [i for i in issues if '"' + i["fields"]["status"]["name"] + '"' in jql]

    def do_GET(self):
        request = urlsplit(self.path)
        if request.path == "/rest/api/3/search/jql":
            jql = parse_qs(request.query)["jql"][0]
            self.server.calls.append(jql)
            rows = self.search(jql)
            result = {"issues": rows, "isLast": True, "total": len(rows)}
        elif request.path == "/rest/api/3/issue/WB-102":
            self.server.calls.append("detail")
            result = self.server.issues[1]
        else:
            self.send_error(404)
            return
        payload = json.dumps(result).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)


class DeliveryClient(unittest.TestCase):
    def test_search_cache_and_explicit_original(self):
        if not shutil.which("jira"):
            self.fail("This optional test requires jira-cli on PATH")
        with tempfile.TemporaryDirectory() as home, HTTPServer(("127.0.0.1", 0), JiraFixture) as server:
            server.calls = []
            server.issues = runpy.run_path(str(FIXTURES / "delivery-jira.py"))["issues"]
            server.issues[1]["fields"]["customfield_12345"] = "Value from a mapped field"
            config = Path(home) / "client.yml"
            config.write_text(
                f"server: http://127.0.0.1:{server.server_port}\n"
                "installation: Cloud\nlogin: test@example.invalid\nproject:\n  key: WB\n")
            # Use only the loopback fixture. Inherit no Jira settings, real HOME,
            # credentials, browser, keyring session or proxy from the caller.
            env = {"HOME": home, "TMPDIR": home, "TZ": "UTC", "TERM": "dumb",
                   "JIRA_CONFIG_FILE": str(config), "JIRA_API_TOKEN": "synthetic",
                   "NO_PROXY": "127.0.0.1", "PATH": os.environ["PATH"]}
            # A relocatable Emacs can keep its built-in Lisp and character
            # tables outside the system prefix. Preserve its runtime paths.
            for key in ("LD_LIBRARY_PATH", "LANG", "EMACSDATA", "EMACSDOC",
                        "EMACSLOADPATH", "EMACSPATH", "EMACSNATIVELOADPATH"):
                if key in os.environ:
                    env[key] = os.environ[key]
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                subprocess.run(["emacs", "-Q", "--batch", "-L", "test", "-l", "test-helper",
                                "-l", "test/unit/test-delivery.el", "-l", str(FIXTURES / "delivery-client.el")],
                               env=env, cwd=ROOT, stdin=subprocess.DEVNULL, timeout=60, check=True)
            finally:
                server.shutdown()
                thread.join()
            self.assertEqual(server.calls.count("detail"), 1)
            self.assertEqual(server.calls[-1], "detail")
            self.assertEqual(sum("key in (WB-104)" in q for q in server.calls), 1)
            tasks = [q for q in server.calls if 'issuetype = "Task"' in q]
            self.assertEqual(len(tasks), 2)
            for query in tasks:
                self.assertIn("statusCategory != Done", query)
                self.assertIn("ORDER BY created ASC", query)
                self.assertIn("WB-102", query)
            families = [q for q in server.calls if "parent in" in q and "resolved" not in q and q not in tasks]
            self.assertEqual(len(families), 2)
            for query in families:
                self.assertIn("parent in (WB-10,WB-20,WB-30)", query)
                self.assertNotIn("issuetype", query.lower())
                self.assertIn("ORDER BY Rank ASC", query)
            self.assertEqual(sum('startOfDay("-1d")' in q for q in server.calls), 2)
            self.assertEqual(sum("team =" in q and "due >=" in q for q in server.calls), 2)


if __name__ == "__main__":
    unittest.main()
