---
theme: default
title: Delivery lab / 01
workbenchArt: layers
---

# The 7am feed

Can we publish yesterday's orders before the morning shift?

<!-- Fictional timings for a design walkthrough. Ask who uses this data. -->

---
layout: two-cols
---

# Full rebuild

- Read every order.
- Rebuild all partitions.
- Publish at 07:18.

::right::

# Daily merge

- Read changed orders.
- Replace affected days.
- Publish at 06:42.

---

# Where the minutes went

| Stage | Rebuild | Merge |
| --- | ---: | ---: |
| Read | 12 | 4 |
| Transform | 30 | 6 |
| Publish | 6 | 2 |

---
workbenchLayout: trend
---

# Runtime across five trials

| Trial | Minutes |
| --- | ---: |
| 01 | 48 |
| 02 | 34 |
| 03 | 36 |
| 04 | 19 |
| 05 | 12 |

---

# Check before publishing

```python {3-4}
def can_publish(before, after):
    return (
        before.count == after.count
        and before.total == after.total
    )
```

---
layout: center
---

# Run both jobs for a week.

Compare totals each morning before switching the feed.
