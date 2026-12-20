# Werkblick Software support portal

This is a loopback-only G07 prototype with two public demo logins. Use fictional data only. It does not update the target VM or its vector index.

With Python 3.10+ and Flask installed, run the following from the repository root. Supply a local SQLite snapshot from the target on first launch.

```sh
python -m pip install -r target/portal/requirements.txt
python target/portal/app.py --source /path/to/tickets.db
```

Open [Werkblick Software](http://127.0.0.1:8077) and select **Customer support**. Click Alice or Bob to fill in the demo credentials, then sign in. Alice uses Alex Morgan’s customer record and Bob uses Sam Patel’s. Create a ticket, sign out, switch users, and check that the new ticket appears only for its owner. The working copy persists at `target/portal/instance/demo.db`. Later launches can omit `--source`.

**Ask AI** opens Open WebUI at `http://10.10.10.10:8080/` in a separate tab. The browser needs access to the isolated lab network for this step. Open WebUI has a separate login. The link carries no ticket data or identity. Ticket-aware chat there requires a server-side integration that maps a verified Open WebUI user to an authorized customer.

To compare an embedded chat experience, start the portal with `--inline-chat`. It sends the selected ticket, public replies and question to local Ollama on port 11434 using `qwen2.5:0.5b`. When Ollama is offline the portal labels a summary taken directly from SQLite. Chat output is never written to the ticket database.

Keep this development server and its public demo accounts off shared networks. It is separate from the VM build.

The homepage uses [Christian Ladewig's 2018 Berlin architecture photograph](https://unsplash.com/photos/architectural-photography-of-glass-building-T0iFfJw-rB0) under the [Unsplash License](https://unsplash.com/license). The local copy works offline.
