# WebRTC's echo canceller

The echo canceller (AEC3) from WebRTC, as packaged by the PulseAudio project in webrtc-audio-processing 2.1, and the parts of Abseil 20240722.0 it needs. `MANIFEST` lists the files. They are unmodified; don't edit them here. `meetcap/scripts/vendor-webrtc.sh` copies them from the official releases, and `--check` compares them.

Licenses, each next to the code it covers:

- WebRTC: BSD 3-clause (`webrtc-audio-processing/webrtc/LICENSE`) with a patent grant (`PATENTS`)
- Ooura FFT, in `webrtc/common_audio/third_party/ooura`: free for any use
- `webrtc/common_audio/third_party/spl_sqrt_floor`: public domain
- Abseil: Apache 2.0 (`abseil-cpp/LICENSE`)

The file list started from the one in [notarie](https://github.com/jwiderberg/notarie).
