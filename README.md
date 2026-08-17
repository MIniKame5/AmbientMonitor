# AmbientMonitor

AmbientMonitor is a native macOS utility that mixes microphone audio into wired headphones with a low-latency Core Audio path. It helps people remain aware of nearby sounds while wearing isolating earphones.

macOSのマイク音声を低遅延で有線イヤホンへ加算し、密閉型イヤホン使用中も周囲の音を聞きやすくするオープンソースアプリです。

![AmbientMonitor icon](AmbientMonitor/Brand/AmbientMonitorIcon-1024.png)

## Use / 使い方

1. Connect wired headphones or a USB audio device.
2. Launch AmbientMonitor and allow microphone access.
3. Confirm that the output is the intended headphones, not built-in speakers.
4. Select an input and press **外音 OFF** to turn monitoring on.
5. Increase the ambient level gradually from a low setting.

起動直後は必ずOFFです。選択した出力が切断された場合は自動停止し、内蔵スピーカーへフェイルオーバーしません。

## Safety

- Start at a low ambient level and raise it gradually.
- Built-in speaker monitoring is blocked to reduce feedback risk.
- Output samples are limited to ±0.8.
- Monitoring stops when the selected input or output disappears.
- This is not hearing protection, a hearing aid, or a safety-certified assistive device.

## Privacy

AmbientMonitor does not record, save, analyze, or transmit audio. It contains no network client, analytics, advertising SDK, or third-party dependency. See [PRIVACY.md](PRIVACY.md).

## Requirements

- macOS 14 or later
- Apple silicon or Intel Mac
- Wired headphones or a USB audio output recommended
- A current compatible Xcode for building from source

## Technical overview

The audio path is input AUHAL → lock-free SPSC ring buffer → output AUHAL. Audio callbacks do not allocate memory, log, access files, update UI, or take blocking locks. When input and output sample rates differ, a real-time-safe linear resampler handles the conversion. External microphone input gain is temporarily adjusted when needed and restored when monitoring stops.

The app queries each device's supported buffer range and tries 14, 16, 32, 64, then 128 frames. On the original test Mac, the built-in microphone and analog headphone output ran at 44.1 kHz and 14 frames with an estimated latency of 7.35 ms and zero xruns during a three-minute test. An external 48 kHz microphone to 44.1 kHz output ran at 16 frames with an estimated latency of 8.70 ms and zero xruns. These are estimates derived from Core Audio properties, not acoustic loopback measurements. Results vary by hardware.

## Build from source

```sh
./scripts/bootstrap.sh
./scripts/build.sh
./scripts/install.sh
./scripts/run.sh
```

Local builds are ad-hoc signed. Public binary releases should be signed with a Developer ID Application certificate and notarized:

```sh
AM_SIGNING_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build-distribution.sh
./scripts/package-dmg.sh
AM_NOTARY_PROFILE="notary-profile" ./scripts/notarize.sh dist/AmbientMonitor-1.0.0.dmg
```

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md).

## License

MIT License. Copyright © 2026 Takashi Yamamoto.
