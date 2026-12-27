# App blocking on a shared Mac

On 27 December 2026 Vishal confirmed in the PER-971 review:

> Yes, only close apps belonging to the account that started the block

The block's stored owner remains authoritative when someone switches users.
Do not target another signed-in account or a system process if ownership is
missing. This changes app termination only. Website blocking remains
system-wide. It supersedes the initial warning-only approach in 5e21fa1.

See PER-971 and the December logbook for synthetic two-account checks.
