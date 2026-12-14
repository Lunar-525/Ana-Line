#pragma once

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define RADIO_DAW_SHM_NAME "/analine_radio_daw_v2"
#define RADIO_DAW_MAGIC 0x414C4457u /* 'ALDW' */
#define RADIO_DAW_VERSION 2u

#define RADIO_DAW_MAX_TX 16
#define RADIO_DAW_MAX_RX 4
#define RADIO_DAW_RING_CAPACITY 16384 /* power of two, ~341 ms @ 48 kHz */
#define RADIO_DAW_RING_MASK (RADIO_DAW_RING_CAPACITY - 1)
#define RADIO_DAW_SAMPLE_RATE 48000
#define RADIO_DAW_BLOCK_SIZE 256      /* Low-latency DAW real-time block (5.33 ms @ 48 kHz) */
#define RADIO_DAW_TARGET_LATENCY 512  /* Target real-time RX buffer latency (10.67 ms @ 48 kHz) */
#define RADIO_DAW_MAX_LATENCY 1024    /* Hard ceiling before catch-up trim (21.33 ms @ 48 kHz) */

/* Timeout before a plugin or host heartbeat is considered stale (1.5 s). */
#define RADIO_DAW_HEARTBEAT_TIMEOUT_NS 1500000000LL

/* Transport mode for future Offline Bounce (lock-step) support. */
enum RadioDAWTransportMode {
    RADIO_DAW_TRANSPORT_REALTIME = 0,
    RADIO_DAW_TRANSPORT_OFFLINE_BOUNCE = 1
};

/* ---------- Dirty-bit indices for TX automation (0..63 in Lo, 64..127 in Hi) ---------- */
enum RadioDAWTXParamBit {
    RADIO_DAW_TX_BIT_ENABLED = 0,
    RADIO_DAW_TX_BIT_MODE = 1,
    RADIO_DAW_TX_BIT_CARRIER_COARSE_MHZ = 2,
    RADIO_DAW_TX_BIT_CARRIER_FINE_KHZ = 3,
    RADIO_DAW_TX_BIT_POWER_DBM = 4,
    RADIO_DAW_TX_BIT_POS_X_KM = 5,
    RADIO_DAW_TX_BIT_POS_Y_KM = 6,
    RADIO_DAW_TX_BIT_HEIGHT_M = 7,
    RADIO_DAW_TX_BIT_TONE_HZ = 8,
    RADIO_DAW_TX_BIT_CW_WPM = 9,

    /* Antenna (10..21) */
    RADIO_DAW_TX_BIT_ANT_TYPE = 10,
    RADIO_DAW_TX_BIT_ANT_PATTERN = 11,
    RADIO_DAW_TX_BIT_ANT_POLARIZATION = 12,
    RADIO_DAW_TX_BIT_ANT_AZIMUTH = 13,
    RADIO_DAW_TX_BIT_ANT_ELEVATION = 14,
    RADIO_DAW_TX_BIT_ANT_POL_ANGLE = 15,
    RADIO_DAW_TX_BIT_ANT_PEAK_GAIN = 16,
    RADIO_DAW_TX_BIT_ANT_H_BEAMWIDTH = 17,
    RADIO_DAW_TX_BIT_ANT_V_BEAMWIDTH = 18,
    RADIO_DAW_TX_BIT_ANT_OFF_AXIS_LIMIT = 19,
    RADIO_DAW_TX_BIT_ANT_FEED_LOSS = 20,
    RADIO_DAW_TX_BIT_ANT_OOB_REJECTION = 21,

