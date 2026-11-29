# ArchonAutomation

`ArchonAutomation` provides durable, local-first automation state for agents
that act later: one-shot schedules, repeating schedules, file-change triggers,
and host-emitted external events.

## Core pieces

- `AutomationJob` is a Codable job with an `actionKey`, bounded JSON payload,
  trigger, durable status, next run date, run count, and last error.
- `AutomationScheduler` evaluates due jobs, file changes, and external events;
  records bounded run outcomes; recovers persisted jobs after relaunch; and can
  pause, resume, cancel, delete, or manually process work.
- `AutomationStore` is the persistence seam. `FileAutomationStore` writes
  atomic JSON snapshots; hosts with higher volume can inject a database-backed
  store.
- `AutomationActionHandler` is the host action boundary. The package never
  executes shell commands or performs product-specific side effects itself.

## Boundary

A package cannot make arbitrary Swift code keep executing after process
termination. The honest contract is durable recovery: the host restarts the
scheduler during app launch, a background refresh task, or an app-intent entry
point; missed one-shot/repeating work is then evaluated and run once. OS
background activation, user notification, power/network policy, and sensitive
side-effect approval remain host-owned.

File-change triggers establish their first observed state as a baseline, then
fire when the file's modification state changes, including creation after an
initially missing observation or deletion. External events cover triggers the
package cannot own directly, such as a calendar event starting or a shortcut
firing.
