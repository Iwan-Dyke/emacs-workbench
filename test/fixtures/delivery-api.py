"""Strict, offline Jira Cloud double for the isolated delivery frame."""

from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import re
import sys
import runpy
from urllib.parse import parse_qs, urlparse

home = Path.home()


def record(kind):
    with (home / "delivery-calls").open("a") as log:
        print(kind, file=log)


def reply(data, code=200):
    print(json.dumps(data))
    print(code, end="")
    raise SystemExit


def user(name, uid, kind="atlassian", active=True):
    return {"accountId": uid, "displayName": name, "accountType": kind, "active": active}


def comment(number, text):
    clock = datetime.fromtimestamp((home / "delivery-clock").stat().st_mtime, timezone.utc)
    created = clock - timedelta(days=22, hours=4 - number)
    return {"id": str(number), "author": {"displayName": "Jordan"},
            "created": created.isoformat(), "body": text}


def run():
    # Non-directory curl calls from the infrastructure panel remain inert.
    if "--config" not in sys.argv:
        return
    request = sys.stdin.read()
    assert sys.argv[1] == "-q" and "--proto" in sys.argv and "=https" in sys.argv
    assert not any(item in sys.argv for item in ("--location", "-L", "-X", "--request", "-k"))
    match = re.fullmatch(r'header = "Authorization: Basic [a-zA-Z0-9+/=]+"\n'
                         r'url = "https://fixture.atlassian.net(/rest/api/3/[^"\n]+)"\n', request)
    assert match
    url = urlparse(match[1])
    query = parse_qs(url.query, keep_blank_values=True, strict_parsing=True)
    if url.path == "/rest/api/3/search/jql":
        assert query["maxResults"] == ["100"]
        jql = query["jql"][0]
        fields = query["fields"][0].split(",")
        assert jql.startswith("project = WB AND ")
        results = []
        if "key in (" in jql:
            record("starts")
            if (home / "fail-starts").exists():
                reply({}, 403)
            assert fields == ["status", "statuscategorychangedate", "updated"]
            keys = re.fullmatch(r'project = WB AND key in \((WB-\d+(?:,WB-\d+)*)\) AND '
                                r'statusCategory = "In Progress"', jql)[1].split(",")
            issues = runpy.run_path(str(Path(__file__).with_name("delivery-jira.py")))["issues"]
            for issue in issues:
                if issue["key"] in keys:
                    assert issue["key"] != "WB-104"
                    assert issue["fields"]["status"]["name"] == "In Progress"
                    results.append({"key": issue["key"],
                                    "fields": {k: issue["fields"][k] for k in fields}})
            assert len(keys) == len(results)
        elif "resolved >=" in jql:
            record("history")
            assert "assignee in (" in jql and "resolutiondate" in fields
            for key, name, uid in (("WB-108", "Ivo", "two"), ("WB-109", "Dev", "four"),
                                   ("WB-103", "Jules", "six")):
                if f'"{uid}"' in jql:
                    clock = datetime.fromtimestamp((home / "delivery-clock").stat().st_mtime, timezone.utc)
                    results.append({"key": key, "fields": {
                        "assignee": user(name, uid), "issuetype": {"name": "Story"},
                        "resolutiondate": (clock - timedelta(days=1)).isoformat()}})
        else:
            record("assigned")
            assert "assignee in (" in jql and 'statusCategory = "In Progress"' in jql
            assert set(fields) == {"assignee", "issuetype", "parent", "summary",
                                   "status", "updated", "statuscategorychangedate", "subtasks"}
            issues = runpy.run_path(str(Path(__file__).with_name("delivery-jira.py")))["issues"]
            for issue in issues:
                source = issue["fields"]
                uid = (source["assignee"] or {}).get("accountId")
                if uid and f'"{uid}"' in jql and source["status"]["name"] == "In Progress":
                    results.append({"key": issue["key"],
                                    "fields": {k: source[k] for k in fields if k in source}})
        reply({"issues": results, "isLast": True})
    start = int(query["startAt"][0])
    if url.path == "/rest/api/3/user/assignable/multiProjectSearch":
        assert query["projectKeys"] == ["WB"] and query["maxResults"] == ["100"]
        record("directory")
        if (home / "fail-directory").exists():
            reply({}, 403)
        name = query["query"][0].casefold()
        people = [user("Pia", "five"), user("Alex", "seven"), user("Jordan", "nine"),
                  user("Alex", "eight"), user("App", "bot", "app"), user("Guest", "", "customer"),
                  user("Inactive", "former", active=False), user("Alex", "seven")]
        if start:
            people = [user("Taylor", "ten")] if start == 100 else []
        reply([p for p in people if p["displayName"].casefold().startswith(name)])
    elif re.fullmatch(r"/rest/api/3/issue/WB-[0-9]+/comment", url.path):
        record("comments")
        assert query["orderBy"] == ["-created"] and query["maxResults"] == ["50"]
        if (home / "fail-comments").exists():
            reply({}, 403)
        assert "/WB-107/" in url.path and start in (0, 2)
        thread = [comment(4, "The export is ready to retire."), comment(3, "The archive is complete."),
                  comment(2, "Confirm with Finance. " * 26 + "All regions have signed off."),
                  comment(1, "First inventory of consumers.")]
        reply({"comments": thread[start:start + 2], "startAt": start, "total": len(thread)})
    raise ValueError


if __name__ == "__main__":
    try:
        run()
    except Exception:
        record("unexpected")
        sys.exit(1)
