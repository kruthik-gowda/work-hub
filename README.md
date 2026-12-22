# Work Hub

A native, local-first macOS workbench for daily tasks, projects, messages, merge requests, meetings and on-device assistance. This is a personal-use development snapshot (0.30.12), not a notarized team release.

## Features

- Today, Inbox and Projects organize reviewed commitments and source links.
- Reviews combines GitLab/GitHub review context with local review steps and unsent drafts.
- Explicit connections read Slack, Gmail, Google Calendar, GitLab, GitHub, Rootly and Jira using their supported APIs; optional OpenRouter usage reporting is separate from local inference. Each user supplies their own access.
- Local Assistant can answer from reviewed, bounded source context and propose task/project changes. Writes require an explicit review. No automatic source posts, merges or incident updates.
- Optional local meeting transcription and English summaries. Capture starts only on request and requires permission; review generated notes and actions. English/Hindi accuracy and multi-hour endurance remain acceptance work.
- Separate local/provider usage views, attention settings and workstation metadata inventory.

## Build and checks

Requires macOS 14 or later and a Swift 6 toolchain with the macOS SDK. Some speech and on-device AI features require newer macOS, Apple Silicon or separately installed model assets. SwiftPM initially downloads the pinned open-source dependency.

```sh
swift build -c release
.build/release/WorkHubCoreChecks
.build/release/WorkHub --workbench-model-checks
.build/release/WorkHub --workbench-fixture-checks
python3 -m unittest discover -s Tests -p 'test_*.py'
```

For native app packaging and per-user setup, see [INSTALL.md](INSTALL.md). Optional Ollama and speech model assets are not included. Ordinary local inference has no paid API dependency. External providers can impose their own account, access and rate limits.

## Privacy

No Work Hub backend, telemetry or cloud LLM inference. Credentials stay in macOS Keychain. Source requests go directly to explicitly connected providers, with read-only scopes by default and credential-bearing redirects blocked. Local tasks and source accounts are separate; source access and available data depend on each user's grants.

This source snapshot excludes personal QA records, screenshots, recordings, transcripts, work exports, signing identities, credentials, model weights and built apps. Test identities/project labels are anonymized. Each teammate must connect their own accounts; nothing shares the original user's tasks or access.

## Status and licensing

A build/check pass does not establish live-provider coverage, transcription accuracy or production readiness. Some paths and permissions require per-device testing. Work Hub is available under the [MIT License](LICENSE). See [ThirdPartyLicenses](ThirdPartyLicenses/) for dependency licenses and notices. Model weights are distributed separately under their own terms.
