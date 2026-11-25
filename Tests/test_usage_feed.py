import importlib.util
import json
import os
import pathlib
import tempfile
import time
import unittest
from unittest.mock import patch

ROOT = pathlib.Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("usage_feed", ROOT / "scripts/workhub-usage-feed.py")
feed = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(feed)


class UsageFeedChecks(unittest.TestCase):
    def test_claude_allows_only_usage_fields(self):
        value = feed.claude({"api_key": "synthetic-secret", "transcript_path": "/do/not/read", "prompt": "synthetic-private-text", "rate_limits": {"five_hour": {"used_percentage": 23.5, "resets_at": time.time() + 3600}}, "context_window": {"total_input_tokens": 100, "total_output_tokens": 30, "remaining_percentage": 90}})
        raw = json.dumps(value)
        self.assertNotIn("synthetic", raw)
        self.assertNotIn("/do/not/read", raw)
        self.assertEqual(value["windows"][0]["usedPercent"], 23.5)
        self.assertEqual(value["inputTokens"], 100)
        self.assertNotIn("lifetimeTokens", value)

    def test_missing_limits_are_not_zero(self):
        self.assertEqual(feed.claude({})["windows"], [])
        self.assertNotIn("inputTokens", feed.claude({}))

    def test_expired_invalid_or_boolean_metrics_are_discarded(self):
        for percent, reset in ((False, time.time()+60), (101, time.time()+60), (-1, time.time()+60), (25, time.time()-1), (float("nan"), None)):
            self.assertIsNone(feed.window("test", percent, reset))
        self.assertIsNone(feed.count(True))
        self.assertIsNone(feed.count(-1))

    def test_owned_metadata_file_is_private(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(pathlib.Path, "home", return_value=pathlib.Path(directory)):
            feed.save(feed.claude({}))
            target = pathlib.Path(directory) / "Library/Application Support/WorkHub/usage-claude.json"
            self.assertEqual(target.stat().st_mode & 0o777, 0o600)
            self.assertEqual(target.parent.stat().st_mode & 0o777, 0o700)

    def test_symlink_does_not_overwrite_other_files(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(pathlib.Path, "home", return_value=pathlib.Path(directory)):
            home = pathlib.Path(directory)
            victim = home / "existing.txt"
            victim.write_text("preserve")
            folder = home / "Library/Application Support/WorkHub"
            folder.mkdir(parents=True)
            (folder / "usage-claude.json").symlink_to(victim)
            with self.assertRaises(RuntimeError):
                feed.save(feed.claude({}))
            self.assertEqual(victim.read_text(), "preserve")

    def test_codex_requests_only_documented_read_methods(self):
        with tempfile.TemporaryDirectory() as directory:
            executable = pathlib.Path(directory) / "fixture-codex"
            executable.write_text('''#!/usr/bin/python3
import json,sys,pathlib,time,os
assert 'OPENAI_API_KEY' not in os.environ
log = pathlib.Path(__file__).with_suffix('.methods')
for line in sys.stdin:
    request=json.loads(line)
    with log.open('a') as stream: stream.write(request['method']+'\\n')
    if 'id' not in request: continue
    if request['method']=='account/rateLimits/read':
        result={'rateLimits':{'primary':{'usedPercent':40,'windowDurationMins':300,'resetsAt':time.time()+3000}}}
    elif request['method']=='account/usage/read': result={'summary':{'lifetimeTokens':1234}}
    else: result={}
    print(json.dumps({'id':request['id'],'result':result}),flush=True)
''')
            executable.chmod(0o700)
            with patch.dict(os.environ, {"OPENAI_API_KEY": "synthetic-must-not-forward"}):
                result = feed.codex(str(executable))
            self.assertEqual(result["windows"][0]["usedPercent"], 40)
            self.assertEqual(result["lifetimeTokens"], 1234)
            self.assertEqual(executable.with_suffix(".methods").read_text().splitlines(), ["initialize", "initialized", "account/rateLimits/read", "account/usage/read"])


if __name__ == "__main__":
    unittest.main()