    /* Per-mode modulation parameters (22..63) */
    RADIO_DAW_TX_BIT_AM_AUDIO_BW = 22,
    RADIO_DAW_TX_BIT_AM_MOD_INDEX = 23,
    RADIO_DAW_TX_BIT_DSBSC_AUDIO_BW = 24,
    RADIO_DAW_TX_BIT_VSB_AUDIO_BW = 25,
    RADIO_DAW_TX_BIT_VSB_VESTIGE_BW = 26,
    RADIO_DAW_TX_BIT_VSB_CARRIER_LEVEL = 27,
    RADIO_DAW_TX_BIT_FM_DEVIATION = 28,
    RADIO_DAW_TX_BIT_FM_AUDIO_BW = 29,
    RADIO_DAW_TX_BIT_FM_EMPHASIS_US = 30,
    RADIO_DAW_TX_BIT_NBFM_DEVIATION = 31,
    RADIO_DAW_TX_BIT_NBFM_AUDIO_BW = 32,
    RADIO_DAW_TX_BIT_NBFM_EMPHASIS_US = 33,
    RADIO_DAW_TX_BIT_WFM_DEVIATION = 34,
    RADIO_DAW_TX_BIT_WFM_AUDIO_BW = 35,
    RADIO_DAW_TX_BIT_WFM_EMPHASIS_US = 36,
    RADIO_DAW_TX_BIT_WFM_STEREO = 37,
    RADIO_DAW_TX_BIT_WFM_RDS = 38,
    RADIO_DAW_TX_BIT_SSB_AUDIO_BW = 39,
    RADIO_DAW_TX_BIT_PM_AUDIO_BW = 40,
    RADIO_DAW_TX_BIT_PM_PHASE_DEV = 41,
    RADIO_DAW_TX_BIT_PWM_PULSE_RATE = 42,
    RADIO_DAW_TX_BIT_PWM_MOD_DEPTH = 43,
    RADIO_DAW_TX_BIT_PWM_AUDIO_BW = 44,
    RADIO_DAW_TX_BIT_PPM_PULSE_RATE = 45,
    RADIO_DAW_TX_BIT_PPM_POS_DEPTH = 46,
    RADIO_DAW_TX_BIT_PPM_PULSE_WIDTH = 47,
    RADIO_DAW_TX_BIT_PPM_AUDIO_BW = 48,
    RADIO_DAW_TX_BIT_CW_PITCH = 49,
    RADIO_DAW_TX_BIT_CW_RISE_MS = 50,
    RADIO_DAW_TX_BIT_RTTY_BAUD = 51,
    RADIO_DAW_TX_BIT_RTTY_SHIFT = 52,
    RADIO_DAW_TX_BIT_RTTY_POLARITY = 53,
    RADIO_DAW_TX_BIT_RTTY_STOP_BITS = 54,
    RADIO_DAW_TX_BIT_RTTY_PITCH = 55,
    RADIO_DAW_TX_BIT_PSK_PITCH = 56,
    RADIO_DAW_TX_BIT_APRS_DEVIATION = 57,
    RADIO_DAW_TX_BIT_APRS_REPEAT = 58,
    RADIO_DAW_TX_BIT_POCSAG_BAUD = 59,
    RADIO_DAW_TX_BIT_POCSAG_DEVIATION = 60,
    RADIO_DAW_TX_BIT_POCSAG_POLARITY = 61,
    RADIO_DAW_TX_BIT_POCSAG_REPEAT = 62,
    RADIO_DAW_TX_BIT_C4FM_SYMBOL_RATE = 63,

    /* Hi mask (64..73) */
    RADIO_DAW_TX_BIT_C4FM_PEAK_DEV = 64,
    RADIO_DAW_TX_BIT_C4FM_REPEAT = 65,
    RADIO_DAW_TX_BIT_LORA_SF = 66,
    RADIO_DAW_TX_BIT_LORA_BW = 67,
    RADIO_DAW_TX_BIT_LORA_REPEAT = 68,
    RADIO_DAW_TX_BIT_SSTV_MODE = 69,
    RADIO_DAW_TX_BIT_SSTV_DEVIATION = 70,
    RADIO_DAW_TX_BIT_SSTV_PATTERN = 71,
    RADIO_DAW_TX_BIT_FT8_SPEED = 72,
    RADIO_DAW_TX_BIT_FT8_PITCH = 73,
    RADIO_DAW_TX_BIT_FT8_REPEAT = 74
};

/* ---------- Dirty-bit indices for RX automation (0..63 in Lo, 64..127 in Hi) ---------- */
enum RadioDAWRXParamBit {
    RADIO_DAW_RX_BIT_ENABLED = 0,
    RADIO_DAW_RX_BIT_MODE = 1,
    RADIO_DAW_RX_BIT_TUNING_COARSE_MHZ = 2,
    RADIO_DAW_RX_BIT_TUNING_FINE_KHZ = 3,
    RADIO_DAW_RX_BIT_GAIN_DB = 4,
    RADIO_DAW_RX_BIT_NOISE_FIGURE_DB = 5,
    RADIO_DAW_RX_BIT_POS_X_KM = 6,
    RADIO_DAW_RX_BIT_POS_Y_KM = 7,
    RADIO_DAW_RX_BIT_HEIGHT_M = 8,
    RADIO_DAW_RX_BIT_OVERLOAD = 9,

