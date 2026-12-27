# A website choice and its network scope

PER-971 · 27 December 2026 · Pending review

**★☆☆☆☆** “I added one site. Fence put 18 entire networks in my block.”

**Cause →** At 056b0ea the default common-subdomain setting automatically
included a hardcoded list of network ranges for Facebook. The release
deliberately added them to cover alternate servers. Today an explicit
network requires confirmation, while these additions bypassed it.

**Fix →** Keep the selected website, the existing www treatment, the
mobile alias for the base site and resolved addresses. Do not add fixed
provider-wide networks. Explicit networks still work. The trade-off is
that unlisted mirror hosts outside those addresses may remain accessible.
The behavior changes when the updated helper next generates rules.

**Validation →** See the [logbook](../../../logbook/2026-12.md) for simulated
DNS and rule selection. The test proves the scope change, not the live
availability of any other Meta service.
