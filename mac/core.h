#include <stddef.h>
#include <stdint.h>
int32_t td_match(const char *name);
uint8_t td_service(int32_t kind, uint8_t *uuid16);
void *td_new(int32_t kind);
void td_free(void *h);
void td_feed(void *h, const uint8_t *p, size_t n);
void td_set(void *h, const char *id, const int32_t *v, size_t n);
size_t td_next(void *h, uint8_t *buf, size_t cap, uint32_t *delay_ms);
char *td_state(void *h);
void td_string_free(char *s);
void *td_wide_new(float rate);
void td_wide_free(void *w);
void td_wide_set(const void *w, float strength);
void td_wide_level(const void *w, float level);
void td_wide_tone(const void *w, const float *db);
int32_t td_kinds(void);
void td_wide_run(void *w, size_t frames, const float *il, const float *ir, size_t istep, float *ol, float *or_, size_t ostep);
void *td_view_new(float rate);
void td_view_free(void *v);
void td_view_push(const void *v, size_t frames, const float *l, const float *r, size_t step);
void td_view_read(void *v, float *out, size_t n, float dt);
void td_palette(const uint8_t *pixels, size_t n, float *out);
