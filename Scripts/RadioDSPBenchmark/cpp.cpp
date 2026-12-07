#include "dect2/dsp/dsp_compat.h"

extern "C" __declspec(dllexport) void benchmark_fft(float* real, float* imag, int log2Size) {
    dect2::fftSplit(real, imag, log2Size, false);
}

extern "C" __declspec(dllexport) void benchmark_fir(const float* input, const float* coefficients, float* output, int count, int taps) {
    dect2::convCorr(input, coefficients, output, 1, count, taps);
}
