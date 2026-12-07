#pragma once

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct RadioDSPFFT RadioDSPFFT;

// The immutable plan may be shared across threads. Destroy it after all calls finish.
RadioDSPFFT *radio_dsp_fft_create(uint32_t log2_size);
void radio_dsp_fft_destroy(RadioDSPFFT *fft);
// Unscaled forward FFT. Separate, writable I and Q arrays each have the plan's length.
void radio_dsp_fft_forward(const RadioDSPFFT *fft, float *i, float *q);

// Positive-stride correlation. Input has count + 32 floats, coefficients has 33,
// and output has count. Output must be disjoint from both inputs.
void radio_dsp_fir33(const float *input, const float *coefficients, float *output, size_t count);
// Same correlation with a positive tap count. Input has count + taps - 1 floats.
void radio_dsp_fir(const float *input, const float *coefficients, float *output, size_t count, size_t taps);

#ifdef __cplusplus
}
#endif
