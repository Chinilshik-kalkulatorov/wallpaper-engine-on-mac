/*
 * The audio ring of Driftglass: one file, one writer, any number of readers.
 *
 * Written for Driftglass (Packages/SceneHostKit). The layout is specified in the README of that
 * package ("The audio ring"); this header is its C form, so that a C or C++ host can read the
 * ring with nothing but this file. Plain C11, no allocation, no lock.
 *
 * Byte order: little-endian (every Mac this runs on). All offsets are from the start of the file.
 *
 *   0    uint32  magic            0x52414744: the bytes "DGAR"
 *   4    uint32  version          1
 *   8    uint32  header_bytes     4096: the frames start here
 *  12    uint32  channels         2: frames are interleaved left, right
 *  16    uint32  capacity_frames  a power of two, 4096 ... 1048576 (65536 when the agent makes it)
 *  20    uint32  max_write_frames capacity_frames / 4: the most frames one write puts in at a time
 *  24    ...     zero up to 64
 *  -- written by the writer --
 *  64    uint64  frames_written   frames written since the writer began (release after the frames)
 *  72    uint64  generation       0 until a writer began; changes every time a writer begins
 *  80    uint64  last_write_ns    CLOCK_UPTIME_RAW in nanoseconds at the last write
 *  88    uint32  sample_rate      frames per second of the current generation
 *  92    uint32  running          1 while a writer writes, 0 after it ended
 *  96    int32   writer_pid       process id of the writer of the current generation
 * 100    ...     zero up to 128
 *  -- control between the agent and its audio helper --
 * 128    uint32  wanted           set by the agent: 1 capture, 0 do not
 * 132    uint32  helper_state     set by the helper: 0 not running, 1 idle, 2 capturing, 3 failed
 * 136    uint32  permission       set by the helper: 0 unknown, 1 granted, 2 denied, 3 not determined
 * 140    int32   error_code       set by the helper: 0, or the OSStatus of its last failure
 * 144    int32   helper_pid       set by the helper: its process id (0: none)
 * 148    uint32  helper_sequence  set by the helper: one more after every change of 132 ... 144
 * 152    uint64  helper_updated_ns  set by the helper: CLOCK_UPTIME_RAW in nanoseconds of that change
 * 160    uint32  wanted_sequence  set by the agent: one more after every change of `wanted`
 * 164    ...     zero up to 4096
 * 4096   float32 frames[capacity_frames][2]   frame n of the generation is at index n % capacity_frames
 *
 * Every field from offset 64 on is read and written with the atomic accessors below (acquire
 * loads, release stores).
 */
#ifndef DG_AUDIO_RING_H
#define DG_AUDIO_RING_H

#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>

#define DG_AUDIO_RING_MAGIC 0x52414744u
#define DG_AUDIO_RING_VERSION 1u
#define DG_AUDIO_RING_HEADER_BYTES 4096u
#define DG_AUDIO_RING_CHANNELS 2u
#define DG_AUDIO_RING_DEFAULT_CAPACITY 65536u
#define DG_AUDIO_RING_MIN_CAPACITY 4096u
#define DG_AUDIO_RING_MAX_CAPACITY 1048576u
#define DG_AUDIO_RING_MIN_SAMPLE_RATE 8000u
#define DG_AUDIO_RING_MAX_SAMPLE_RATE 384000u

/* Offsets. */
#define DG_AR_MAGIC 0u
#define DG_AR_VERSION 4u
#define DG_AR_HEADER_BYTES 8u
#define DG_AR_CHANNELS 12u
#define DG_AR_CAPACITY 16u
#define DG_AR_MAX_WRITE 20u
#define DG_AR_FRAMES_WRITTEN 64u
#define DG_AR_GENERATION 72u
#define DG_AR_LAST_WRITE_NS 80u
#define DG_AR_SAMPLE_RATE 88u
#define DG_AR_RUNNING 92u
#define DG_AR_WRITER_PID 96u
#define DG_AR_WANTED 128u
#define DG_AR_HELPER_STATE 132u
#define DG_AR_PERMISSION 136u
#define DG_AR_ERROR_CODE 140u
#define DG_AR_HELPER_PID 144u
#define DG_AR_HELPER_SEQUENCE 148u
#define DG_AR_HELPER_UPDATED_NS 152u
#define DG_AR_WANTED_SEQUENCE 160u

/* helper_state */
#define DG_AR_HELPER_NOT_RUNNING 0u
#define DG_AR_HELPER_IDLE 1u
#define DG_AR_HELPER_CAPTURING 2u
#define DG_AR_HELPER_FAILED 3u
/* permission */
#define DG_AR_PERMISSION_UNKNOWN 0u
#define DG_AR_PERMISSION_GRANTED 1u
#define DG_AR_PERMISSION_DENIED 2u
#define DG_AR_PERMISSION_NOT_DETERMINED 3u

static inline uint64_t dg_ar_load_u64(const void *base, uint32_t offset) {
    return atomic_load_explicit((const _Atomic uint64_t *)((const char *)base + offset), memory_order_acquire);
}

static inline uint32_t dg_ar_load_u32(const void *base, uint32_t offset) {
    return atomic_load_explicit((const _Atomic uint32_t *)((const char *)base + offset), memory_order_acquire);
}

static inline int32_t dg_ar_load_i32(const void *base, uint32_t offset) {
    return atomic_load_explicit((const _Atomic int32_t *)((const char *)base + offset), memory_order_acquire);
}

static inline void dg_ar_store_u64(void *base, uint32_t offset, uint64_t value) {
    atomic_store_explicit((_Atomic uint64_t *)((char *)base + offset), value, memory_order_release);
}

static inline void dg_ar_store_u32(void *base, uint32_t offset, uint32_t value) {
    atomic_store_explicit((_Atomic uint32_t *)((char *)base + offset), value, memory_order_release);
}

static inline void dg_ar_store_i32(void *base, uint32_t offset, int32_t value) {
    atomic_store_explicit((_Atomic int32_t *)((char *)base + offset), value, memory_order_release);
}

/* Adds one and returns the new value (wrapping). */
static inline uint32_t dg_ar_increment_u32(void *base, uint32_t offset) {
    return atomic_fetch_add_explicit((_Atomic uint32_t *)((char *)base + offset), 1u, memory_order_acq_rel) + 1u;
}

/* A full fence: what a reader puts between copying frames and reading frames_written again. */
static inline void dg_ar_fence(void) {
    atomic_thread_fence(memory_order_seq_cst);
}

/* What the writer puts right after each release store of frames_written, before the samples of
   the next chunk. A release store orders the stores before it, not the ones after it: without
   this fence the samples of chunk k+1 could become visible before frames_written of chunk k,
   and a reader that checks with the older count would take them for intact frames. With it at
   most the one chunk the reader allows for (max_write_frames) is ever in flight. On arm64 it is
   one `dmb ish` per chunk: no allocation, no lock, safe on a real-time thread. */
static inline void dg_ar_publish_fence(void) {
    atomic_thread_fence(memory_order_release);
}

/* CLOCK_UPTIME_RAW in nanoseconds: the clock of last_write_ns and helper_updated_ns. Reads the
   commpage, no system call, safe on a real-time thread. */
uint64_t dg_ar_now_ns(void);

#endif