    /* Antenna (10..21) */
    RADIO_DAW_RX_BIT_ANT_TYPE = 10,
    RADIO_DAW_RX_BIT_ANT_PATTERN = 11,
    RADIO_DAW_RX_BIT_ANT_POLARIZATION = 12,
    RADIO_DAW_RX_BIT_ANT_AZIMUTH = 13,
    RADIO_DAW_RX_BIT_ANT_ELEVATION = 14,
    RADIO_DAW_RX_BIT_ANT_POL_ANGLE = 15,
    RADIO_DAW_RX_BIT_ANT_PEAK_GAIN = 16,
    RADIO_DAW_RX_BIT_ANT_H_BEAMWIDTH = 17,
    RADIO_DAW_RX_BIT_ANT_V_BEAMWIDTH = 18,
    RADIO_DAW_RX_BIT_ANT_OFF_AXIS_LIMIT = 19,
    RADIO_DAW_RX_BIT_ANT_FEED_LOSS = 20,
    RADIO_DAW_RX_BIT_ANT_OOB_REJECTION = 21,

    /* Per-mode demodulation parameters (22..63) */
    RADIO_DAW_RX_BIT_AM_AUDIO_BW = 22,
    RADIO_DAW_RX_BIT_AM_MOD_INDEX = 23,
    RADIO_DAW_RX_BIT_AM_AGC_ENABLED = 24,
    RADIO_DAW_RX_BIT_AM_AGC_ATTACK_MS = 25,
    RADIO_DAW_RX_BIT_AM_AGC_RELEASE_MS = 26,
    RADIO_DAW_RX_BIT_AM_AGC_MAX_GAIN = 27,
    RADIO_DAW_RX_BIT_DSBSC_AUDIO_BW = 28,
    RADIO_DAW_RX_BIT_DSBSC_COSTAS = 29,
    RADIO_DAW_RX_BIT_DSBSC_LOOP_BW = 30,
    RADIO_DAW_RX_BIT_DSBSC_MANUAL_PHASE = 31,
    RADIO_DAW_RX_BIT_VSB_AUDIO_BW = 32,
    RADIO_DAW_RX_BIT_VSB_VESTIGE_BW = 33,
    RADIO_DAW_RX_BIT_VSB_CARRIER_LEVEL = 34,
    RADIO_DAW_RX_BIT_FM_DEVIATION = 35,
    RADIO_DAW_RX_BIT_FM_AUDIO_BW = 36,
    RADIO_DAW_RX_BIT_FM_EMPHASIS_US = 37,
    RADIO_DAW_RX_BIT_NBFM_DEVIATION = 38,
    RADIO_DAW_RX_BIT_NBFM_AUDIO_BW = 39,
    RADIO_DAW_RX_BIT_NBFM_EMPHASIS_US = 40,
    RADIO_DAW_RX_BIT_NBFM_SQUELCH_DB = 41,
    RADIO_DAW_RX_BIT_WFM_DEVIATION = 42,
    RADIO_DAW_RX_BIT_WFM_AUDIO_BW = 43,
    RADIO_DAW_RX_BIT_WFM_EMPHASIS_US = 44,
    RADIO_DAW_RX_BIT_WFM_STEREO = 45,
    RADIO_DAW_RX_BIT_WFM_RDS = 46,
    RADIO_DAW_RX_BIT_SSB_AUDIO_BW = 47,
    RADIO_DAW_RX_BIT_PM_AUDIO_BW = 48,
    RADIO_DAW_RX_BIT_PM_PHASE_DEV = 49,
    RADIO_DAW_RX_BIT_PWM_PULSE_RATE = 50,
    RADIO_DAW_RX_BIT_PWM_MOD_DEPTH = 51,
    RADIO_DAW_RX_BIT_PWM_AUDIO_BW = 52,
    RADIO_DAW_RX_BIT_PPM_PULSE_RATE = 53,
    RADIO_DAW_RX_BIT_PPM_POS_DEPTH = 54,
    RADIO_DAW_RX_BIT_PPM_PULSE_WIDTH = 55,
    RADIO_DAW_RX_BIT_PPM_AUDIO_BW = 56,
    RADIO_DAW_RX_BIT_CW_PITCH = 57,
    RADIO_DAW_RX_BIT_CW_RECEIVE_BW = 58,
    RADIO_DAW_RX_BIT_RTTY_BAUD = 59,
    RADIO_DAW_RX_BIT_RTTY_SHIFT = 60,
    RADIO_DAW_RX_BIT_RTTY_POLARITY = 61,
    RADIO_DAW_RX_BIT_RTTY_PITCH = 62,
    RADIO_DAW_RX_BIT_PSK_PITCH = 63,

