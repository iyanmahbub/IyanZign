# Security Policy

IyanZign treats the integrity of its source, build pipeline, and shipped
binaries as a first-class product requirement. This document explains what is
supported, how to report a vulnerability, and how reports are handled.

## Supported Versions

| Version                       | Supported          |
| ----------------------------- | ------------------ |
| Latest tagged release         | :white_check_mark: |
| `main` branch                 | :white_check_mark: |
| Earlier tagged releases       | :x:                |

Only the most recent tagged release and the `main` branch receive security
fixes. Users running older builds are expected to update before reporting.

## Reporting a Vulnerability

Please report vulnerabilities privately so that a fix can be shipped before
details become public.

1. **Preferred:** open a private report through the repository's
   *Security* tab using the built-in vulnerability reporting form.
2. **Alternative:** write to
   `118460787+iyanmahbub@users.noreply.github.com` with the subject line
   `IyanZign security report`.

Do not open a public issue, pull request, or discussion for a suspected
vulnerability.

Include, where possible: the affected version or commit, the platform and OS
version, reproduction steps, the observed impact, and any proof of concept.
Reports are accepted in English.

### Response Targets

| Stage                              | Target                          |
| ---------------------------------- | ------------------------------- |
| Acknowledgement                    | 3 business days                 |
| Initial assessment                 | 10 business days                |
| Fix for critical or high severity  | 30 days or next release         |
| Fix for lower severities           | Next scheduled release          |

Findings are handled under coordinated disclosure. Reporters receive credit in
the release notes unless they ask to remain anonymous.

## Scope

**In scope**

- The IyanZign application binaries and their data handling (App Group
  `group.com.iyanzign.app`, URL scheme `iyanzign://`).
- The build and release pipelines under `.github/workflows/`, including any
  path that could expose signing material or elevate privileges from an
  untrusted pull request.
- The validation and feed scripts under `Scripts/`.
- The documentation site published from `Docs/`.

**Out of scope**

- Vulnerabilities in third-party services or in the hosting platform itself.
- Issues requiring physical access to an unlocked device.
- Self-inflicted misconfiguration, such as committing a private signing key to
  a public fork.

## Hardening Commitments

- Every workflow job declares the minimum `GITHUB_TOKEN` permissions it needs.
- Workflows that run with write privileges never check out or execute code from
  a pull request branch.
- Only first-party actions are used; no third-party actions run with secrets.
- Signing material is stored exclusively as encrypted repository secrets and
  is never printed, logged, or written into artifacts.
- Every published package is validated by `Scripts/validate_ipa.py` and
  accompanied by a `SHA256SUMS` file; the release-verify pipeline repeats the
  validation independently before a release is considered final.
- Dependencies are refreshed by an automated workflow and reviewed like any
  other change.
