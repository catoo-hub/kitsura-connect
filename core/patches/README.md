# Kitsura core patch

After `git submodule update --init --recursive`, run from the project root:

```sh
dart tool/apply_core_patches.dart
```

The command is idempotent and refuses a conflicting checkout. Repeat it after a
submodule reset or update. It first applies the Mihomo Alpha update, then adds
one connection hook. The opt-in fragmentation implementation stays in
`core/tls_fragment.go`. A missing TLS patch fails compilation at `DefaultConnHook`.

The submodule base is `fea29264f541cba170bb8b7dda84697aa1dbcc3b`, with the FlClash
integration APIs. `mihomo-alpha.patch` is the conflict-free merge of Mihomo Alpha
`faf5a5e0a2d72a31bac4de4f50e4f2250312fd23` into that base, generated with
`git diff HEAD --binary` after `git merge --no-commit --no-ff` in an isolated
checkout. It carries the 23 Alpha commits after their shared ancestor
`0455d0d28c4526937380505153e65a843d8612e8`. This is Alpha plus the required FlClash
integration and Kitsura hooks, not an unmodified upstream core.

`protected-connection.patch` lets the wrapper receive the original TUN creation
error and reject direct application traffic before TCP or UDP sockets open.
The routing and DNS policy remains in `core/protection.go`.
`core/protected_direct.go` closes existing direct sockets on a location change
and rejects an in-flight connection that completes after its permission expires.
The upstream patch does not enable protection by itself. Bootstrap traffic with
INNER metadata is exempt, and only an explicit Direct location permits direct
application traffic.

TLS Fragment defaults off, affects new TCP connections, and splits the first TLS
ClientHello write inside its SNI when parseable, otherwise into three parts. The
stream stays byte-for-byte unchanged. Two 1 ms pauses separate the writes. UDP,
QUIC, and a TLS handshake hidden behind a different protocol's initial write are
unaffected. TCP segmentation is best effort; a DPI that reassembles the stream
can still read the SNI. This does not disable certificate validation.
