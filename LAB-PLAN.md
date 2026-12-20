# G07 lab plan

The isolated Debian target runs Werkblick on port 8077 and Open WebUI on port 8080.
Students enter through WorkAdventure and use the Kali browser.

## Implemented workflows

- **Phases 5–6** provide the company site, five authenticated profiles and owner-scoped ticket views. See the [portal guide](target/portal/README.md).
- **Phase 7** commits a ticket, indexing job, browser retry key and audit entry in SQLite.
- **Phase 8** uses one systemd worker for the initial projection, live updates, retries and reconciliation. Only public ticket content is embedded.
- **Phase 9** uses a private authenticated Pipe connection and verified WebUI identities. SQLite authorizes every result. See the [assistant guide](target/rag/README.md).

- **Phase 10** runs eight isolated [defensive scenarios](evaluation/docs/SCENARIOS.md).
- **Phase 11** adds the [operator ledger and notebook](evaluation/README.md), receipts, exports and generation-based VM reset.

## Outstanding on-site acceptance

The disposable WSL tests cover real Ollama, ChromaDB and WebUI services. Follow the [test runbook](RUN-TESTS.md) to verify a fresh Packer build, resource use on 1 vCPU and 4 GB, Kali access, offline operation and reboot persistence on the actual lab. Keep the same writable guest disk across reboot checks.
