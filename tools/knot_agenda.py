"""Work-profile adapter for KNOT's source-independent task contract."""

import os


def _sync_client():
    try:
        from knot.interfaces import sync_client
    except ImportError:
        return None
    if getattr(sync_client, "CONTRACT", None) == "knot.sync/1" and all(
        callable(getattr(sync_client, method, None)) for method in ("preview", "pull", "push")
    ):
        return sync_client


def _sync(api, root, request):
    """One private worker. Never accept a Git path, URL or command from the UI."""
    if not api:
        return {"state": "sync_unsupported"}
    # Neither the calling editor's repository nor a terminal prompt belongs
    # in this worker. Git still uses the owner's normal noninteractive setup.
    for name in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR",
                 "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES",
                 "GIT_CONFIG_PARAMETERS", "GIT_CONFIG_COUNT", "GIT_ASKPASS", "SSH_ASKPASS"):
        os.environ.pop(name, None)
    os.environ.update(GIT_TERMINAL_PROMPT="0", GCM_INTERACTIVE="never",
                      SSH_ASKPASS_REQUIRE="never", GIT_NO_LAZY_FETCH="1")
    operation = request.get("sync")
    if operation == "preview":
        return api.preview(root)
    if operation == "pull":
        return api.pull(root)
    if operation == "push" and isinstance(request.get("token"), str):
        return api.push(root, request["token"])
    return {"state": "sync_failed"}


def agenda(client, root, request):
    if request.get("profile") != "work":
        return {"error": "Work Agenda requires the work profile"}
    try:
        from knot.interfaces import task_client
    except ImportError:
        return {"state": "incompatible_tasks", "error": "Work Agenda requires KNOT knot.tasks/1"}
    if getattr(task_client, "CONTRACT", None) != "knot.tasks/1":
        return {"state": "incompatible_tasks", "error": "Work Agenda requires KNOT knot.tasks/1"}
    sync = _sync_client()
    if request["op"] == "agenda_sync":
        return _sync(sync, root, request)
    update = request if request["op"] == "agenda_update" else None
    limit = getattr(task_client, "COMPLETION_NOTE_LIMIT", None)
    notes = type(limit) is int and 0 < limit <= 500
    if update and "completion_note" in update and not notes:
        # Older clients silently ignore extra fields and would still tick the task.
        return {"state": "incompatible_tasks"}
    result = task_client.project(root, update)
    if result.get("state") == "agenda" and sync:
        result["sync_available"] = True
    if result.get("state") == "agenda" and notes:
        if update and "completion_note" in update and not any(
            row["id"] == update["id"] and row["status"] == "done"
            and row.get("completion_note") == update["completion_note"] for row in result["items"]
        ):
            return {"state": "unconfirmed"}
        result["note_limit"] = limit
    return result
