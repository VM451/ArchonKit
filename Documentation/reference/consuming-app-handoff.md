# Consuming-app checks

Package tests cannot establish that a signed app has the required permissions
or entitlements. In the consuming app, verify the flows it actually uses.

- Confirm local memory persists across app restarts and remains scoped to the
  intended user.
- Verify local-only search stays within the authorized workspace. Confirm web
  requests require the host's permission.
- Check CloudKit sync and Spotlight only when enabled and configured.
- Exercise cancellation, denial and error states on each supported platform.