    /* Hi mask (64..72) */
    RADIO_DAW_RX_BIT_FT8_SPEED = 64,
    RADIO_DAW_RX_BIT_FT8_PITCH = 65,
    RADIO_DAW_RX_BIT_LORA_SF = 66,
    RADIO_DAW_RX_BIT_LORA_BW = 67,
    RADIO_DAW_RX_BIT_C4FM_SYMBOL_RATE = 68,
    RADIO_DAW_RX_BIT_C4FM_PEAK_DEV = 69,
    RADIO_DAW_RX_BIT_POCSAG_BAUD = 70,
    RADIO_DAW_RX_BIT_POCSAG_POLARITY = 71,
    RADIO_DAW_RX_BIT_SSTV_MODE = 72,
    RADIO_DAW_RX_BIT_TUNING_OFFSET_HZ = 73
};

typedef struct RadioDAWAntennaParams {
    int32_t type;                /* RadioAntennaType index */
    int32_t pattern;             /* RadioAntennaPattern index */
    int32_t polarization;        /* RadioAntennaPolarization index */
    float azimuthDeg;            /* 0..360 */
    float elevationDeg;          /* -90..90 */
    float polarizationAngleDeg;  /* 0..180 */
    float peakGainDBi;           /* -30..50 */
    float hBeamwidthDeg;         /* 1..180 */
    float vBeamwidthDeg;         /* 1..180 */
    float offAxisLimitDB;        /* 0..80 */
    float feedLossDB;            /* 0..80 */
    float oobRejectionDB;        /* 0..80 */
} RadioDAWAntennaParams;

typedef struct RadioDAWTXParams {
    int32_t enabled;
    int32_t mode;                /* RadioSceneMode.allCases index */
    double carrierCoarseMHz;     /* 1.8..3000.0 */
    double carrierFineKHz;       /* -384.0..+384.0 */
    float powerDBm;              /* 0..70 */
    float posXKm;                /* -10..10 */
    float posYKm;                /* -10..10 */
    float heightM;               /* 2..300 */
    float toneHz;                /* 100..4000 */
    float cwWpm;                 /* 5..60 */

    RadioDAWAntennaParams antenna;

    /* Per-mode parameters */
    float amAudioBwHz;
    float amModIndex;
    float dsbscAudioBwHz;
    float vsbAudioBwHz;
    float vsbVestigeBwHz;
    float vsbCarrierLevel;
    float fmDeviationHz;
    float fmAudioBwHz;
    float fmEmphasisUs;
    float nbfmDeviationHz;
    float nbfmAudioBwHz;
    float nbfmEmphasisUs;
    float wfmDeviationHz;
    float wfmAudioBwHz;
    float wfmEmphasisUs;
    int32_t wfmStereoEnabled;
    int32_t wfmRdsEnabled;
    float ssbAudioBwHz;
    float pmAudioBwHz;
    float pmPhaseDevRad;
    float pwmPulseRateHz;
    float pwmModDepth;
    float pwmAudioBwHz;
    float ppmPulseRateHz;
    float ppmPosDepth;
    float ppmPulseWidthFrac;
    float ppmAudioBwHz;
    float cwPitchHz;
    float cwRiseMs;
    float rttyBaudRate;
    float rttyShiftHz;
    int32_t rttyPolarity;
    int32_t rttyStopBits;
    float rttyPitchHz;
    float pskPitchHz;
    float aprsDeviationHz;
    float aprsRepeatSec;
    int32_t pocsagBaud;
    float pocsagDeviationHz;
    int32_t pocsagPolarity;
    float pocsagRepeatSec;
    int32_t c4fmSymbolRate;
    float c4fmPeakDevHz;
    float c4fmRepeatSec;
    int32_t loraSF;
    int32_t loraBW;
    float loraRepeatSec;
    int32_t sstvMode;
    float sstvDeviationHz;
    int32_t sstvPattern;
    int32_t ft8SpeedMode;
    float ft8PitchHz;
    float ft8RepeatSec;
} RadioDAWTXParams;

