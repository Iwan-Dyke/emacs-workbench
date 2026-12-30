"""Work-profile adapter for KNOT's source-independent task contract."""


def agenda(client, root, request):
    if request.get("profile") != "work":
        return {"error": "Work Agenda requires the work profile"}
    try:
        from knot.interfaces import task_client
    except ImportError:
        return {"state": "incompatible_tasks", "error": "Work Agenda requires KNOT knot.tasks/1"}
    if getattr(task_client, "CONTRACT", None) != "knot.tasks/1":
        return {"state": "incompatible_tasks", "error": "Work Agenda requires KNOT knot.tasks/1"}
    return task_client.project(root, request if request["op"] == "agenda_update" else None)
