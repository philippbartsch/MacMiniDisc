// CAtracDEnc – schlanke C-Schnittstelle zum ATRAC3-Encoder aus atracdenc (LGPL-2.1).
//
// PCM rein, ATRAC3-Frames raus: Der Aufrufer gibt Blöcke von je 1024 Stereo-Samples
// (44,1 kHz, Float, verschränkt L/R, Wertebereich −1 … 1) hinein und bekommt je Block höchstens
// einen fertigen ATRAC3-Frame zurück, so wie ihn ein NetMD-Gerät für LP2/LP4 erwartet.

#ifndef CATRACDENC_H
#define CATRACDENC_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// MiniDisc-LP-Modus.
typedef enum {
    /// LP2: ATRAC3 mit 132,3 kbit/s, 384 Byte je Frame, Stereo.
    CATRACDENC_LP2 = 0,
    /// LP4: ATRAC3 mit 66,15 kbit/s, 192 Byte je Frame, Joint Stereo.
    CATRACDENC_LP4 = 1,
} catracdenc_mode;

/// Ergebnis von `catracdenc_encode` und `catracdenc_finish`.
typedef enum {
    /// Ein Frame wurde nach `frame` geschrieben.
    CATRACDENC_FRAME = 1,
    /// Noch kein Frame: Der Encoder schaut einen Block voraus (nur beim ersten Block).
    CATRACDENC_NO_FRAME = 0,
    /// Fehler im Encoder; der Encoder ist danach nicht mehr zu gebrauchen.
    CATRACDENC_ERROR = -1,
} catracdenc_result;

/// Samples je Kanal in einem Block und einem Frame (1024).
#define CATRACDENC_SAMPLES_PER_BLOCK 1024
/// Kanäle (immer Stereo).
#define CATRACDENC_CHANNELS 2

typedef struct catracdenc_encoder catracdenc_encoder;

/// Bytes eines ATRAC3-Frames im Modus.
size_t catracdenc_frame_size(catracdenc_mode mode);

/// Bitrate des Modus in Bit pro Sekunde.
uint32_t catracdenc_bitrate(catracdenc_mode mode);

/// Neuer Encoder; `NULL`, wenn der Modus unbekannt ist oder kein Speicher frei ist.
catracdenc_encoder *catracdenc_create(catracdenc_mode mode);

/// Gibt den Encoder frei. `NULL` ist erlaubt.
void catracdenc_destroy(catracdenc_encoder *encoder);

/// Kodiert einen Block aus `CATRACDENC_SAMPLES_PER_BLOCK` × `CATRACDENC_CHANNELS` Floats.
/// `frame` muss Platz für `catracdenc_frame_size` Bytes haben. Wegen der Vorausschau gehört der
/// zurückgegebene Frame zum vorigen Block; beim ersten Block kommt `CATRACDENC_NO_FRAME`.
catracdenc_result catracdenc_encode(catracdenc_encoder *encoder, const float *block, uint8_t *frame);

/// Gibt den letzten zurückgehaltenen Frame aus (kodiert dazu einen stillen Block). Nach
/// n Blöcken und `catracdenc_finish` sind es genau n Frames.
catracdenc_result catracdenc_finish(catracdenc_encoder *encoder, uint8_t *frame);

#ifdef __cplusplus
}
#endif

#endif
