"""Read-only jira-cli double for the delivery suite's private test home."""

import csv
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import re
import sys

home = Path.home()
now = (datetime.fromtimestamp((home / "delivery-clock").stat().st_mtime, timezone.utc)
       if (home / "delivery-clock").exists() else datetime.now(timezone.utc))


def stamp(**delta):
    return (now - timedelta(**delta)).strftime("%Y-%m-%dT%H:%M:%S.000+0000")


def comment(who, text, **delta):
    return {"author": {"displayName": who}, "created": stamp(**delta), "body": text}


def issue(key, status, title, who, description, updated, comments=(), due=None):
    fields = {
        "summary": title,
        "status": {"name": status, "statusCategory": {
            "key": {"Done": "done", "In Progress": "indeterminate"}.get(status, "new")}},
        "priority": {"name": "High" if key == "WB-102" else "Medium"},
        "assignee": {"displayName": who, "accountId": f"owner-{key}"} if who else None,
        "created": stamp(days=24),
        "updated": updated,
        "description": description,
        "comment": {"comments": comments, "total": len(comments)},
    }
    if due:
        fields["duedate"] = (now + timedelta(days=due)).date().isoformat()
    if status == "Done":
        fields["resolutiondate"] = updated
    return {"key": key, "fields": fields}


issues = [
    issue("WB-101", "In Progress", "Match daily settlement totals", "Robin",
          """Business benefit: Finance can close the books without manual checks.
Customer: Finance operations
Outcome: Reconcile daily settlements
Acceptance criteria: Totals match across both ledgers.
Next action: Verify the final sample with Finance.""", stamp(minutes=24), [
              comment("Mina", "The last three sample days now balance.", minutes=24),
              comment("Ivo", "The comparison file is ready for review.", hours=3)], 2),
    issue("WB-102", "In Progress", "Restore the overnight import", "Harper",
          """Value: Analysts get complete orders before their morning review.
Customer: Supply planning
Intended outcome: Restore overnight ingestion
Dependencies: Platform access request WB-210
Who can help: Platform access team
Next action: Confirm the grant and replay one batch.
Acceptance criteria: All regions arrive before 08:00.""", stamp(days=2), [
              comment("Dev", "The access request is with Platform. Replay is on hold.", days=2),
              comment("Noor", "The new feed is visible but the reader cannot open it.", days=3)], 4),
    issue("WB-103", "Done", "Publish the returns dataset", "Jules",
          """Value: Support can check returns without asking Engineering.
Customer: Customer support
Outcome: Launch returns reporting
Acceptance criteria: Support can see settled returns.""", stamp(days=1), [
              comment("Jules", "Support confirmed the report is live.", days=1)]),
    issue("WB-104", "In Progress", "Repair the export schedule", "Sage", None, stamp(days=16)),
    issue("WB-105", "To Do", "Add refund reasons to returns", None,
          """Value: Support can explain refund decisions.
Acceptance criteria: Each refund links to a recorded reason.""", stamp(days=1)),
    issue("WB-106", "To Do", "Validate month-end adjustments", None,
          "Acceptance criteria: Adjustments appear once.", stamp(days=16)),
    issue("WB-107", "Backlog", "Retire legacy exports", None, None, stamp(days=22)),
]
issues.extend([
    issue("WB-108", "Done", "Import settlement history", "Ivo", None, stamp(days=1)),
    issue("WB-109", "Done", "Profile the new orders feed", "Dev", None, stamp(days=1)),
    issue("WB-110", "To Do", "Check regional tax totals", None,
          "Value: Finance can verify tax totals.\nAcceptance criteria: Reports agree.",
          stamp(hours=5)),
    issue("WB-111", "To Do", "Add alerts for missing files", None,
          "Value: Analysts can see late files.\nAcceptance criteria: Fail a sample run.",
          stamp(hours=3)),
    issue("WB-112", "To Do", "Record the refund approval date", None, None, stamp(hours=2)),
])
for i, parent in zip(issues, [10, 20, 30, None, 30, 10, 10, 10, 20, 10, 20, 30]):
    f = i["fields"]
    f["issuetype"] = {"name": "Story"}
    if parent:
        f["parent"] = {"key": f"WB-{parent}"}
    if i["key"] == "WB-102":
        f["created"] = stamp(days=8)
    if i["key"] not in ("WB-102", "WB-104", "WB-106", "WB-107") and f["status"]["name"] != "Done":
        f["created"] = stamp(hours=12)
        if i["key"] == "WB-105":
            f["updated"] = stamp(hours=5)
