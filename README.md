# p2p_crdt_sync

Offline-first data synchronization for Flutter apps, directly between nearby mobile devices: no server, no internet connection, no shared network. Changes are merged with CRDTs, and each device keeps only a small, bounded history of recent changes.

> **Status:** work in progress. The CRDT core is in place, while the sync engine, storage and the Bluetooth Low Energy transport are still being built. The library is not usable yet and its API will change.

## Packages

| Path | Description |
|---|---|
| [`packages/p2p_crdt_sync`](packages/p2p_crdt_sync) | Core library in pure Dart. |
| [`packages/p2p_crdt_sync_ble`](packages/p2p_crdt_sync_ble) | Bluetooth Low Energy transport (Flutter). |
| [`apps/demo`](apps/demo) | Demo app: a shared list synchronized between nearby phones. |

## License

MIT, see [LICENSE](LICENSE).
