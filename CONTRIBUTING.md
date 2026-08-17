# Contributing

Contributions are welcome. Please keep the audio callback real-time safe: no allocation, logging, file access, UI work, or blocking locks inside an audio callback.

## Build

```sh
./scripts/bootstrap.sh
./scripts/build.sh
```

The project uses Apple frameworks only and requires macOS 14 or later with a current Xcode installation.

Before opening a pull request, run a Release build and describe the input/output devices used for audio testing. Do not claim measured latency unless it was measured acoustically; values calculated from Core Audio properties must be labeled estimated latency.
