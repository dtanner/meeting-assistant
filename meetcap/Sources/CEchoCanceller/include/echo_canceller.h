// ABOUTME: C interface to WebRTC's echo canceller (AEC3), for Swift.
// ABOUTME: Mono 16 kHz audio in blocks of 10 ms, as floats from -1 to 1.
#ifndef ECHO_CANCELLER_H
#define ECHO_CANCELLER_H

#ifdef __cplusplus
extern "C" {
#endif

enum { ECHO_CANCELLER_BLOCK = 160 };

typedef struct echo_canceller echo_canceller;

// NULL when it cannot be created.
echo_canceller *echo_canceller_create(void);
void echo_canceller_destroy(echo_canceller *canceller);

// Removes `played`, the sound sent to the speakers, from `mic`. Each points at ECHO_CANCELLER_BLOCK samples. The echo
// may lag `played` by up to about half a second; the canceller finds the delay. `out` lags `mic` by 8 ms.
void echo_canceller_process(echo_canceller *canceller, const float *played, const float *mic, float *out);

// The delay of the echo behind `played` that the canceller is working with, in milliseconds.
int echo_canceller_delay_ms(const echo_canceller *canceller);

#ifdef __cplusplus
}
#endif
#endif
