# Persistence and recovery

| State | Owner | Recovery |
| --- | --- | --- |
| Durable memory and documents | Memory's local store | Reopen the database and rebuild derived indexes |
| Search sessions and cache | Search's database | Reopen the configured store |
| Request context | `ContextSnapshot` | Reassemble for the next request |

Memory's vector indexes hold derived data. Keep records, history and lifecycle
state in the authoritative store. A stale research import must not replace a
newer snapshot. CloudKit sync requires explicit host configuration.
