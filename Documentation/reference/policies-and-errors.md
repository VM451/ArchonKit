# Policies and typed failures

Core defines shared permissions and capability checks. Search requests use
`SearchNetworkPolicy` to distinguish local-only requests from requests that
may access the network. Memory provides bounded extraction and retrieval
policies.

A local-only search must use a local workspace source. Handle cancellation,
permission denial, invalid input and storage or network failures explicitly.
The host owns user-facing permission prompts, credentials and entitlements.
