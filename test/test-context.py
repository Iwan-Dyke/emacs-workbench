"""Exercise the installed-style launcher with a private emacsclient fixture."""

import base64
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


class ContextFixture(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.command = str(self.bin / "workbench")
        for filename in ("workbench", "workbench-context.py"):
            shutil.copy2(Path(__file__).resolve().parents[1] / "bin" / filename, self.bin)
        self.project = self.root / 'a project "with quotes" (λ)'
        self.project.mkdir()
        # A tool query should never source the startup file, import modules
        # from the project or ask an alternate editor to create a daemon.
        (self.bin / "workbench.local").write_text("echo unexpected; exit 4\n")
        (self.bin / "workbench.local").chmod(0o600)
        (self.project / "json.py").write_text("raise RuntimeError('project imported')\n")
        (self.project / ".env").write_text("FASTMCP_PORT=invalid\n")
        self.client = self.bin / "emacsclient"
        self.client.write_text("""#!/bin/sh
set -eu
test -z "${ALTERNATE_EDITOR+x}${EMACS_SERVER_FILE+x}${EMACS_SOCKET_NAME+x}"
printf '%s\\n' "$@" >> "$TEST_ROOT/calls"
pwd -P > "$TEST_ROOT/dir"
echo 'private diagnostic' >&2
if test -f "$TEST_ROOT/fail"; then exit 1; fi
cat "$TEST_ROOT/reply"
""")
        self.client.chmod(0o700)
        self.env = {
            "HOME": str(self.root),
            "PATH": str(self.bin) + os.pathsep + os.environ["PATH"],
            "ALTERNATE_EDITOR": "unsafe",
            "EMACS_SERVER_FILE": "unrelated-server",
            "EMACS_SOCKET_NAME": "other-profile",
            "TEST_ROOT": str(self.root),
        }
        self.reply = self.root / "reply"
        self.calls = self.root / "calls"

    def answer(self, profile):
        view = {"version": 1, "profile": profile, "editor": {
            "path": "src/hi.py", "excerpt": {"text": 'code "λ" ☃\n\\text\n'}
        }}
        encoded = base64.b64encode(json.dumps(view, ensure_ascii=False).encode())
        self.reply.write_text(json.dumps(encoded.decode()) + "\n")
        return view

    def cli(self, *args):
        return subprocess.run([self.command, "context", *args], env=self.env,
                              cwd=self.project, capture_output=True, timeout=8)


class WorkbenchCLI(ContextFixture):
    def test_only_mcp_uses_the_optional_private_environment(self):
        python = self.root / ".local/share/emacs-workbench/mcp/bin/python3"
        python.parent.mkdir(parents=True)
        python.write_text('#!/bin/sh\nprintf "%s\\n" "$@"\n')
        python.chmod(0o700)
        result = subprocess.run(
            [self.command, "mcp", "work"], env=self.env, cwd=self.project,
            check=True, capture_output=True, timeout=8, text=True,
        )
        self.assertEqual(result.stdout.splitlines(),
                         ["-I", str(self.bin / "workbench-context.py"), "mcp", "work"])
        expected = self.answer("work")
        self.assertEqual(json.loads(self.cli("work").stdout), expected)

    def test_explicit_profile_wins_and_data_round_trips(self):
        self.env["WORKBENCH_PROFILE"] = "personal"
        expected = self.answer("work")
        result = self.cli("work")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, b"")
        self.assertEqual(json.loads(result.stdout), expected)
        self.assertEqual(self.calls.read_text().splitlines(), [
            "--socket-name", "workbench-work", "--timeout=3",
            "--eval", '(workbench-context-query "work")',
        ])
        self.assertEqual((self.root / "dir").read_text().strip(), str(self.project.resolve()))

    def test_pane_inherits_profile(self):
        self.env["WORKBENCH_PROFILE"] = "personal"
        expected = self.answer("personal")
        self.assertEqual(json.loads(self.cli().stdout), expected)
        self.assertIn("workbench-personal", self.calls.read_text())

    def test_invalid_profile_and_extra_arguments_never_reach_emacs(self):
        for args in ((), ("other",), ("work", "other"), ('work") (extra)',)):
            self.assertNotEqual(self.cli(*args).returncode, 0)
        self.env["WORKBENCH_PROFILE"] = "invalid"
        self.assertNotEqual(self.cli().returncode, 0)
        self.assertFalse(self.calls.exists())

    def test_bad_replies_and_failing_client_do_not_expose_raw_output(self):
        for reply in ("garbage", "42", "{}", '"private diagnostic"', '"e30="'):
            self.reply.write_text(reply)
            result = self.cli("work")
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(result.stdout, b"")
            self.assertNotIn(b"private", result.stderr)
        self.answer("personal")
        self.assertNotEqual(self.cli("work").returncode, 0)
        (self.root / "fail").touch()
        result = self.cli("personal")
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn(b"private", result.stderr)
        self.assertIn(b"workbench-personal", result.stderr)

    def test_denial_explains_recovery_and_does_not_retry(self):
        self.reply.write_text("disabled\n")
        result = self.cli("work")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, b"")
        self.assertIn(b"SPC a s", result.stderr)
        self.assertEqual(self.calls.read_text().count("--eval"), 1)


class WorkbenchMCP(ContextFixture):
    """Run separately with the optional official SDK installed."""

    def test_single_read_only_tool_and_live_revocation(self):
        import anyio
        from mcp import ClientSession
        from mcp.client.stdio import StdioServerParameters, stdio_client

        async def scenario():
            params = StdioServerParameters(
                command=self.command, args=["mcp", "work"], env=self.env, cwd=self.project,
            )
            with anyio.fail_after(15):
                async with stdio_client(params) as (reader, writer):
                    async with ClientSession(reader, writer) as session:
                        await session.initialize()
                        tools = (await session.list_tools()).tools
                        self.assertEqual([t.name for t in tools], ["workbench_context"])
                        tool = tools[0]
                        self.assertTrue(tool.annotations.readOnlyHint)
                        self.assertFalse(tool.annotations.openWorldHint)
                        self.assertFalse(tool.inputSchema["additionalProperties"])
                        self.assertEqual(tool.inputSchema["properties"], {})
                        for name, arguments in (("unknown", {}), (tool.name, {"path": "x"})):
                            self.assertTrue((await session.call_tool(name, arguments)).isError)
                        self.assertFalse(self.calls.exists())
                        expected = self.answer("work")
                        result = await session.call_tool(tool.name, {})
                        self.assertFalse(result.isError, result.content)
                        self.assertEqual(json.loads(result.content[0].text), expected)
                        self.reply.write_text("disabled\n")
                        denied = await session.call_tool(tool.name, {})
                        self.assertTrue(denied.isError)
                        self.assertIn("SPC a s", denied.content[0].text)
                        self.assertNotIn("src/hi.py", denied.content[0].text)

        anyio.run(scenario)


if __name__ == "__main__":
    unittest.main()