typedef struct RadioDAWRXParams {
    int32_t enabled;
    int32_t mode;                /* RadioSceneMode.allCases index */
    double tuningCoarseMHz;      /* 1.8..3000.0 */
    double tuningFineKHz;        /* -384.0..+384.0 */
    float gainDB;                /* -20..80 */
    float noiseFigureDB;         /* 0..30 */
    float posXKm;                /* -10..10 */
    float posYKm;                /* -10..10 */
    float heightM;               /* 2..150 */
    int32_t overloadEnabled;
    float tuningOffsetHz;        /* -5000..+5000 */

    RadioDAWAntennaParams antenna;

    /* Per-mode parameters */
    float amAudioBwHz;
    float amModIndex;
    int32_t amAgcEnabled;
    float amAgcAttackMs;
    float amAgcReleaseMs;
    float amAgcMaxGainDB;
    float dsbscAudioBwHz;
    int32_t dsbscCostasEnabled;
    float dsbscLoopBwHz;
    float dsbscManualPhaseDeg;
    float vsbAudioBwHz;
    float vsbVestigeBwHz;
    float vsbCarrierLevel;
    float fmDeviationHz;
    float fmAudioBwHz;
    float fmEmphasisUs;
    float nbfmDeviationHz;
    float nbfmAudioBwHz;
    float nbfmEmphasisUs;
    float nbfmSquelchDB;
    float wfmDeviationHz;
    float wfmAudioBwHz;
    float wfmEmphasisUs;
    int32_t wfmStereoEnabled;
    int32_t wfmRdsEnabled;
    float ssbAudioBwHz;
    float pmAudioBwHz;
    float pmPhaseDevRad;
    float pwmPulseRateHz;
    float pwmModDepth;
    float pwmAudioBwHz;
    float ppmPulseRateHz;
    float ppmPosDepth;
    float ppmPulseWidthFrac;
    float ppmAudioBwHz;
    float cwPitchHz;
    float cwReceiveBwHz;
    float rttyBaudRate;
    float rttyShiftHz;
    int32_t rttyPolarity;
    float rttyPitchHz;
    float pskPitchHz;
    int32_t ft8SpeedMode;
    float ft8PitchHz;
    int32_t loraSF;
    int32_t loraBW;
    int32_t c4fmSymbolRate;
    float c4fmPeakDevHz;
    int32_t pocsagBaud;
    int32_t pocsagPolarity;
    int32_t sstvMode;
} RadioDAWRXParams;

/* Lock-free SPSC stereo audio ring buffer (48 kHz float32).
   Explicit padding separates writePos and readPos onto distinct 64-byte cache lines
   without using _Alignas(64), which Swift's Clang importer rejects as over-aligned. */
typedef struct RadioDAWAudioRing {
    int64_t writePos;
    int64_t padWrite[7];
    int64_t readPos;
    int64_t padRead[7];
    int32_t stereo;
    int32_t reserved0;
    int64_t underruns;
    int64_t overruns;
    float left[RADIO_DAW_RING_CAPACITY];
    float right[RADIO_DAW_RING_CAPACITY];
} RadioDAWAudioRing;

typedef struct RadioDAWTXSlot {
    int64_t pluginHeartbeatNs;
    uint32_t pluginInstanceId;
    int32_t pluginSampleRate;
    int32_t pluginBlockSize;
    int32_t pluginIsOffline;

    /* Plugin -> Host automation state */
    int64_t dawSeq;
    uint64_t dirtyMaskLo;
    uint64_t dirtyMaskHi;
    RadioDAWTXParams dawParams;

    /* Host -> Plugin mirror state (for plugin UI & initial sync) */
    int64_t hostSeq;
    RadioDAWTXParams hostParams;

    /* Telemetry from Host -> Plugin */
    float hostCarrierMHz;
    float hostPowerDBm;
    int32_t hostSlotEnabled;
    int32_t reserved1;

    /* Audio: Plugin -> Host */
    RadioDAWAudioRing audio;
} RadioDAWTXSlot;

