# Timezone Handling in Fence

Fence has three schedule generations with intentionally different timezone
semantics. Do not infer V3 recurring behavior from the V1/V2 compatibility
paths.

## Behavior by Schedule Generation

| Schedule | Time representation | Timezone behavior |
| --- | --- | --- |
| V1 (rollback/drain only) | Local launchd trigger plus absolute start/end validation | Retains its historical compatibility behavior until the record expires. |
| V2 root-owned week | Absolute `NSDate` segment and commitment bounds | A timezone change cannot move an already committed boundary. |
| V3 recurring commitment | Monday-based local-wall-time template plus a root-owned named timezone | `selfcontrold` evaluates the template, Protected Hours, commitment days, and break-credit days in the commitment's accepted timezone. |

V1 and V2 are bounded schedules. V3 repeats indefinitely until the user
explicitly ends the commitment after its minimum commitment date.

## V3 Recurring Timezone Authority

Every new V3 commitment records, in the root-owned commitment:

- an IANA timezone identifier, such as `Europe/London`; and
- whether the commitment follows location-derived timezone changes.

The mode is chosen before Commit and cannot be changed until the commitment is
ended. Changing Time Zone in macOS System Settings during a commitment does not
change either the stored timezone or the schedule's local-wall-time
interpretation.

The absolute system clock is assumed to remain correct. Fence protects the
timezone used to interpret the recurring week; it does not implement a second
physical clock.

## Travel Modes

### Fixed Timezone

With automatic travel off, Fence snapshots the Mac's named timezone at Commit.
That timezone remains authoritative for the life of the commitment.

If the user expects to travel, the UI tells them to plan ahead and draw the
allow windows for the destination timing before committing. Later changes to
the Mac's system timezone are ignored by the active recurring commitment.

### Follow Location

Enable automatic travel in **Traveling?** before Commit. A Wi-Fi path
monitor observes changes in connectivity without reading network names or
router identifiers. While connected and authorized, the app requests a
single approximate location on startup, wake, calendar open, entering Edit
and reconnect. Commit requests a refresh if no recent fix is available.
There is no location timer or continuous location subscription.

The app asks Apple to resolve a usable location to a named zone. It
discards cancelled lookups, stale positions and software simulations.
The helper receives the zone identifier. A successful connection alone
can never move a commitment.

On an accepted location change, the helper recomputes the current segment
in the new zone. It saves the zone and the owner's active boundary together.
An unchanged segment keeps its rules and gets the local end time. A different
segment uses the usual end and start path. A free period ends the block.
An unsuccessful write restores the previous zone and deadline.

A noon–18:00 block therefore runs from local noon until local 18:00.
Adding WhatsApp for 14:00–15:00 does not extend it to 18:00.

Timed breaks keep their absolute end. Protected Hours are evaluated in the new
timezone as soon as it is saved.

A 3.4.17 helper, which can stay installed until the next protected action,
instead refuses the change while the running block differs from the new local
schedule. Fence then retries the already accepted timezone on the existing
block-teardown event without requesting location again.

Core Location and geocoding remain app-side. Fence does not persist, log,
upload, or send coordinates across XPC. The root daemon does not request
Location Services access, and Fence does not fall back to IP geolocation.

The helper stores the last verified zone and resolution date per account.
When the current location cannot be confirmed before Commit, a starting
zone picker suggests a recent fix, the last verified zone, or the Mac's
zone. The user may change it or cancel. A manual choice applies to this
commitment only and never replaces the verified location cache.
If the detected zone changes while the user confirms, Fence checks the
choice again and keeps the selected lock duration. A location that arrives
while the helper saves is applied once the commitment exists.

The helper can run before the app resolves a location on wake. Until an
update is accepted, including while Fence is quit, the last saved timetable
applies. This can close an open app on the previous zone's schedule.

## Failure Behavior

The last timezone accepted and persisted by `selfcontrold` remains
authoritative for an active commitment. Fence keeps that timezone when any
update fails, including:

- denied or unavailable Location Services;
- an invalid or simulated location fix;
- reverse-geocoding failure;
- app-to-daemon transport failure; or
- root persistence failure.

There is no manual timezone override during an active commitment. An unavailable
location update therefore cannot silently adopt a changed system timezone or
weaken the current schedule.

The calendar and red current-time line use the commitment's clock.
If the Mac and schedule have different UTC offsets now, the notice shows
both times. An unresolved automatic schedule suggests Wi-Fi or Location
Services. Matching offsets need no warning, even with different zone names.
The clock comparison cannot detect a wrong absolute date on the computer.

## Upgrade and Rollback

At helper upgrade, an existing V3 commitment without timezone fields is pinned
once to the then-current named timezone with location following off. The
commitment timezone fields and the separate top-level trusted fallback cache
are additive, so a v7 helper continues enforcing existing root-owned
commitment timezones and preserves the unknown cache key. It cannot provide
offline fallback, and the current app gates new recurring operations on the v8
capability. App and helper must be rolled back together if v8 is removed.

V1/V2 storage and admission rules are unchanged by the V3 travel feature.

## Source of Truth

The approved product and implementation contract is
[`decisions/human/PER-444-travel-timezone-contract.md`](../decisions/human/PER-444-travel-timezone-contract.md).

*Last updated: December 2026 (PER-936 and PER-971)*
