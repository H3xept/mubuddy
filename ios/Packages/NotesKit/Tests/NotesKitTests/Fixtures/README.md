`recording.m4a` is a generated four-second 440 Hz tone, mono AAC at 44.1 kHz and 64 kbit/s. It contains no microphone
recording or third-party material. It matches the app recorder's AAC/M4A format and tests a playable, non-silent clip.

Regenerate from the repository root with:

```sh
ffmpeg -f lavfi -i sine=frequency=440:sample_rate=44100:duration=4 -c:a aac -b:a 64000 -movflags +faststart ios/Packages/NotesKit/Tests/NotesKitTests/Fixtures/recording.m4a
```