typedef struct RadioDAWRXSlot {
    int64_t pluginHeartbeatNs;
    uint32_t pluginInstanceId;
    int32_t pluginSampleRate;
    int32_t pluginBlockSize;
    int32_t pluginIsOffline;

    /* Plugin -> Host automation state */
    int64_t dawSeq;
    uint64_t dirtyMaskLo;
    uint64_t dirtyMaskHi;
    RadioDAWRXParams dawParams;

    /* Host -> Plugin mirror state (for plugin UI & initial sync) */
    int64_t hostSeq;
    RadioDAWRXParams hostParams;

    /* Telemetry from Host -> Plugin */
    float hostLevelDB;
    int32_t hostOverloaded;
    int32_t hostSlotEnabled;
    int32_t reserved1;

    /* Audio: Host -> Plugin */
    RadioDAWAudioRing audio;
} RadioDAWRXSlot;

typedef struct RadioDAWSharedMemory {
    uint32_t magic;
    uint32_t version;
    uint32_t structSize;
    uint32_t hostPid;

    int64_t hostHeartbeatNs;
    int32_t hostModeActive;      /* 1 when AnaLine is in DAW Mode */
    int32_t hostEngineRunning;   /* 1 when DSP producer is running */
    int32_t hostSampleRate;      /* 48000 */
    int32_t hostBlockSize;       /* 1024 */

    /* Offline Bounce (lock-step) coordination fields */
    int32_t transportMode;       /* RadioDAWTransportMode */
    int32_t bounceReqSamples;    /* Requested 48 kHz sample count for next offline block */
    int32_t transportPlaying;
    int32_t bounceSessionId;     /* Incremented when DAW enters a new offline bounce session */
    int64_t bounceReqSeq;        /* Incremented by offline RX plugin to request a DSP step */
    int64_t bounceDoneSeq;       /* Set equal to bounceReqSeq by AnaLine after pushing RX audio */
    int64_t transportSamplePos;
    double transportBPM;

    RadioDAWTXSlot tx[RADIO_DAW_MAX_TX];
    RadioDAWRXSlot rx[RADIO_DAW_MAX_RX];
} RadioDAWSharedMemory;

/* ---------- C Helper API (used by both Swift & C++ JUCE plugins) ---------- */

int64_t radio_daw_now_ns(void);

/* Open (or create if create_if_missing != 0) and mmap the shared memory segment. */
RadioDAWSharedMemory *radio_daw_shm_open(int create_if_missing, int *out_fd);
void radio_daw_shm_close(RadioDAWSharedMemory *shm, int fd, int unlink_segment);

/* Lock-free SPSC ring operations (safe on real-time audio threads). */
static inline int64_t radio_daw_ring_available(const RadioDAWAudioRing *ring) {
    int64_t w = __atomic_load_n(&ring->writePos, __ATOMIC_ACQUIRE);
    int64_t r = __atomic_load_n(&ring->readPos, __ATOMIC_RELAXED);
    int64_t avail = w - r;
    if (avail < 0) return 0;
    if (avail > RADIO_DAW_RING_CAPACITY) return RADIO_DAW_RING_CAPACITY;
    return avail;
}

static inline int64_t radio_daw_ring_free_space(const RadioDAWAudioRing *ring) {
    int64_t w = __atomic_load_n(&ring->writePos, __ATOMIC_RELAXED);
    int64_t r = __atomic_load_n(&ring->readPos, __ATOMIC_ACQUIRE);
    int64_t used = w - r;
    if (used < 0) used = 0;
    if (used > RADIO_DAW_RING_CAPACITY) used = RADIO_DAW_RING_CAPACITY;
    return RADIO_DAW_RING_CAPACITY - used;
}

