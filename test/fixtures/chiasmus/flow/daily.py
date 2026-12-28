"""Small, deterministic cross-file example. No I/O."""

from reporting import prepare_report


def run_daily_report():
    return prepare_report([("North", 3), ("NORTH", 2), ("South", 4)])


if __name__ == "__main__":
    assert run_daily_report() == {"north": 5, "south": 4}
