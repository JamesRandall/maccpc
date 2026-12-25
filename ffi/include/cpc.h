// The emulator core (Rust) as C: see ffi/src/lib.rs.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/// A CPC with its debugger and rewind. Use it from one thread at a time.
typedef struct CPCSession CPCSession;

#define CPC_HZ 4000000
#define CPC_FRAME_CYCLES 79872
#define CPC_WIDTH 768
#define CPC_HEIGHT 272
#define CPC_THUMB_WIDTH 96
#define CPC_THUMB_HEIGHT 68

/// NULL if the ROMs aren't right, with why in `error` (free it with cpc_string_free). `amsdos` can be NULL.
CPCSession *cpc_new(const uint8_t *firmware, size_t length, const uint8_t *amsdos, size_t amsdos_length, char **error);
void cpc_free(CPCSession *s);
void cpc_string_free(char *s);
void cpc_bytes_free(uint8_t *p, size_t length);

/// Runs for at most `cycles`: 0 it did, 1 a frame ended, 2 the debugger stopped it.
int32_t cpc_run(CPCSession *s, uint64_t cycles);
uint64_t cpc_now(const CPCSession *s);
/// The last whole frame: 768 x 272, RGBA, until it next runs. Lines are twice as tall as pixels are wide.
const uint32_t *cpc_frame(const CPCSession *s, uint64_t *number);
/// Takes the sound made since last time: 44.1 kHz, left and right. Says how many numbers.
size_t cpc_audio(CPCSession *s, int16_t *out, size_t max);
/// How loud each of the three channels has been since last time, 0 to 1.
void cpc_levels(CPCSession *s, float *out);

/// The ten rows of keys held down: a bit set is a key down.
void cpc_keys(CPCSession *s, const uint8_t *rows);
/// Bits: 0 tape running, 1 recording, 2 drive A busy, 3 drive B, 4 writing, 5 typing, 6 disc motor, 7 loading from tape.
uint32_t cpc_lights(CPCSession *s);
/// Goes up whenever the disc's written to.
uint64_t cpc_disc_writes(const CPCSession *s, uint32_t drive);
/// How many characters have ever been printed.
uint64_t cpc_printed(const CPCSession *s);

/// Everything else, as JSON: {"ok": …} or {"error": "…"}. With no session, the few that don't need one.
char *cpc_command(CPCSession *s, const char *name, const char *arguments);
void cpc_peek(const CPCSession *s, uint32_t address, uint8_t *out, size_t length);
bool cpc_poke(CPCSession *s, uint32_t address, const uint8_t *data, size_t length);

uint8_t *cpc_save_state(CPCSession *s, size_t *length);
/// NULL if it worked, or why not.
char *cpc_load_state(CPCSession *s, const uint8_t *data, size_t length);

/// A rewind snapshot's picture, and when it was.
uint64_t cpc_thumbnail(const CPCSession *s, size_t index, uint32_t *out);
char *cpc_screen_text(const CPCSession *s);