static inline void radio_daw_ring_reset(RadioDAWAudioRing *ring) {
    int64_t w = __atomic_load_n(&ring->writePos, __ATOMIC_RELAXED);
    __atomic_store_n(&ring->readPos, w, __ATOMIC_RELEASE);
}

/* Push stereo/mono samples into ring. Drops oldest behavior is avoided on producer side;
   if ring is full, increments overruns and drops excess incoming samples. */
static inline int32_t radio_daw_ring_push(RadioDAWAudioRing *ring,
                                          const float *left,
                                          const float *right,
                                          int32_t count) {
    if (!ring || !left || count <= 0) return 0;
    __atomic_store_n(&ring->stereo, right != NULL ? 1 : 0, __ATOMIC_RELAXED);
    int64_t w = __atomic_load_n(&ring->writePos, __ATOMIC_RELAXED);
    int64_t r = __atomic_load_n(&ring->readPos, __ATOMIC_ACQUIRE);
    int64_t used = w - r;
    if (used < 0 || used > RADIO_DAW_RING_CAPACITY) {
        /* Resync corrupted/stale pointers */
        w = r;
        used = 0;
    }
    int64_t space = RADIO_DAW_RING_CAPACITY - used;
    int32_t toWrite = count;
    if ((int64_t)toWrite > space) {
        __atomic_fetch_add(&ring->overruns, 1, __ATOMIC_RELAXED);
        toWrite = (int32_t)space;
    }
    for (int32_t i = 0; i < toWrite; ++i) {
        uint32_t idx = (uint32_t)((w + i) & RADIO_DAW_RING_MASK);
        float l = left[i];
        float rv = right ? right[i] : l;
        ring->left[idx] = l;
        ring->right[idx] = rv;
    }
    __atomic_store_n(&ring->writePos, w + toWrite, __ATOMIC_RELEASE);
    return toWrite;
}

/* Pop up to `count` samples into `outLeft` / `outRight` (zero-fills remainder on underrun).
   If buffered samples exceed `maxLatencySamples` (>0), skips oldest samples to bound latency. */
static inline int32_t radio_daw_ring_pop(RadioDAWAudioRing *ring,
                                         float *outLeft,
                                         float *outRight,
                                         int32_t count,
                                         int32_t maxLatencySamples) {
    if (!ring || !outLeft || count <= 0) return 0;
    int64_t w = __atomic_load_n(&ring->writePos, __ATOMIC_ACQUIRE);
    int64_t r = __atomic_load_n(&ring->readPos, __ATOMIC_RELAXED);
    int64_t avail = w - r;
    if (avail < 0 || avail > RADIO_DAW_RING_CAPACITY) {
        r = w;
        avail = 0;
    }
    if (maxLatencySamples > count && avail > (int64_t)maxLatencySamples) {
        r = w - (int64_t)maxLatencySamples;
        avail = (int64_t)maxLatencySamples;
    }
    int32_t take = (int32_t)((avail < (int64_t)count) ? avail : (int64_t)count);
    for (int32_t i = 0; i < take; ++i) {
        uint32_t idx = (uint32_t)((r + i) & RADIO_DAW_RING_MASK);
        outLeft[i] = ring->left[idx];
        if (outRight) outRight[i] = ring->right[idx];
    }
    if (take < count) {
        __atomic_fetch_add(&ring->underruns, 1, __ATOMIC_RELAXED);
        for (int32_t i = take; i < count; ++i) {
            outLeft[i] = 0.0f;
            if (outRight) outRight[i] = 0.0f;
        }
    }
    __atomic_store_n(&ring->readPos, r + take, __ATOMIC_RELEASE);
    return take;
}

/* Multi-consumer (SPMC) pop using a per-instance cursor so multiple RX plugin
   instances can monitor the same RX slot simultaneously without stealing samples.
   When `targetLatencySamples > 0`, initial sync anchors at `writePos - targetLatencySamples`
   to keep end-to-end latency tight and deterministic for DAW PDC. */
