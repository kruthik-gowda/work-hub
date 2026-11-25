# Local development setup

1. Use a Mac permitted to run local development software. Build with the macOS SDK and Swift 6 (`swift build -c release`).
2. Native packaging requires a trusted, stable code-signing identity in **your own** Keychain. Set `WORKHUB_SIGNING_IDENTITY` to that identity and run `./scripts/package-app.sh`. The script fails if no stable identity is available; it does not create or export certificates. Do not share anyone else's signing keys.
3. The output is `dist/Work Hub.app`. Quit an existing Work Hub copy normally before replacing it; packaging refuses to overwrite its running bundle. Open one copy.
4. Open Settings → Connections → Setup guide & FAQs. Connect only the services you need, using your own tokens/OAuth credentials entered into secure app fields. Never put tokens in Git, chat, issues or configuration files. Source access remains limited to granted scopes.
5. One Google setup supports Gmail and direct Google Calendar. Create your own Desktop OAuth client, enable the required APIs and follow the in-app scope/consent guidance. Existing macOS Calendar permission is a separate optional connector. Workspace policy may restrict OAuth apps.
6. GitLab uses read-only API access; Slack starts with the read-only scopes in the in-app guide. Selected private conversations, Jira validation and additional email context require explicit separate setup. A connected label does not prove every feed is available: inspect refresh coverage and errors.
7. Optional local AI uses a compatible Apple on-device model or a separately installed Ollama model. Model capabilities depend on the Mac. Install local speech models through the app only when desired. No audio capture starts automatically; obtain participant agreement and grant macOS permissions when using it.

The original developer's personal app, signed credential-helper cache, Keychain access, local model runtime and provider accounts are not part of this source snapshot. A new Mac needs its own setup and validation. This snapshot is not notarized for broad distribution; managed-device restrictions still apply. Do not disable Gatekeeper or MDM to run it.
