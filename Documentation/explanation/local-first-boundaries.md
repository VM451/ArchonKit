# Local-first boundaries

| Capability | Local behavior | Optional remote behavior |
| --- | --- | --- |
| Context | Assemble and bound request fragments | None supplied by the builder |
| Memory | Store and retrieve records in SQLite | CloudKit sync when configured by the host |
| Search | Search an allowed local workspace | Web discovery and page retrieval require network access |

`SearchNetworkPolicy.localOnly` rejects network sources. Select
`networkAllowed` only after the host has authorized the request. Keep
credentials and platform permissions in the consuming app.

Memory's local store remains authoritative. Derived indexes can be rebuilt from
it after restart.
