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

## Shorter windows during a timezone handover

PER-971 · Review requested on 27 December 2026

The approved PER-444 travel amendment preserves an existing block until
its original end or the start of local free time. The helper has one
active end. Adding a site at 14:10 for 14:00–15:00 could therefore keep
it blocked until 18:00 despite the new calendar showing 15:00.

Keep the edit open if a newly applied target would outlast its selected
window. Explain the running end before changing either record. A genuine
gap in the destination schedule still releases the block, and a restriction
that lasts through turnover can be saved. This avoids persisting a second
set of deadlines. A dismissed or closed draft is not a queued change.
See the PER-971 logbook for the controls and replay.

The same check applies when adding a site to an existing bundle or
scheduling a new window that would start during an uninterrupted
handover. A new restriction must neither end late nor be silently skipped.
The London to Paris replay on PER-971 covers both directions. See
c6eabe9 and 58ff8ef.
