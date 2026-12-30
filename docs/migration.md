# Migrating an existing codex-lb profile

## Optional preview for existing profiles

```bash
open -n build/CodexLBMenu.app --args --preview
```

**DEV** runs a temporary engine on port 12455. It reads existing account details, quota windows and the latest successful request's account ID in read-only mode. Sign-in is disabled in preview. Quit preview before running the tests again.

## Switch engines

> [!WARNING]
> The app owns the local proxy. Quitting the app stops it. If your current Codex conversation uses port 2455, switching engines can interrupt it. Keep a separate Terminal open for recovery.

1. Back up the profile, including a consistent SQLite snapshot and its encryption key. Keep your previous service configuration.
2. Quit DEV. Verify locally that the bundled engine can decrypt the existing account records.

   ```bash
   engine=build/CodexLBMenu.app/Contents/Resources/Engine
   "$engine/bin/python3.13" -IB "$engine/menu_engine.py" --check-profile
   ```

3. Wait for active requests to finish. Stop the previous service and disable its automatic restart. Only one engine should own the profile.
4. Copy **CodexLBMenu.app** from `build/` into Applications and open it. Unlock local management if prompted. In **Settings → Accounts**, choose a main account and save the limits. An existing saved main account is reused automatically.
5. Check `curl -fsS http://127.0.0.1:2455/health`, confirm the accounts and send a real request through Codex. Enable **Launch at login** if this is your everyday proxy.

The client endpoint remains `http://127.0.0.1:2455/backend-api/codex`. To switch back, quit the app, confirm that port 2455 is free, then restart your previous service. Keep the current database to preserve refreshed tokens.
