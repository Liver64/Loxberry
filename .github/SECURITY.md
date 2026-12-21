# Security Policy

LoxBerry often runs inside home networks and controls parts of a house.
We take security reports seriously and thank everybody who helps.

## Supported versions

Security fixes are made for the **current LoxBerry 4 release** and shipped
through LoxBerry Update (first as pre-release, then as release).

| Version | Security fixes |
|---|---|
| 4.0.x | ✅ |
| 3.x and older | ❌ — please update to LoxBerry 4 |

## Reporting a vulnerability

**Please do not open a public issue or discussion for a security problem.**

Report it privately on GitHub instead:
**[Report a vulnerability](https://github.com/LoxBerry-Project/Loxberry/security/advisories/new)**
(tab *Security* → *Report a vulnerability*).

Helpful to include:

- the affected LoxBerry version (*System → LoxBerry Update*),
- what an attacker can do and what they need for it (network access, login, SecurePIN, …),
- the steps to reproduce, and a proof of concept if you have one.

## What happens next

LoxBerry is maintained by volunteers in their free time, so we cannot
promise fixed response times. We try to:

- confirm your report within two weeks,
- keep you informed while we work on a fix,
- release the fix as part of a LoxBerry update and publish a security
  advisory, crediting you if you wish.

Please give us the chance to ship a fix before you publish details.

## Out of scope

- **Plugins** are separate projects with their own authors. Please report
  problems in a plugin to its author (see the plugin's repository). If the
  author does not react, you can tell us.
- **Third-party software** bundled with LoxBerry (for example Linfo, the file
  manager or JavaScript libraries): please report it to that project too, and
  let us know so we can update our copy.
- The **Loxone Miniserver** and other devices LoxBerry talks to.