static inline int32_t radio_daw_ring_pop_cursor(RadioDAWAudioRing *ring,
                                                int64_t *cursor,
                                                float *outLeft,
                                                float *outRight,
                                                int32_t count,
                                                int32_t targetLatencySamples,
                                                int32_t maxLatencySamples) {
    if (!ring || !cursor || !outLeft || count <= 0) return 0;
    int64_t w = __atomic_load_n(&ring->writePos, __ATOMIC_ACQUIRE);
    int64_t r = *cursor;
    int64_t avail = w - r;
    if (r <= 0 || avail < 0 || avail > RADIO_DAW_RING_CAPACITY) {
        int64_t startBack = (targetLatencySamples >= count) ? (int64_t)targetLatencySamples : (int64_t)count;
        if (maxLatencySamples > count && startBack > (int64_t)maxLatencySamples) {
            startBack = (int64_t)maxLatencySamples;
        }
        r = (w > startBack) ? (w - startBack) : 0;
        avail = w - r;
    }
    if (maxLatencySamples > count && avail > (int64_t)maxLatencySamples) {
        int64_t targetBack = (targetLatencySamples >= count) ? (int64_t)targetLatencySamples : (int64_t)count;
        r = w - targetBack;
        avail = targetBack;
    }
    int32_t take = (int32_t)((avail < (int64_t)count) ? avail : (int64_t)count);
    for (int32_t i = 0; i < take; ++i) {
        uint32_t idx = (uint32_t)((r + i) & RADIO_DAW_RING_MASK);
        outLeft[i] = ring->left[idx];
        if (outRight) outRight[i] = ring->right[idx];
    }
    if (take < count) {
        /* Smooth 32-sample fade-out on underrun to avoid clicks/buzzing. */
        float lastL = (take > 0) ? outLeft[take - 1] : 0.0f;
        float lastR = (take > 0 && outRight) ? outRight[take - 1] : 0.0f;
        int32_t fade = count - take;
        if (fade > 32) fade = 32;
        for (int32_t i = 0; i < fade; ++i) {
            float g = (float)(fade - 1 - i) / (float)fade;
            outLeft[take + i] = lastL * g;
            if (outRight) outRight[take + i] = lastR * g;
        }
        for (int32_t i = take + fade; i < count; ++i) {
            outLeft[i] = 0.0f;
            if (outRight) outRight[i] = 0.0f;
        }
        /* Never rewind cursor backwards on underrun (rewinding causes audible stutter). */
        *cursor = r + take;
    } else {
        *cursor = r + take;
    }
    /* Keep ring->readPos advancing near the tail so producer free_space stays accurate. */
    int64_t minTail = (w > RADIO_DAW_RING_CAPACITY / 2) ? (w - RADIO_DAW_RING_CAPACITY / 2) : 0;
    int64_t curRead = __atomic_load_n(&ring->readPos, __ATOMIC_RELAXED);
    if (curRead < minTail) {
        __atomic_store_n(&ring->readPos, minTail, __ATOMIC_RELEASE);
    }
    return take;
}

/* Atomic helpers for Swift (since Swift doesn't expose C11 __atomic directly). */
static inline int64_t radio_daw_atomic_load_i64(const int64_t *ptr) {
    return __atomic_load_n(ptr, __ATOMIC_ACQUIRE);
}
static inline void radio_daw_atomic_store_i64(int64_t *ptr, int64_t val) {
    __atomic_store_n(ptr, val, __ATOMIC_RELEASE);
}
static inline int32_t radio_daw_atomic_load_i32(const int32_t *ptr) {
    return __atomic_load_n(ptr, __ATOMIC_ACQUIRE);
}
static inline void radio_daw_atomic_store_i32(int32_t *ptr, int32_t val) {
    __atomic_store_n(ptr, val, __ATOMIC_RELEASE);
}
static inline uint64_t radio_daw_atomic_load_u64(const uint64_t *ptr) {
    return __atomic_load_n(ptr, __ATOMIC_ACQUIRE);
}
static inline void radio_daw_atomic_store_u64(uint64_t *ptr, uint64_t val) {
    __atomic_store_n(ptr, val, __ATOMIC_RELEASE);
}
static inline uint64_t radio_daw_atomic_exchange_u64(uint64_t *ptr, uint64_t val) {
    return __atomic_exchange_n(ptr, val, __ATOMIC_ACQ_REL);
}
static inline uint64_t radio_daw_atomic_fetch_or_u64(uint64_t *ptr, uint64_t mask) {
    return __atomic_fetch_or(ptr, mask, __ATOMIC_ACQ_REL);
}

#ifdef __cplusplus
}
#endif
