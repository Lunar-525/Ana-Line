#include "RadioDAWBridge.h"

#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

int64_t radio_daw_now_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000000000LL + (int64_t)ts.tv_nsec;
}

RadioDAWSharedMemory *radio_daw_shm_open(int create_if_missing, int *out_fd) {
    if (out_fd) *out_fd = -1;

    int flags = O_RDWR;
    if (create_if_missing) {
        flags |= O_CREAT;
    }

    int fd = shm_open(RADIO_DAW_SHM_NAME, flags, 0666);
    if (fd < 0) {
        return NULL;
    }

    struct stat st;
    memset(&st, 0, sizeof(st));
    if (fstat(fd, &st) != 0) {
        close(fd);
        return NULL;
    }

    const off_t expectedSize = (off_t)sizeof(RadioDAWSharedMemory);
    int freshlySized = 0;

    if (st.st_size < expectedSize) {
        if (!create_if_missing) {
            close(fd);
            return NULL;
        }
        if (ftruncate(fd, expectedSize) != 0) {
            /* On macOS, if another process truncated concurrently, re-check size. */
            if (fstat(fd, &st) != 0 || st.st_size < expectedSize) {
                close(fd);
                return NULL;
            }
        } else {
            freshlySized = 1;
        }
    }

    void *ptr = mmap(NULL, (size_t)expectedSize, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (ptr == MAP_FAILED) {
        close(fd);
        return NULL;
    }

    RadioDAWSharedMemory *shm = (RadioDAWSharedMemory *)ptr;
    if (freshlySized ||
        shm->magic != RADIO_DAW_MAGIC ||
        shm->version != RADIO_DAW_VERSION ||
        shm->structSize != (uint32_t)sizeof(RadioDAWSharedMemory)) {
        if (create_if_missing) {
            memset(shm, 0, sizeof(RadioDAWSharedMemory));
            shm->magic = RADIO_DAW_MAGIC;
            shm->version = RADIO_DAW_VERSION;
            shm->structSize = (uint32_t)sizeof(RadioDAWSharedMemory);
            shm->hostSampleRate = RADIO_DAW_SAMPLE_RATE;
            shm->hostBlockSize = RADIO_DAW_BLOCK_SIZE;
            shm->transportMode = RADIO_DAW_TRANSPORT_REALTIME;
        } else {
            munmap(ptr, (size_t)expectedSize);
            close(fd);
            return NULL;
        }
    }

    if (out_fd) {
        *out_fd = fd;
    } else {
        close(fd);
    }
    return shm;
}

void radio_daw_shm_close(RadioDAWSharedMemory *shm, int fd, int unlink_segment) {
    if (shm) {
        munmap((void *)shm, sizeof(RadioDAWSharedMemory));
    }
    if (fd >= 0) {
        close(fd);
    }
    if (unlink_segment) {
        shm_unlink(RADIO_DAW_SHM_NAME);
    }
}
