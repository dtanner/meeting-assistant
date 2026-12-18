// ABOUTME: Wraps WebRTC's EchoCanceller3 in the C interface of echo_canceller.h.
// ABOUTME: Only the echo canceller runs: no gain control, noise suppression or high-pass filter.
#include "echo_canceller.h"

#include <memory>
#include <optional>

#include "api/audio/audio_processing.h"
#include "api/audio/echo_canceller3_config.h"
#include "modules/audio_processing/aec3/echo_canceller3.h"
#include "modules/audio_processing/audio_buffer.h"
#include "rtc_base/logging.h"

namespace {
constexpr int kRate = 16000;

webrtc::EchoCanceller3Config Config() {
  webrtc::EchoCanceller3Config config;
  // 128 ms of room echo instead of the default 52 ms.
  constexpr size_t kBlocks = 32;
  config.filter.refined.length_blocks = kBlocks;
  config.filter.refined_initial.length_blocks = kBlocks;
  config.filter.coarse.length_blocks = kBlocks;
  config.filter.coarse_initial.length_blocks = kBlocks;
  // Each filter searches 96 ms further for the echo; the default 5 stop near 0.5 s, which a TV or a Bluetooth speaker
  // can exceed once the lead of the call is added.
  config.delay.num_filters = 10;
  return config;
}
}  // namespace

struct echo_canceller {
  webrtc::StreamConfig stream{kRate, 1};
  webrtc::AudioBuffer played{kRate, 1, kRate, 1, kRate, 1};
  webrtc::AudioBuffer mic{kRate, 1, kRate, 1, kRate, 1};
  webrtc::EchoCanceller3 aec{Config(), std::nullopt, kRate, 1, 1};
};

echo_canceller *echo_canceller_create(void) {
  rtc::LogMessage::LogToDebug(rtc::LS_NONE);
  // No C++ exception may reach Swift.
  try {
    return new echo_canceller();
  } catch (...) {
    return nullptr;
  }
}

void echo_canceller_destroy(echo_canceller *canceller) { delete canceller; }

void echo_canceller_process(echo_canceller *canceller, const float *played, const float *mic, float *out) {
  canceller->played.CopyFrom(&played, canceller->stream);
  canceller->aec.AnalyzeRender(&canceller->played);
  canceller->mic.CopyFrom(&mic, canceller->stream);
  canceller->aec.AnalyzeCapture(&canceller->mic);
  canceller->aec.ProcessCapture(&canceller->mic, /*level_change=*/false);
  canceller->mic.CopyTo(canceller->stream, &out);
}

int echo_canceller_delay_ms(const echo_canceller *canceller) { return canceller->aec.GetMetrics().delay_ms; }
