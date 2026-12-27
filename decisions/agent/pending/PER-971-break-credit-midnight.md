# Break credits when a local date repeats

PER-971 · 27 December 2026 · Pending review

A daily allowance applies once to each local calendar date within a
commitment. Moving from New York to California on Tuesday keeps the
Tuesday balance. Crossing a zone boundary from Tuesday 00:10 to Monday
23:30 also keeps the Tuesday balance. Repeating Tuesday midnight gives
no extra credit. Wednesday starts a new allowance.

On e881f35 the same-day westbound trip awarded a second break, and the
backward date change could award two. Preserve the original refill date
in the destination calendar, including after reopening. Refill on a later
calendar date or a new commitment. The existing stored date stays an
NSDate. No additional state is needed.

See the [PER-971 logbook](../../../logbook/2026-12.md) and the travel
evidence in Linear.
