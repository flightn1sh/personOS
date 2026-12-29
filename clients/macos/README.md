# personOS for Mac

A menu bar client for macOS 13+ with local English speech recognition. The Linux server stays running independently. The Mac owns the mic and spoken replies. Disable any separate always-listening voice process or server playback if you want this switch to govern all voice activity.

## Set up

1. Install Xcode Command Line Tools with Swift 5.7+ and run `./build.sh` in this directory. This runs policy tests and builds an ad hoc signed app. Set `SIGN_IDENTITY` to a local signing identity for more stable permissions across rebuilds. Move `.build/personOS.app` to Applications before opening it.
2. Use a trusted HTTPS endpoint for the private personOS server, or `http://127.0.0.1:8765` for local development or a private tunnel. Configure a user-owned file outside the repositories.

   ```sh
   mkdir -p ~/.config/personOS
   touch ~/.config/personOS/mac.json
   chmod 600 ~/.config/personOS/mac.json
   ```

   Edit the file locally. Use the server's token. List each trusted network name exactly. Optionally restrict access to specific BSSIDs from your router or the Option-click Wi-Fi menu. An empty homeBSSIDs array allows name-only matching. Reopen the app after editing.

   ```json
   {
     "PERSONOS_API_URL": "https://personos.example.org",
     "PERSONOS_TOKEN": "replace-with-your-private-server-token",
     "homeSSIDs": ["your-home-network", "another-home-network"],
     "homeBSSIDs": ["aa:00:11:22:33:44"],
     "wakePhrase": "Hey personOS",
     "aliases": {"schedule": "calendar"},
     "tools": {
       "calendar": {"email": "person@example.org", "url": "https://example.org/calendar"}
     }
   }
   ```

3. Open personOS and select **Enable voice at home**. Grant location (for Wi-Fi identity), microphone, speech recognition and local network permissions if prompted. Enable **Start at login** separately. Both choices persist. Uncheck them before uninstalling. If recognition is unavailable, check that English (US) on-device dictation is installed and supported.
4. Say “Hey personOS, next” in one breath. Try “Hey personOS, daily review” or “Hey personOS, open calendar”. Verify that disconnecting Wi-Fi stops the Mac's mic indicator and cuts off playback. Reconnect and confirm that listening resumes. Test mute and sleep before relying on automation.

## Behavior

The app checks Wi-Fi events and polls every half second while awake. It requires a matching SSID and any configured access point restriction, a usable Wi-Fi path, speech and microphone permissions, user opt-in and a fresh server health check. Failed checks mute local audio and invalidate pending replies. Network names and BSSIDs can be imitated, so use trusted Wi-Fi and authenticated HTTPS. Network detection has latency. Manual mute is available from the menu.

While listening, speech recognition runs continuously on device in short sessions. Only a phrase beginning with your configured wake phrase (default “Hey personOS”) can trigger an action. Recognition can mishear speech. The optional Chrome launcher accepts only configured HTTPS destinations using tool keys or optional spoken aliases. It reads Chrome's Local State file to match a single signed-in profile by email, then launches standard Google Chrome from Applications with that profile. Missing or ambiguous profiles fail closed. This selects a browser profile, and cannot verify which account a website uses inside that profile. No browser data goes to personOS.

Other commands send text and a temporary session ID to authenticated `POST /voice`. The core answers recognized queries and saves unmatched commands as notes. No raw audio leaves this app. The dashboard receives listening, thinking and speaking states through `POST /voice/state` with a 15-second heartbeat. It may take up to 30 seconds to show idle after disconnection.

To connect an existing voice channel, route its recognized commands directly to the same bearer-authenticated endpoint with a body like `{"transcript":"next","context":{"channel":"voice","session_id":"opaque-id"},"external_id":"unique-turn-id"}`. Read `reply` in the originating client. Do not forward passwords, tokens or full conversation histories. The Mac client works independently and makes no changes to an existing voice gateway.

## Optional interval reminders

Add an `intervals` array to the local settings. Each rule has a stable unique `id`, a spoken `question`, an array of exact confirmation `phrases`, and a positive `initialDays` estimate. For example, use `[{"id":"filter","question":"Have you changed the filter?","phrases":["changed filter"],"initialDays":30}]`. Say the wake phrase followed by a configured confirmation to log today.

The client checks the latest 1,000 interval records every five minutes while listening between 9 AM and 9 PM local time. It asks once per completion per Mac. After the second distinct date it uses the median of up to five observed gaps. Silence never counts as a completion. Duplicate confirmations on the same date share one event. These events are separate from goals.

## Show a link from a local assistant

Invoke the installed app executable with `--open-link` and send one JSON line on standard input, for example `{"url":"https://example.org/calendar/123"}`. A unique exact host match selects the configured tool account. For other sites supply a tool key or a profile alias, for example `{"url":"https://example.net/page","profile":"work"}`. Add aliases to the optional `chromeProfiles` object in mac.json, mapping each name to a signed-in Chrome email. Explicit selection overrides automatic matching.

This command works with the microphone off. Only use it for links the user has asked to open. It accepts HTTPS and rejects embedded credentials. A successful exit indicates handoff to Chrome, without verifying page contents or the website login.
