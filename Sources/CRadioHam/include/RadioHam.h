#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
enum {
    RADIO_HAM_FT4, RADIO_HAM_WSPR, RADIO_HAM_JT65, RADIO_HAM_JT9, RADIO_HAM_JS8,
    RADIO_HAM_OLIVIA, RADIO_HAM_CONTESTIA, RADIO_HAM_MFSK16, RADIO_HAM_MT63,
    RADIO_HAM_HELL, RADIO_HAM_THOR, RADIO_HAM_DOMINOEX, RADIO_HAM_FT8
};
typedef struct RadioHamTX RadioHamTX;
typedef struct RadioHamRX RadioHamRX;
RadioHamTX *radio_ham_tx_create(int mode, const char *message, double startTime);
void radio_ham_tx_destroy(RadioHamTX *tx);
int radio_ham_tx_generate(RadioHamTX *tx, float *audio, int count);
RadioHamRX *radio_ham_rx_create(int mode, double startTime);
typedef struct RadioHamStatus { int pending; uint64_t completedSlots; } RadioHamStatus;
void radio_ham_rx_destroy(RadioHamRX *rx);
void radio_ham_rx_audio(RadioHamRX *rx, const float *audio, int count);
void radio_ham_rx_iq(RadioHamRX *rx, const float *i, const float *q, int count);
int radio_ham_rx_text(RadioHamRX *rx, char *text, int capacity, RadioHamStatus *status);
int radio_ham_rx_raster(RadioHamRX *rx, uint8_t *pixels, int capacity);
void radio_ham_rx_wait(RadioHamRX *rx);
#ifdef __cplusplus
}
#endif
