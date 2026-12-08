# AudioStreaming

Source: https://github.com/dimitris-c/AudioStreaming
Upstream: 1.3.0, commit 4b8bae96c2e624aa64f6e0ac361ee76a3374a641
License: MIT; see LICENSE and the copyright notices in each source file.

This pinned local package adds optional `networkConfiguration` and
`streamBytesConsumed` arguments to `AudioPlayer.init`. B-Music explicitly installs
its private caching URLProtocol in every playback request, including MP4 metadata
probes and seeks. Consumption notifications bound the compressed data waiting for
the decoder, while the full-file cache continues downloading to disk.

The MP4 optimization probe can recognize an mdat box from its header without
waiting for its entire payload. This lets it fetch a trailing moov box early.
The upstream decoder and rendering algorithms are unchanged.

B-Music also disables the library's independent network retry loop via the
optional `automaticallyRetriesNetworkFailures` initializer argument. Initial
metadata-probe failures are forwarded to the player delegate, so the app's single
bounded recovery policy handles both startup and in-stream failures.

The package manifest omits upstream example/test resources. B-Music integration
checks live in the root Tests directory.