issues[0]["fields"]["statuscategorychangedate"] = stamp(hours=7)
issues[1]["fields"]["statuscategorychangedate"] = stamp(days=5, hours=2)
if (home / "week").exists():
    for key, title, days in [
            ("WB-991", "Match ledger currencies", 0),
            ("WB-992", "Verify the opening balance", 3),
            ("WB-993", "Import the original ledger", 9)]:
        # All three were edited today. Only resolutiondate dates delivery.
        story = issue(key, "Done", title, "Ivo", None, stamp())
        story["fields"].update(parent={"key": "WB-10"}, issuetype={"name": "Story"},
                               resolutiondate=stamp(days=days))
        issues.append(story)
if (home / "parallel").exists():
    for key, title, name, age, updated in [
            ("WB-113", "Validate incoming balances", "Ivo", 1, stamp(hours=3)),
            ("WB-114", "Check regional delivery windows", "Pia", 1, stamp(hours=2)),
            ("WB-115", "Replay the missing partitions", "Dev", 1, stamp(minutes=45))]:
        story = issue(key, "In Progress", title, name, None, updated,
                      [comment(name, "Sample from the new feed checked.", hours=5)])
        story["fields"].update(parent={"key": "WB-10" if name == "Ivo" else "WB-20"},
                               issuetype={"name": "Story"},
                               statuscategorychangedate=stamp(days=age, hours=4))
        issues.append(story)
for key, summary in [(10, "Settlement accuracy"), (20, "Daily orders feed"), (30, "Returns insight")]:
    feature = issue(f"WB-{key}", "In Progress", summary, None, None, stamp(days=3))
    feature["fields"]["issuetype"] = {"name": "Feature"}
    feature["fields"]["statuscategorychangedate"] = stamp(days={10: 6, 20: 12, 30: 7}[key])
    feature["fields"]["description"] = "Outcome: " + summary
    issues.append(feature)
# An old and a new Task on different parents still share one workflow limit.
for key, parent, title, name, age in [
        ("WB-201", "WB-20", "Verify feed permissions", "Pia", timedelta(days=5)),
        ("WB-202", "WB-102", "Replay one partition", "Dev", timedelta(minutes=38)),
        ("WB-203", "WB-10", "Check sample totals", "Ivo", timedelta(minutes=24))]:
    task = issue(key, "In Progress", title, name,
                 "Value: Detect missing source data before the next run.",
                 stamp(minutes=15), [comment(name, "The sample is ready to verify.", minutes=15)])
    task["fields"]["assignee"]["accountId"] = {"Pia": "five", "Dev": "four", "Ivo": "two"}[name]
    task["fields"].update(parent={"key": parent}, issuetype={"name": "Task"},
                          created=stamp(seconds=age.total_seconds()))
    issues.append(task)
issues[1]["fields"]["issuelinks"] = [
    {"type": {"inward": "depends on"}, "inwardIssue": {
        "key": "WB-210", "fields": {"summary": "Grant read access"}}}]
child = issue("WB-211", "To Do", "Check row counts", None,
              "Compare each delivery with the source.", stamp(hours=2))
child["fields"].update(issuetype={"name": "Sub-task"}, parent={"key": "WB-102"})
issues[1]["fields"]["subtasks"] = [
    {"key": child["key"], "fields": {k: child["fields"][k] for k in ("summary", "status", "issuetype")}}]

if (home / "mixed-work").exists():
    # Reporting has one Feature and no Stories. Only the Bug is assigned
    # directly, the Spike is visible solely through an exact account ID.
    for item in issues:
        fields = item["fields"]
        if item["key"] == "WB-30":
            fields["assignee"] = {"displayName": "Jules", "accountId": "six"}
        elif item["key"] in ("WB-103", "WB-105"):
            fields["issuetype"] = {"name": "Task"}
        elif item["key"] == "WB-112":
            fields["issuetype"] = {"name": "Bug"}
            fields["summary"] = "Recover missing return reasons"
            fields["description"] = "A sample import dropped the return reason."
            fields["status"] = {"name": "In Progress", "statusCategory": {"key": "indeterminate"}}
            fields["assignee"] = {"displayName": "Jules", "accountId": "six"}
    extra = issue("WB-302", "In Progress", "Explore the new carrier feed", "Jules", None,
                  stamp(hours=1), [comment("Jules", "The sample file has arrived.", hours=1)])
    extra["fields"].update(issuetype={"name": "Spike"}, assignee={"displayName": "Jules", "accountId": "six"})
    issues.append(extra)


def record(kind):
    with (home / "delivery-calls").open("a") as log:
        print(kind, file=log)


