# Troubleshooting

**No notifications appearing**

1. Check permissions: System Settings → Notifications → ntfy-mac → Allow Notifications
2. Check notification style: must be set to **Banners** or **Alerts** (not "None")
3. Check logs: `ntfy-mac logs`

**Sounds play but no banners visible**

1. Disable **Scheduled Summary**: System Settings → Notifications → ntfy-mac → turn off "Scheduled Summary" (Mitteilungen zusammenfassen). macOS silently queues notifications to Notification Center when this is enabled
2. Check **Focus mode**: ensure ntfy-mac is not being filtered. High-priority notifications (p4/p5) use `time-sensitive` interruption level and should break through Focus, but lower priorities may be suppressed

**"ntfy-mac stopped receiving"** — The notification names the reason. For a rejected token or a redirecting address, fix the server in Settings. For a history that cannot be opened, free disk space or check the access rights of `~/Library/Application Support/ntfy-mac`; the app tries again on its own.

**Authentication failed** — Re-run `ntfy-mac setup`.

**This topic needs a sign-in** — You are set up without an account and the server does not let anyone use that topic. Run `ntfy-mac setup` and enter a token, or drop the topic with `ntfy-mac unsubscribe <topic>`.

**No topics found** — Subscribe to at least one topic in the ntfy web UI or app first. Without an account, add it with `ntfy-mac subscribe <topic>`.

**Full health check** — Run `ntfy-mac doctor` to validate everything at once. It checks notification permissions, server connectivity, whether the app runs, and more.
