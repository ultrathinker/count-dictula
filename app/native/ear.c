/* Tells which of a few languages is spoken: tinylid, which is a part of TinyASR. See host.h. */
#include "host.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* From build/tinyasr/include/tinylid.h. */
typedef struct TinylidModel TinylidModel;
TinylidModel *tinylid_load(const uint8_t *model, size_t len);
void tinylid_free(TinylidModel *m);
int32_t tinylid_set_vad(TinylidModel *m, const uint8_t *vad, size_t len);
void tinylid_set_threads(TinylidModel *m, uint32_t threads);
int64_t tinylid_speech(const TinylidModel *m, const float *audio, size_t n, float *out);
int32_t tinylid_detect(const TinylidModel *m, const float *audio, size_t n, const char *candidates, char *lang_out, size_t lang_len, float *p_out);

static TinylidModel *g_ear;

int32_t dictula_ear_open(const uint8_t *model, size_t model_len, const uint8_t *vad, size_t vad_len) {
    if (g_ear) return 0;
    TinylidModel *ear = tinylid_load(model, model_len);
    if (!ear) return 1;
    if (tinylid_set_vad(ear, vad, vad_len) != 0) {
        tinylid_free(ear);
        return 1;
    }
    tinylid_set_threads(ear, 4);
    g_ear = ear;
    return 0;
}

size_t dictula_ear_speech(const float *audio, size_t n) {
    float *speech = g_ear && n ? malloc(n * sizeof *speech) : NULL;
    if (!speech) return 0;
    int64_t len = tinylid_speech(g_ear, audio, n, speech);
    free(speech);
    return len > 0 ? (size_t)len : 0;
}

size_t dictula_ear_language(const float *audio, size_t n, const uint8_t *candidates, size_t len, uint8_t *out, size_t cap) {
    char list[512], code[32] = "";
    if (!g_ear || !n || len >= sizeof list) return 0;
    memcpy(list, candidates, len);
    list[len] = 0;
    if (tinylid_detect(g_ear, audio, n, list, code, sizeof code, NULL) != 1) return 0;
    size_t size = strlen(code);
    if (size > cap) return 0;
    memcpy(out, code, size);
    return size;
}
