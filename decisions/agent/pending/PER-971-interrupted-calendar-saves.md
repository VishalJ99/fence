# Recover interrupted calendar saves from the helper

PER-971 · 27 December 2026 · Pending review

The helper can finish storing a calendar edit or a bundle addition before
the Mac app receives the reply. Quit Fence in that interval left an invisible
restriction after relaunch and could make every subsequent Save fail.

On runtime refresh, use the helper's existing owner-scoped protected profiles
to restore missing entries and reconcile changed days in existing bundles.
The profile gives Monday-based blocked minutes. For an Allow bundle the
calendar windows are the complement. Preserve the user's layout on any day
whose effective minutes already match. For a mismatched day only, recover
contiguous ranges because the helper does not store interior divisions.
Leave unrelated drafts, the commitment deadline, credits and the root
record alone. Recovery adds no saved keys.

During a pending Save, Keep Saving lets the app finish. Quit Anyway
can abandon a request before submission. It cannot withdraw a request
that the helper already received. See 00efdd0 and 9fa7f06.

The logbook and Linear replay cover interrupted Block and Allow changes,
the Sunday boundary, a full day and an interrupted site addition.

## Partial active additions

When an authorized calendar or bundle Save has already persisted and
verified the active list, a failed physical rule no longer hides the other
additions from the editor. The helper also stores the approved recurring
change and reports partial application. An unavailable intranet site can
therefore remain in the locked list, ready for a later occurrence. The user
sees the items they chose and a warning that some may not yet be blocked.

This applies only to the existing physical_apply result with both
settings_persisted and active_verified true. Storage failures, authorization
failures and weaker changes remain failures. No new fields are stored.
See 263858a.

## Resolved travel question

The draft-only response to a travel conflict in c6eabe9 and 58ff8ef
is superseded by the [27 December user decision](../../human/PER-444-travel-timezone-contract.md).
Only interrupted saves and durable partial additions remain pending.
