// SPDX-License-Identifier: AGPL-3.0-only
#ifndef ASYNCALTER_CVBS_H
#define ASYNCALTER_CVBS_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct aa_cvbs_engine aa_cvbs_engine;
enum aa_cvbs_standard { AA_CVBS_PAL = 0, AA_CVBS_NTSC = 1 };
// A worker count of 1 runs inline; 2–256 create a persistent worker pool.
// The returned opaque handle must be freed once, with no calls in flight.
aa_cvbs_engine *aa_cvbs_engine_new(uint32_t workers);
void aa_cvbs_engine_free(aa_cvbs_engine *engine);
// 0 means invalid standard or frame index; valid indices are 0..999999999.
size_t aa_cvbs_sample_count(uint32_t standard, uint64_t frame_index);
// Float counts (not bytes). RGB is packed R,G,B with no stride, 720x576 PAL
// or 720x480 NTSC, gamma-encoded values in [0,1]. Do not pass a Swift SIMD3
// buffer directly: its stride can include padding. Pointers must be aligned,
// valid for the declared length, and not overlap. Outputs are caller-owned.
// Calls use default encoder/decoder settings. Returns 0 on success or:
// -1 invalid RGB; -2 invalid CVBS; -3 invalid settings; -4 no sync;
// -5 thread-pool error; -127 unexpected internal panic.
int32_t aa_cvbs_encode(const aa_cvbs_engine *engine, uint32_t standard,
    uint64_t frame_index, const float *rgb, size_t rgb_len, float *out, size_t out_len);
int32_t aa_cvbs_decode(const aa_cvbs_engine *engine, uint32_t standard,
    uint64_t frame_index, const float *signal, size_t signal_len, float *out, size_t out_len);
#ifdef __cplusplus
}
#endif
#endif
