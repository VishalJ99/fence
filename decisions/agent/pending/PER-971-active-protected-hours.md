# Editing Protected Hours during a commitment

PER-971 · 27 December 2026 · Pending review

**★☆☆☆☆** “I tried to set 23:05. Fence silently used 23:00 and
interrupted the break I was taking.”

**Cause →** At 9c273a8 a single picker action could permanently commit
a rounded time or a partially edited hour. The user could not always
reach the intended minute afterwards.

**Fix →** When a commitment already protects a time range, let the
user change both fields, then Apply once or Cancel. Only exact quarter
hours and expansions can be applied. Show why Apply is unavailable,
including when an edit would shorten the protected time. The warning
explains that applying can close apps. The pickers themselves hold the
draft. Leaving the pane, ending the commitment or changing its saved
range or time zone discards the unapplied values.

Before commitment, and when configuring a disabled range, the existing
behavior remains. There is no new schedule format or helper operation.

**Validation →** See the [December logbook](../../../logbook/2026-12.md)
and the delayed, corrected and cancelled picker replays on PER-971.