def main(args):
    if args[:2] == ["issue", "view"] and args[3:] == ["--raw"]:
        record("detail")
        item = next(i for i in [*issues, child] if i["key"] == args[2])
        if (home / "fail-detail").exists():
            sys.exit(1)
        item["fields"]["reporter"] = {"displayName": "Morgan"}
        item["fields"]["labels"] = ["finance", "daily"]
        if args[2] == "WB-107":
            item["fields"]["comment"] = {"total": 4, "comments": [], "startAt": 0}
        if (home / "fail-comments").exists():
            item["fields"].pop("comment")
        print(json.dumps(item))
    elif args[:2] == ["issue", "list"]:
        jql = args[args.index("--jql") + 1] if "--jql" in args else ""
        if "--raw" in args:
            if "assignee =" in jql:
                record("assigned-cli")
                account = re.fullmatch(r'assignee = "([a-z0-9:_-]+)" AND statusCategory = "In Progress"', jql)
                assert account
                result = []
            elif jql.startswith('issuetype = "Task"'):
                record("tasks")
                assert "statusCategory != Done" in jql and "parent in (" in jql
                assert args[args.index("--order-by") + 1] == "created" and "--reverse" in args
                assert args[args.index("--paginate") + 1] == "0:100"
                if (home / "fail-tasks").exists():
                    sys.exit(1)
                result = [i for i in issues if i["fields"]["issuetype"]["name"] == "Task" and
                          i["fields"]["status"]["name"] != "Done"]
            elif "parent in" in jql:
                record("stories")
                assert args[args.index("--order-by") + 1] == "Rank" and "--reverse" in args
                if (home / "fail-stories").exists():
                    sys.exit(1)
                keys = re.search(r"parent in \(([^)]+)\)", jql).group(1).split(",")
                assert "issuetype" not in jql.lower()
                result = [i for i in issues if i["key"] in keys or
                          i["fields"].get("parent", {}).get("key") in keys]
            else:
                record("batch")
                keys = re.fullmatch(r"key in \((WB-\d+(?:,WB-\d+)*)\)", jql).group(1).split(",")
                result = [i for i in issues if i["key"] in keys]
            for item in result:
                # jira-cli search serializes a reduced set of fields.
                fields = item["fields"]
                fields["issueType"] = fields.pop("issuetype")
                fields.pop("statuscategorychangedate", None)
                fields.pop("duedate", None)
                fields.pop("resolutiondate", None)
                fields["status"].pop("statusCategory")
                if fields["assignee"]:
                    fields["assignee"].pop("accountId")
                else:
                    fields["assignee"] = {"displayName": ""}
                for name, alias in (("subtasks", "Subtasks"), ("issuelinks", "issueLinks")):
                    if name in fields:
                        fields[alias] = fields.pop(name)
                if (home / "fail-comments").exists():
                    fields["comment"] = {"comments": None, "total": 0}
            print(json.dumps(result))
        else:
            record("queue")
            if 'statusCategory = "To Do"' in jql:
                if (home / "fail-next").exists():
                    sys.exit(1)
                assert args[args.index("--order-by") + 1] == "Rank" and "--reverse" in args
                rows = [i for i in issues if i["fields"]["status"]["name"] == "To Do"]
            elif "due >=" in jql:
                rows = [i for i in issues if "duedate" in i["fields"]]
            elif "resolved >=" in jql:
                rows = [i for i in issues if "resolutiondate" in i["fields"]]
                if 'startOfDay("-1d")' in jql:
                    rows = [i for i in rows if i["fields"]["resolutiondate"][:10] == stamp(days=1)[:10]]
                elif "startOfDay()" in jql:
                    rows = [i for i in rows if i["fields"]["resolutiondate"][:10] == stamp()[:10]]
                elif "resolved >= -7d" in jql:
                    rows = [i for i in rows if i["fields"]["resolutiondate"] >= stamp(days=7)]
            else:
                status = (args[args.index("-s") + 1] if "-s" in args
                          else re.search(r'status = "([^"]+)"', jql).group(1))
                rows = [i for i in issues if i["fields"]["status"]["name"] == status]
                if "-a" in args:
                    rows = rows[:1]
            columns = args[args.index("--columns") + 1].lower().split(",")
            writer = csv.writer(sys.stdout)
            for item in rows:
                f = item["fields"]
                row = {**f, "key": item["key"], "type": f["issuetype"]["name"], "status": f["status"]["name"],
                       "assignee": (f["assignee"] or {}).get("displayName", ""),
                       "updated": f["updated"][:19].replace("T", " ")}
                writer.writerow([row[c] for c in columns])
    else:
        record("unexpected")
        sys.exit(2)


if __name__ == "__main__":
    main(sys.argv[1:])
