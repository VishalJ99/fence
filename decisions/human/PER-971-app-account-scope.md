# App blocking on a shared Mac

PER-971 · 27 December 2026

Vishal replaced the initial owner-only decision from 0289a28 with this choice.

> All Mac accounts by default, with a warning

Settings → Protection starts with “Apply app blocks to all Mac accounts”
checked. Warn before committing that blocked apps may be force-quit in
other accounts. Unchecking limits the app monitor to the originating
account. Website blocks remain Mac-wide in either case.

The recurring commitment records the choice in `blockSettings` under
`BlockAppsForAllUsers`. It stays fixed until End, including during breaks,
switches, stricter edits and relaunch. Existing shipped schedules retain
their all-account scope. Sharing a target list gives nobody else permission
to edit, end or take a break from the originating account's commitment.

Implemented in c3cb187. See the [Release toolbar and account evidence](https://linear.app/usefence/issue/PER-971/prevent-one-star-failures-in-the-shipping-fence-mac-calendar-and#comment-8f1eef45)
and [December logbook](../../logbook/2026-12.md) for the simulated two-account checks.
